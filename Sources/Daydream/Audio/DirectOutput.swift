@preconcurrency import AVFoundation

/// Speech played on an engine of its own, outside the call's voice processing — when
/// `tune.directSpeech` is on (`defaults write app.daydream.mac tune.directSpeech -bool YES`).
///
/// The call's own engine plays through the microphone's voice processing, which makes echo
/// cancellation possible but narrows the sound to that of a phone line. Played here, a voice
/// sounds the way it does everywhere else on the Mac — and because the audio still passes
/// through Daydream, its waveform drives the level bars as it plays. The price: the microphone
/// hears the voice, so telling it apart from the user is left to `EchoGate` and the level check.
@MainActor
final class DirectOutput {
    /// What it plays: speech is converted to this before it is queued.
    static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!

    private var engine: AVAudioEngine?
    /// The player, while the engine runs.
    private(set) var player: AVAudioPlayerNode?

    /// How long sound takes from being played to being heard (the device's own delay —
    /// a few milliseconds on built-in speakers, a fifth of a second or more over Bluetooth).
    var latency: TimeInterval { engine?.outputNode.presentationLatency ?? 0 }

    /// Makes sure the engine is running, and returns its player.
    @discardableResult
    func start() throws -> AVAudioPlayerNode {
        // A change of output device stops the engine; it is built again for the new one.
        if let engine, let player, engine.isRunning { return player }
        stop()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        // The mixer takes the speech to whatever rate and channels the device wants.
        engine.connect(player, to: engine.mainMixerNode, format: Self.format)
        LevelTrace.watch(engine.mainMixerNode)
        engine.prepare()
        try engine.start()
        Diagnostics.note("direct output started (device delay \(Int(engine.outputNode.presentationLatency * 1000)) ms)")
        self.engine = engine
        self.player = player
        return player
    }

    func stop() {
        player?.stop()
        if LevelTrace.isOn { engine?.mainMixerNode.removeTap(onBus: 0) }
        engine?.stop()
        player = nil
        engine = nil
    }
}
