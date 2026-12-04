@preconcurrency import AVFoundation
import DaydreamCore
import NaturalLanguage
import Speech
import Synchronization
import os

enum CallError: LocalizedError {
    case microphoneDenied, noMicrophone, languageUnsupported(String), noAudioFormat

    var errorDescription: String? {
        switch self {
        case .microphoneDenied: String(localized: "Microphone access is off. Allow Daydream in System Settings → Privacy & Security → Microphone.")
        case .noMicrophone: String(localized: "No microphone available.")
        case .languageUnsupported(let language): String(localized: "On-device transcription doesn't support \(language) on this Mac.")
        case .noAudioFormat: String(localized: "The speech model couldn't be prepared.")
        }
    }
}

enum SpeakOutcome: Sendable {
    case finished
    /// The user talked over Claude; `spoken` is roughly what was audible before playback stopped.
    case interrupted(spoken: String)
}

struct PCMBox: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

/// Ends the stream of a sentence being synthesized when the synthesizer says that sentence is
/// done — the only reliable sign, since empty buffers also come in the middle.
final class SpeechEnd: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    // Both guarded by `lock`: the synthesizer reports on a thread of its choosing.
    private let lock = NSLock()
    private var utterance: AVSpeechUtterance?
    private var continuation: AsyncStream<PCMBox>.Continuation?

    /// The stream to finish once `utterance` is done.
    func expect(_ utterance: AVSpeechUtterance, finishing continuation: AsyncStream<PCMBox>.Continuation) {
        lock.withLock {
            self.utterance = utterance
            self.continuation = continuation
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { ended(utterance) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { ended(utterance) }

    private func ended(_ utterance: AVSpeechUtterance) {
        // Only the sentence being waited for: the warm-up or a voice sample ending says nothing about it.
        let finished = lock.withLock { () -> AsyncStream<PCMBox>.Continuation? in
            guard utterance === self.utterance else { return nil }
            defer { self.utterance = nil; self.continuation = nil }
            return self.continuation
        }
        finished?.finish()
    }
}

/// A count that audio callbacks and the main actor both touch.
final class LockedCounter: Sendable {
    private let count = Mutex(0)
    func add(_ delta: Int) { count.withLock { $0 += delta } }
    var value: Int { count.withLock { $0 } }
}

/// When the speech was heard: the player reports each queued piece once it has come out of the
/// speakers, its device's delay included, on a thread of its choosing. The level bars set their
/// clock by these reports rather than by the player's render clock, which runs ahead of the sound
/// by however much the output holds back.
final class PlaybackClock: Sendable {
    struct Mark: Sendable {
        /// The speech's own timeline (see `VoiceMeter.frames`) heard up to here …
        var frame: Int
        /// … at this moment (host seconds).
        var host: Double
    }

    private let state = Mutex<(reply: Int, marks: [Mark])>((0, []))

    /// A new reply: reports still coming in for an earlier one are ignored.
    func begin(reply: Int) { state.withLock { $0 = (reply, []) } }

    func heard(upTo frame: Int, at host: Double, reply: Int) {
        state.withLock { if $0.reply == reply { $0.marks.append(Mark(frame: frame, host: host)) } }
    }

    /// The reports that came in since the last call.
    func take() -> [Mark] {
        state.withLock {
            let marks = $0.marks
            $0.marks = []
            return marks
        }
    }
}

/// Closures handed to AVFoundation run on audio threads. They are created here, outside any
/// actor, so they don't inherit main-actor isolation.
enum AudioGlue {
    static func convert(_ input: AVAudioPCMBuffer, using converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        let pending = LockedCounter()
        pending.add(1)
        let source = PCMBox(buffer: input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            // Hand the buffer over once, then report "no data yet" so the converter keeps its
            // resampling state for the next chunk.
            if pending.value > 0 {
                pending.add(-1)
                outStatus.pointee = .haveData
                return source.buffer
            }
            outStatus.pointee = .noDataNow
            return nil
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }

    /// Synthesizes one utterance into the stream, buffer by buffer as it is made; `end` finishes
    /// the stream when the synthesizer reports the utterance done.
    static func synthesize(_ utterance: AVSpeechUtterance, with synthesizer: AVSpeechSynthesizer,
                           ending end: SpeechEnd, into continuation: AsyncStream<PCMBox>.Continuation) {
        end.expect(utterance, finishing: continuation)
        synthesizer.write(utterance) { buffer in
            // An empty buffer is not the end: the system voice sends them between the chunks of
            // a long sentence too.
            if let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 {
                continuation.yield(PCMBox(buffer: pcm))
            }
        }
    }

    static func schedule(_ buffer: AVAudioPCMBuffer, on player: AVAudioPlayerNode, pending: LockedCounter,
                         clock: PlaybackClock, endingAt frame: Int, reply: Int) {
        pending.add(1)
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
            clock.heard(upTo: frame, at: AVAudioTime.seconds(forHostTime: mach_absolute_time()), reply: reply)
            pending.add(-1)
        }
    }
}

/// Receives microphone buffers on the audio thread, meters them and feeds the transcriber.
final class MicFeeder: @unchecked Sendable {
    private let lock = NSLock()
    private var feed: RecogniserFeed?
    private var converter: AVAudioConverter?
    private var monoFormat: AVAudioFormat?
    private var targetFormat: AVAudioFormat?
    private var currentLevel: Float = 0
    private var muted = false
    private var gateClosed = false
    /// Audio held back while the gate is closed, with when each piece was recorded.
    private var preroll: [(buffer: AVAudioPCMBuffer, recordedAt: Double)] = []
    private var prerollFrames = 0

    var level: Float { lock.withLock { currentLevel } }
    /// Unsmoothed loudness (RMS) of the most recent buffer, per input channel; the first is what gets transcribed.
    private var latestRMS: [Float] = []
    var channelRMS: [Float] { lock.withLock { latestRMS } }
    var rms: Float { lock.withLock { latestRMS.first ?? 0 } }

    func setMuted(_ value: Bool) {
        lock.withLock {
            muted = value
            if value { currentLevel = 0 }
        }
    }

    func configure(sampleRate: Double, target: AVAudioFormat, feed: RecogniserFeed) -> Bool {
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: target) else { return false }
        // No priming, as in Apple's sample for the recogniser: it costs the quality of the first
        // few samples and keeps the converted audio in step with when it was recorded, so the
        // recogniser's word times don't drift from when the words were said.
        converter.primeMethod = .none
        lock.withLock {
            self.monoFormat = mono
            self.targetFormat = target
            self.converter = converter
            self.feed = feed
        }
        return true
    }

    func reset() {
        lock.withLock {
            feed = nil
            converter = nil
            currentLevel = 0
            gateClosed = false
            preroll = []
            prerollFrames = 0
        }
    }

    func install(on node: AVAudioInputNode) {
        node.installTap(onBus: 0, bufferSize: 2048, format: nil) { [self] buffer, when in
            let recordedAt = when.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: when.hostTime)
                : HostClock.now - Double(buffer.frameLength) / buffer.format.sampleRate
            process(buffer, recordedAt: recordedAt)
        }
    }

    /// - Parameter recordedAt: when the buffer's first sample was recorded (host seconds).
    private func process(_ buffer: AVAudioPCMBuffer, recordedAt: Double) {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        let samples = channels[0]

        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        let rms = (sum / Float(count)).squareRoot()

        lock.lock()
        defer { lock.unlock() }
        guard !muted else { return }
        currentLevel = max(min(1, rms * 14), currentLevel * 0.82)
        var perChannel = [rms]
        for channel in 1..<min(Int(buffer.format.channelCount), 4) {
            var total: Float = 0
            for i in 0..<count { total += channels[channel][i] * channels[channel][i] }
            perChannel.append((total / Float(count)).squareRoot())
        }
        latestRMS = perChannel

        // Voice processing can deliver extra channels; the first one is the processed mic signal.
        guard let feed, let converter, let monoFormat, let targetFormat,
              let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength),
              let destination = mono.floatChannelData else { return }
        destination[0].update(from: samples, count: count)
        mono.frameLength = buffer.frameLength
        guard let converted = AudioGlue.convert(mono, using: converter, to: targetFormat) else { return }
        guard gateClosed else {
            feed.yield(converted, recordedAt: recordedAt)
            return
        }
        // Gate closed: the transcriber gets silence, and the real audio is kept for a moment
        // in case it turns out the user was starting to speak.
        preroll.append((converted, recordedAt))
        prerollFrames += Int(converted.frameLength)
        let limit = Int(targetFormat.sampleRate * 0.6)
        while prerollFrames > limit, preroll.count > 1 {
            prerollFrames -= Int(preroll.removeFirst().buffer.frameLength)
        }
        if let silence = Self.silence(like: converted) {
            feed.yield(silence, recordedAt: recordedAt)
        }
    }

    private static func silence(like buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let silent = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        silent.frameLength = buffer.frameLength
        for part in UnsafeMutableAudioBufferListPointer(silent.mutableAudioBufferList) {
            if let data = part.mData { memset(data, 0, Int(part.mDataByteSize)) }
        }
        return silent
    }

    /// Stops passing microphone audio to the transcriber (it hears silence instead). Used while
    /// Claude is speaking, so Claude's own voice from the speakers is never transcribed.
    func closeGate() {
        lock.withLock {
            gateClosed = true
            preroll = []
            prerollFrames = 0
        }
    }

    /// Resumes transcription. With `replayingRecent`, the last 0.6 s of held-back audio goes
    /// first, so the opening syllables of someone cutting in aren't lost. The recogniser hears
    /// that audio after the silence that stood in for it, so its clock runs ahead of the real one
    /// from here on; the feed notes when the audio was really recorded (see `AudioTimeline`).
    func openGate(replayingRecent: Bool) {
        lock.withLock {
            guard gateClosed else { return }
            gateClosed = false
            if replayingRecent, let feed {
                for held in preroll { feed.yield(held.buffer, recordedAt: held.recordedAt) }
            }
            preroll = []
            prerollFrames = 0
        }
    }
}

