@preconcurrency import AVFoundation
import DaydreamCore
import os

/// Plays the call's sounds. What they sound like is decided by `ChimeSynth`.
@MainActor
final class Chimes {
    typealias Sound = ChimeSynth.Sound

    /// The engine and its player. Only ever touched on `queue`: starting an engine blocks for
    /// as long as the audio device takes to reconfigure — seconds, right when a call connects or
    /// ends — and that must not freeze the interface.
    private final class Output: @unchecked Sendable {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        /// Sounds are rendered once and kept: a tap must play the instant it is asked for.
        var cache: [Sound: AVAudioPCMBuffer] = [:]
    }

    private let output = Output()
    private let queue = DispatchQueue(label: "daydream.chimes")
    private var ringing: Task<Void, Never>?
    private var thinking: Task<Void, Never>?

    init() {
        queue.async { [output] in
            output.engine.attach(output.player)
            output.engine.connect(output.player, to: output.engine.mainMixerNode, format: output.format)
            for sound in Sound.allCases { _ = Self.buffer(for: sound, in: output) }
        }
    }

    /// Plays a sound.
    func play(_ sound: Sound) {
        queue.async { [output] in
            guard let buffer = Self.buffer(for: sound, in: output) else { return }
            do {
                if !output.engine.isRunning { try output.engine.start() }
                output.player.scheduleBuffer(buffer, at: nil, options: [])
                output.player.play()
            } catch {
                Logger.daydream.error("Chime failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// While the chat works: a muffled snap when an answer hasn't come within a moment, then one
    /// every seven seconds or so, never quite on a beat — a sign that it is still at it, not a
    /// rhythm to count.
    func startThinking() {
        stopThinking()
        thinking = Task { [weak self] in
            // After the "got it" tap of the handover; a quick answer comes before any snap.
            try? await Task.sleep(for: .seconds(0.8))
            var alternate = false
            while !Task.isCancelled {
                self?.play(alternate ? .workingAlternate : .working)
                alternate.toggle()
                try? await Task.sleep(for: .seconds(Double.random(in: 6...8)))
            }
        }
    }

    /// No more snaps; one already sounding is over within a tenth of a second.
    func stopThinking() {
        thinking?.cancel()
        thinking = nil
    }

    func startRinging(_ sound: Sound) {
        stopRinging()
        ringing = Task { [weak self] in
            while !Task.isCancelled {
                self?.play(sound)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func stopRinging() {
        ringing?.cancel()
        ringing = nil
        queue.async { [output] in output.player.stop() }
    }

    private nonisolated static func buffer(for sound: Sound, in output: Output) -> AVAudioPCMBuffer? {
        if let cached = output.cache[sound] { return cached }
        guard let rendered = render(sound, format: output.format) else { return nil }
        output.cache[sound] = rendered
        return rendered
    }

    private nonisolated static func render(_ sound: Sound, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let stereo = ChimeSynth.stereo(for: sound, sampleRate: format.sampleRate)
        let count = stereo.left.count
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let channels = buffer.floatChannelData, format.channelCount >= 2 else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        stereo.left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress!, count: count) }
        stereo.right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress!, count: count) }
        return buffer
    }
}
