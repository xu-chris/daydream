@preconcurrency import AVFoundation

/// Speech spoken straight to the speakers, as it is synthesized.
///
/// The call's own engine plays through the microphone's voice processing, which makes echo
/// cancellation possible but narrows the sound to that of a phone line — and the Mac's system
/// voice has to be rendered into a file first, which costs half a second a sentence. Spoken
/// directly, a voice sounds the way it does everywhere else on the Mac and starts at once.
/// The price: the microphone hears the voice, so telling it apart from the user is left to
/// `EchoGate` and the level check.
@MainActor
final class LiveSpeech: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var finished: CheckedContinuation<Void, Never>?
    /// The system voice's `say`, while it is speaking.
    private var process: Process?
    private(set) var isPaused = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Speaks one sentence with an installed voice; returns when it has been spoken or stopped.
    func speak(_ text: String, voice: AVSpeechSynthesisVoice?) async {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.postUtteranceDelay = 0
        await withCheckedContinuation { continuation in
            finished = continuation
            synthesizer.speak(utterance)
        }
    }

    /// Speaks one sentence with the Mac's system voice (see `SystemVoice`), live.
    func speakWithSystemVoice(_ text: String) async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        // "--" ends the options, so the text can never be read as one.
        process.arguments = ["--", text]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        self.process = process
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in continuation.resume() }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume()
            }
        }
        self.process = nil
    }

    func stop() {
        isPaused = false
        synthesizer.stopSpeaking(at: .immediate)
        if let process, process.isRunning {
            // A stopped process doesn't act on a request to end until it is running again.
            kill(process.processIdentifier, SIGCONT)
            process.terminate()
        }
    }

    /// Falls silent mid-word, to carry on from there.
    func pause() {
        guard !isPaused else { return }
        isPaused = true
        synthesizer.pauseSpeaking(at: .immediate)
        if let process, process.isRunning { kill(process.processIdentifier, SIGSTOP) }
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        synthesizer.continueSpeaking()
        if let process, process.isRunning { kill(process.processIdentifier, SIGCONT) }
    }

    // The synthesizer reports on a thread of its choosing; either way the sentence is over.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.sentenceEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.sentenceEnded() }
    }

    private func sentenceEnded() {
        finished?.resume()
        finished = nil
    }
}