/// One audio engine for both directions. Voice processing (echo cancellation) is enabled so
/// Claude's voice coming out of the speakers isn't heard as the user talking — which is what
/// makes natural interruption possible without headphones.
@MainActor
final class AudioPipeline {
    let feeder = MicFeeder()

    private var engine: AVAudioEngine?
    private var player = AVAudioPlayerNode()
    private let synthesizer = AVSpeechSynthesizer()
    private let speechEnd = SpeechEnd()

    init() {
        synthesizer.delegate = speechEnd
    }

    /// The first sentence a process synthesizes takes about a second longer than the rest. Done
    /// while the phone rings, with nothing played, so that the first reply starts at once.
    func warmUpVoice(language: String) {
        guard !isSpeaking else { return }
        // The speakers' engine too: started before the call, so that the first words don't
        // land on an output that is still finding its feet.
        if UserDefaults.standard.bool(forKey: "tune.directSpeech") {
            do { try direct.start() } catch {
                Diagnostics.note("direct speech could not start early: \(error.localizedDescription)")
            }
        }
        let utterance = AVSpeechUtterance(string: language == "de" ? "Hallo." : "Hello.")
        if usesSystemVoice(for: language) {
            utterance.prefersAssistiveTechnologySettings = true
        } else {
            utterance.voice = voice(for: language)
        }
        synthesizer.write(utterance) { _ in }
    }
    private var playFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private var analyzerFormat: AVAudioFormat?
    private var analyzerInput: RecogniserFeed?
    private var configurationChanges: Task<Void, Never>?
    private var speechConverter: AVAudioConverter?
    /// Language ("de"/"en") → voice identifier chosen by the user.
    var preferredVoices: [String: String] = [:]
    /// Speak with the voice chosen in System Settings when apps can't select it directly (Siri voices).
    var useSystemVoice = true
    private let systemVoice = SystemVoice()
    /// Speech played on an engine of its own instead of the call's (see `DirectOutput`).
    /// Being tried out: `defaults write app.daydream.mac tune.directSpeech -bool YES`.
    private let direct = DirectOutput()
    /// The current reply is on `direct`, not on the call's own player.
    private var speakingDirectly = false

