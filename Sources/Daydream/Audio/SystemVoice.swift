import AppKit
@preconcurrency import AVFoundation
import os

/// The voice chosen in System Settings → Accessibility → Spoken Content, including Siri voices.
///
/// Siri voices are not offered to apps through `AVSpeechSynthesisVoice`. During a call the
/// synthesizer is asked for the user's Spoken Content voice instead (see `AudioPipeline.speak`);
/// outside one, a sample is spoken by macOS's own `say` tool.
@MainActor
final class SystemVoice {
    private var previewer: Process?

    /// True when the system voice for `language` is one apps can't select directly (a Siri voice).
    static func isOnlyReachableHere(language: String) -> Bool {
        let selections = UserDefaults(suiteName: "com.apple.Accessibility")?
            .array(forKey: "SpokenContentDefaultVoiceSelectionsByLanguage") ?? []
        for (index, entry) in selections.enumerated() {
            guard let code = entry as? String, code.hasPrefix(language), index + 1 < selections.count,
                  let voiceID = (selections[index + 1] as? [String: Any])?["voiceId"] as? String else { continue }
            return AVSpeechSynthesisVoice(identifier: voiceID) == nil
        }
        return false
    }

    /// Plays a sample straight to the speakers (used for the menu preview, outside a call).
    func speakAloud(_ text: String) {
        cancel()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        // "--" ends the options, so the sample can never be read as one.
        process.arguments = ["--", text]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            previewer = process
        } catch {
            Logger.daydream.error("Voice preview failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func cancel() {
        if let previewer, previewer.isRunning { previewer.terminate() }
        previewer = nil
    }
}