    /// The player the current reply is on.
    private var speechPlayer: AVAudioPlayerNode { speakingDirectly ? direct.player ?? player : player }
    /// The format speech is converted to for that player.
    private var speechFormat: AVAudioFormat { speakingDirectly ? DirectOutput.format : playFormat }

    func usesSystemVoice(for language: String) -> Bool {
        useSystemVoice && preferredVoices[language] == nil && SystemVoice.isOnlyReachableHere(language: language)
    }
    private var interruptRequested = false
    /// The waveform of the speech queued for the current reply, on the player's timeline.
    private var meter = VoiceMeter(sampleRate: DirectOutput.format.sampleRate)
    /// How far past its last render the player has already gone when a buffer is queued: one
    /// cycle of the audio device (512 frames is macOS's usual).
    private static let renderAhead = 512
    private let clock = PlaybackClock()
    private var replyNumber = 0
    /// How far the player's render clock is ahead of what is heard, in frames — measured from the
    /// player's reports. Kept from one reply to the next: it belongs to the output, not the reply.
    private var renderLead: Double?
    private var recentLeads: [Double] = []
    private var leadNoted = false
    /// Where the first piece of the current reply ends: until the player has reported a piece
    /// heard, the bars go no further than that.
    private var firstPieceEnd = Int.max
    private var synthesizerInUse = false
    /// Counts up each time the engine's graph is rebuilt (a new player replaces the old one).
    private var graphGeneration = 0
    /// True while the graph is being rebuilt; nothing may be scheduled meanwhile.
    private var rebuilding = false
    private var lastGraphChange = Date.distantPast

    private(set) var isSpeaking = false
    /// The text currently (or most recently) being spoken — used to recognise echo.
    private(set) var spokenText = ""
    private(set) var speechEndedAt = Date.distantPast
    /// Diagnostics: which voice each sentence of the last `speak` used.
    private(set) var lastRoutes: [String] = []
    /// When Claude's voice actually started coming out of the speakers (nil until then).
    private(set) var playbackStartedAt: Date?

    /// Starting and stopping a voice-processing engine blocks for hundreds of milliseconds while
    /// the audio device reconfigures, so that work runs here rather than on the main thread.
    private static let lifecycle = DispatchQueue(label: "daydream.audio.lifecycle")

    private struct Graph: @unchecked Sendable {
        let engine: AVAudioEngine
        let player: AVAudioPlayerNode
        let playFormat: AVAudioFormat
    }

    private struct FormatBox: @unchecked Sendable {
        let format: AVAudioFormat
    }

    /// When the audio the recogniser places at `seconds` was recorded (host seconds), for the
    /// call that is running.
    func recordedAt(audio seconds: Double) -> Double? {
        analyzerInput?.recordedAt(audio: seconds)
    }

    /// The audio of the turn that ends now, when the feed keeps it (see `RecogniserFeed.takeTurn`).
    func takeTurn(from seconds: Double?) -> [Float] {
        analyzerInput?.takeTurn(from: seconds) ?? []
    }

    func start(analyzerFormat: AVAudioFormat, input: RecogniserFeed) async throws {
        self.analyzerFormat = analyzerFormat
        self.analyzerInput = input
        interruptRequested = false
        let graph = try await rebuilt(from: nil, analyzerFormat: analyzerFormat, input: input)
        adopt(graph)

        // Devices come and go mid-call (AirPods switching modes, a headset being plugged in);
        // the engine stops itself and the graph has to be rebuilt for the new formats.
        let engine = graph.engine
        configurationChanges = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .AVAudioEngineConfigurationChange, object: engine).map({ _ in () }) {
                guard let self, self.engine === engine, let format = self.analyzerFormat, let input = self.analyzerInput else { return }
                // Speech in flight on the old player is lost, but the reply carries on with the
                // new one — this is a device hiccup, not the user cutting in.
                Diagnostics.note("audio configuration changed; rebuilding the graph")
                self.rebuilding = true
                do {
                    let current = Graph(engine: engine, player: self.player, playFormat: self.playFormat)
                    let graph = try await self.rebuilt(from: current, analyzerFormat: format, input: input)
                    if self.engine === engine { self.adopt(graph) }
                } catch {
                    Diagnostics.note("audio rebuild failed: \(error.localizedDescription)")
                    Logger.daydream.error("Audio route change failed: \(error.localizedDescription, privacy: .public)")
                }
                self.rebuilding = false
            }
        }
    }

    private func adopt(_ graph: Graph) {
        engine = graph.engine
        player = graph.player
        playFormat = graph.playFormat
        speechConverter = nil
        graphGeneration += 1
        lastGraphChange = .now
    }

    /// Holds speech back while the graph is being rebuilt or has only just come up: buffers
    /// scheduled into that moment are dropped by the device and never reported as played.
    private func waitForSteadyGraph() async {
        while rebuilding || Date.now.timeIntervalSince(lastGraphChange) < 0.35 {
            if interruptRequested || engine == nil { return }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    private func rebuilt(from existing: Graph?, analyzerFormat: AVAudioFormat, input: RecogniserFeed) async throws -> Graph {
        let feeder = feeder
        let target = FormatBox(format: analyzerFormat)
        return try await withCheckedThrowingContinuation { continuation in
            Self.lifecycle.async {
                continuation.resume(with: Result {
                    try Self.buildGraph(existing: existing, feeder: feeder, analyzerFormat: target.format, input: input)
                })
            }
        }
    }

    private nonisolated static func buildGraph(
        existing: Graph?, feeder: MicFeeder, analyzerFormat: AVAudioFormat, input: RecogniserFeed
    ) throws -> Graph {
        let engine = existing?.engine ?? AVAudioEngine()
        let microphone = engine.inputNode
        if let existing {
            microphone.removeTap(onBus: 0)
            engine.stop()
            if existing.player.engine != nil { engine.detach(existing.player) }
        } else {
            try microphone.setVoiceProcessingEnabled(true)
            microphone.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }

        // With voice processing on, the output unit dictates the format; a graph built with
        // any other format fails to initialise (kAudioUnitErr_FailedInitialization).
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)
        let micFormat = microphone.outputFormat(forBus: 0)
        guard outputFormat.sampleRate > 0, micFormat.sampleRate > 0, micFormat.channelCount > 0,
              let playFormat = AVAudioFormat(standardFormatWithSampleRate: outputFormat.sampleRate, channels: 1),
              feeder.configure(sampleRate: micFormat.sampleRate, target: analyzerFormat, feed: input) else {
            throw CallError.noMicrophone
        }

        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: outputFormat)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)
        feeder.install(on: microphone)

        engine.prepare()
        do {
            try engine.start()
        } catch {
            microphone.removeTap(onBus: 0)
            throw error
        }
        return Graph(engine: engine, player: player, playFormat: playFormat)
    }

    /// Ends audio. The engine is let go of immediately, so a call that starts right afterwards
    /// builds its own; the returned task finishes once the device has actually been released.
    @discardableResult
    ///
    /// With `releasingAfter`, the voice and the microphone tap stop at once but the device is
    /// held a little longer: giving it up reconfigures the output and would cut off whatever
    /// is playing — such as the sound that says the call is over.
    func stop(releasingAfter delay: TimeInterval = 0) -> Task<Void, Never> {
        interruptRequested = true
        configurationChanges?.cancel()
        configurationChanges = nil
        analyzerInput = nil
        // Stopping the speech synthesizer is a round trip to a system service that can take the
        // better part of a second, so it is only made when that synthesizer was actually used.
        if synthesizerInUse {
            synthesizer.stopSpeaking(at: .immediate)
            synthesizerInUse = false
        }
        systemVoice.cancel()
        direct.stop()
        feeder.reset()
        guard let engine else { return Task {} }
        self.engine = nil
        let graph = Graph(engine: engine, player: player, playFormat: playFormat)
        // Nothing more is said or heard from this instant.
        Self.lifecycle.async {
            graph.player.stop()
            graph.engine.inputNode.removeTap(onBus: 0)
        }
        return Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                Self.lifecycle.async {
                    graph.engine.stop()
                    continuation.resume()
                }
            }
        }
    }

    /// The voice's four bands at this very moment, 0…1 each — what is being heard now, not what
    /// was queued. Read by the level bars on every frame while it speaks.
    func outputBands() -> SIMD4<Float> {
        guard let render = renderPosition() else { return .zero }
        absorbReports(render: render)
        let frame: Int
        if let renderLead {
            frame = Int(render.frame - renderLead)
        } else {
            // Before anything has been reported heard: the device's stated delay, and no further
            // than the first piece.
            frame = min(Int(render.frame - outputLatency * render.rate), firstPieceEnd)
        }
        let bands = meter.levels(atFrame: frame)
        LevelTrace.record("shown", [Double(frame), Double(meter.loudness(atFrame: frame)), render.frame]
                          + (0..<4).map { Double(bands[$0]) })
        return bands
    }

    /// Where the player's render clock is at this instant, on the speech's own timeline: the
    /// frame of its last render, moved on by the time since.
    private func renderPosition() -> (frame: Double, rate: Double, now: Double)? {
        let player = speechPlayer
        guard isSpeaking, player.isPlaying, let rendered = player.lastRenderTime, rendered.isHostTimeValid,
              let played = player.playerTime(forNodeTime: rendered) else { return nil }
        let now = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        let sinceRender = min(0.05, max(-0.05, now - AVAudioTime.seconds(forHostTime: rendered.hostTime)))
        return (Double(played.sampleTime) + sinceRender * played.sampleRate, played.sampleRate, now)
    }

    /// Turns the player's reports into the render clock's lead over the sound. Each report is a
    /// few milliseconds either side of the moment it describes; the middle of the recent ones
    /// is steady.
    private func absorbReports(render: (frame: Double, rate: Double, now: Double)) {
        let marks = clock.take()
        guard !marks.isEmpty else { return }
        for mark in marks {
            let renderThen = render.frame - (render.now - mark.host) * render.rate
            recentLeads.append(renderThen - Double(mark.frame))
            LevelTrace.record("heard", at: mark.host, [Double(mark.frame)])
        }
        recentLeads = Array(recentLeads.suffix(8))
        renderLead = recentLeads.sorted()[recentLeads.count / 2]
        if !leadNoted, let renderLead {
            leadNoted = true
            Diagnostics.note("speech is heard \(Int(renderLead / render.rate * 1000)) ms after the player renders it (the device states \(Int(outputLatency * 1000)) ms)")
        }
    }

    /// The output device's own delay for the player speech is on.
    private var outputLatency: TimeInterval {
        speakingDirectly ? direct.latency : engine?.outputNode.presentationLatency ?? 0
    }

    /// Falls silent at once but keeps what is queued — for a sound that may or may not be the
    /// user cutting in. `resumePlayback` carries on from the same spot.
    func pausePlayback() {
        guard isSpeaking else { return }
        speechPlayer.pause()
    }

    func resumePlayback() {
        guard isSpeaking, !interruptRequested else { return }
        let player = speechPlayer
        if player.engine?.isRunning == true { player.play() }
    }

    /// Stops Claude mid-sentence (the user started talking, or the call ended).
    func interrupt() {
        guard isSpeaking else { return }
        interruptRequested = true
    }

    func speak(_ text: String, fallbackLanguage: String) async -> SpeakOutcome {
        let (stream, continuation) = AsyncStream<String>.makeStream()
        for sentence in Self.sentences(in: text) { continuation.yield(sentence) }
        continuation.finish()
        return await speak(sentences: stream, fallbackLanguage: fallbackLanguage)
    }

    /// Speaks sentences as they arrive — the reply can still be in the middle of being written.
    /// Each sentence is rendered while the previous one plays, so there are no gaps.
    func speak(sentences: AsyncStream<String>, fallbackLanguage: String) async -> SpeakOutcome {
        guard engine != nil else { return .finished }
        interruptRequested = false
        playbackStartedAt = nil
        spokenText = ""
        speakingDirectly = false
        if UserDefaults.standard.bool(forKey: "tune.directSpeech") {
            do {
                try direct.start()
                speakingDirectly = true
            } catch {
                Diagnostics.note("direct speech unavailable, speaking through the call: \(error.localizedDescription)")
            }
        }
        defer {
            if isSpeaking { speechEndedAt = .now }
            isSpeaking = false
            speakingDirectly = false
        }

        // Decided by the first sentence, then kept: one voice per reply.
        var language = fallbackLanguage
        var systemRoute = false
        var voice: AVSpeechSynthesisVoice?
        var routes: [String] = speakingDirectly ? ["direct"] : []
        defer { lastRoutes = routes }
        var pending = LockedCounter()
        var generation = graphGeneration
        meter = VoiceMeter(sampleRate: speechFormat.sampleRate)
        replyNumber += 1
        clock.begin(reply: replyNumber)
        recentLeads = []
        leadNoted = false
        firstPieceEnd = .max
        routes.append("latency=\(Int(outputLatency * 1000))ms")
        LevelTrace.record("reply", [outputLatency, speechFormat.sampleRate])
        var sentenceEnds: [(text: String, endFrame: Int64)] = []
        var scheduledFrames: Int64 = 0
        speechPlayer.stop()

        for await sentence in sentences {
            if interruptRequested { break }
            if !isSpeaking {
                // Only now does the microphone need protecting from Claude's own voice.
                isSpeaking = true
                language = Self.language(of: sentence, fallback: fallbackLanguage)
                systemRoute = usesSystemVoice(for: language) || usesSystemVoice(for: fallbackLanguage)
                voice = self.voice(for: language)
                routes.append("lang=\(language) systemRoute=\(systemRoute)")
            }
            spokenText += (spokenText.isEmpty ? "" : " ") + sentence
            await waitForSteadyGraph()
            // Only the call's own player is replaced with the graph; the direct one plays on.
            if !speakingDirectly, generation != graphGeneration {
                // The player was replaced: what was queued on the old one will never report back.
                generation = graphGeneration
                pending = LockedCounter()
                meter = VoiceMeter(sampleRate: speechFormat.sampleRate)
            }
            LevelTrace.record("sentence", [Double(sentenceEnds.count)])

            // Streamed as it is synthesized: the voice picked in Settings, or — for a voice apps
            // can't pick by name, such as a Siri voice — the one chosen in Spoken Content. Asking
            // for the user's assistive-technology voice is what has macOS synthesize a Siri voice
            // into the app, sample by sample: no file in between, first sound after about 0.1 s.
            let utterance = AVSpeechUtterance(string: sentence)
            if systemRoute {
                utterance.prefersAssistiveTechnologySettings = true
                if routes.last != "system" { routes.append("system") }
            } else {
                utterance.voice = voice
            }
            utterance.postUtteranceDelay = 0

            let (stream, continuation) = AsyncStream<PCMBox>.makeStream()
            synthesizerInUse = true
            AudioGlue.synthesize(utterance, with: synthesizer, ending: speechEnd, into: continuation)
            // A sentence the synthesizer never reports finished must not hold up the reply.
            let watchdog = Task {
                try? await Task.sleep(for: .seconds(12))
                continuation.finish()
            }
            for await box in stream {
                if interruptRequested { break }
                guard let buffer = convertSpeech(box.buffer, to: speechFormat) else { continue }
                enqueue(buffer, on: speechPlayer, pending: pending, scheduledFrames: &scheduledFrames, startedAt: &playbackStartedAt)
            }
            watchdog.cancel()
            sentenceEnds.append((sentence, scheduledFrames))
        }

        // Wait for the last buffer to be played — but not forever: if the engine has stalled,
        // a reply that never "finishes" would leave the call deaf.
        let expected = Double(scheduledFrames) / speechFormat.sampleRate
        let deadline = Date.now.addingTimeInterval(expected + 4)
        while pending.value > 0, !interruptRequested {
            if !speakingDirectly, generation != graphGeneration {
                Diagnostics.note("graph was rebuilt while speaking; the rest of that sentence is lost")
                break
            }
            if Date.now > deadline {
                Diagnostics.note("playback stalled: \(pending.value) buffers never finished after \(Int(expected)) s of audio")
                speechPlayer.stop()
                break
            }
            try? await Task.sleep(for: .milliseconds(30))
        }

        guard interruptRequested else { return .finished }

        let player = speechPlayer
        var playedFrames: Int64 = 0
        if let renderTime = player.lastRenderTime, let playerTime = player.playerTime(forNodeTime: renderTime) {
            playedFrames = playerTime.sampleTime
        }
        if synthesizerInUse { synthesizer.stopSpeaking(at: .immediate) }
        player.stop()
        return .interrupted(spoken: Self.audiblePart(of: sentenceEnds, playedFrames: playedFrames))
    }

    // MARK: - Helpers

    /// Queues one piece of speech on the player and makes sure it is playing.
    private func enqueue(_ buffer: AVAudioPCMBuffer, on player: AVAudioPlayerNode, pending: LockedCounter,
                         scheduledFrames: inout Int64, startedAt: inout Date?) {
        // Playback that ran dry while this part was being made has moved on in silence. The
        // meter's timeline follows the player's, so the bars stay with the voice after the gap.
        if player.isPlaying, let rendered = player.lastRenderTime,
           let played = player.playerTime(forNodeTime: rendered) {
            let dry = Int(played.sampleTime) + Self.renderAhead - meter.frames
            if dry > 0 {
                meter.appendSilence(frames: dry)
                let milliseconds = Double(dry) * 1000 / buffer.format.sampleRate
                LevelTrace.record("gap", [milliseconds])
                if milliseconds >= 150 { Diagnostics.note("speech ran dry for \(Int(milliseconds)) ms while the next part was made") }
            }
        }
        if let samples = buffer.floatChannelData?[0] {
            meter.append(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
        }
        if firstPieceEnd == .max { firstPieceEnd = meter.frames }
        AudioGlue.schedule(buffer, on: player, pending: pending, clock: clock, endingAt: meter.frames, reply: replyNumber)
        scheduledFrames += Int64(buffer.frameLength)
        // A player started while its engine is stopped (a device change in progress) raises an
        // exception that can't be caught; the buffer stays queued and plays once the engine is back.
        guard !player.isPlaying, player.engine?.isRunning == true else { return }
        player.play()
        if startedAt == nil { startedAt = .now }
    }

    private func convertSpeech(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if speechConverter?.inputFormat != buffer.format || speechConverter?.outputFormat != format {
            speechConverter = AVAudioConverter(from: buffer.format, to: format)
        }
        guard let speechConverter else { return nil }
        return AudioGlue.convert(buffer, using: speechConverter, to: format)
    }

    private static func sentences(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        let parts = tokenizer.tokens(for: text.startIndex..<text.endIndex)
            .map { String(text[$0]).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? [text] : parts
    }

    private static func audiblePart(of sentences: [(text: String, endFrame: Int64)], playedFrames: Int64) -> String {
        var heard: [String] = []
        var start: Int64 = 0
        for sentence in sentences {
            if playedFrames >= sentence.endFrame {
                heard.append(sentence.text)
            } else if playedFrames > start, sentence.endFrame > start {
                let fraction = Double(playedFrames - start) / Double(sentence.endFrame - start)
                let words = sentence.text.split(separator: " ")
                let partial = words.prefix(Int(Double(words.count) * fraction)).joined(separator: " ")
                if !partial.isEmpty { heard.append(partial + " …") }
                break
            } else {
                break
            }
            start = sentence.endFrame
        }
        return heard.joined(separator: " ")
    }

    /// The voice for the language the text is written in: the user's pick, else the best installed one.
    private static func language(of text: String, fallback: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.german, .english]
        recognizer.processString(text)
        // Short or ambiguous text ("Okay.", a name) is easy to misjudge, and a wrong guess means
        // a sudden change of voice — so only leave the user's language when the evidence is strong.
        guard text.split(separator: " ").count >= 4,
              let (guess, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= 0.8 else { return fallback }
        return guess.rawValue
    }

    private func voice(for language: String) -> AVSpeechSynthesisVoice? {
        if let identifier = preferredVoices[language], let chosen = AVSpeechSynthesisVoice(identifier: identifier) {
            return chosen
        }
        return Self.voices(for: language).first ?? AVSpeechSynthesisVoice(language: language == "de" ? "de-DE" : "en-US")
    }

    /// Installed voices for "de" or "en", most natural first.
    static func voices(for language: String) -> [AVSpeechSynthesisVoice] {
        let preferredRegion = language == "de" ? "de-DE" : "en-US"
        func score(_ voice: AVSpeechSynthesisVoice) -> Int {
            // Eloquence and the classic MacinTalk voices are intelligible but robotic.
            let robotic = voice.identifier.contains("eloquence") || voice.identifier.contains("speech.synthesis")
            return voice.quality.rawValue * 10 - (robotic ? 5 : 0) + (voice.language == preferredRegion ? 1 : 0)
        }
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { score($0) != score($1) ? score($0) > score($1) : $0.name < $1.name }
    }

    static func label(for voice: AVSpeechSynthesisVoice) -> String {
        // The words macOS uses for the downloadable voices in Spoken Content.
        let quality: String? = switch voice.quality {
        case .premium: String(localized: "Premium")
        case .enhanced: String(localized: "Enhanced")
        default: nil
        }
        let region = Locale.current.localizedString(forRegionCode: Locale(identifier: voice.language).region?.identifier ?? "") ?? voice.language
        return quality.map { "\(voice.name) (\($0)) — \(region)" } ?? "\(voice.name) — \(region)"
    }

    /// Plays a short sample outside of a call, so a voice can be judged before choosing it.
    func preview(language: String) {
        say(language == "de"
            ? "Hallo, hier ist Claude. So klinge ich, wenn wir telefonieren."
            : "Hi, this is Claude. This is how I sound when we talk.", language: language)
    }

    /// Speaks a line straight to the speakers, outside a call: the voice sample, the welcome.
    func say(_ sample: String, language: String) {
        guard engine == nil else { return }
        synthesizer.stopSpeaking(at: .immediate)
        systemVoice.cancel()
        if usesSystemVoice(for: language) {
            systemVoice.speakAloud(sample)
            return
        }
        let utterance = AVSpeechUtterance(string: sample)
        utterance.voice = voice(for: language)
        synthesizer.speak(utterance)
    }
}
