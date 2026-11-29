import AppKit
@preconcurrency import AVFoundation
import os

/// The voice chosen in System Settings → Accessibility → Spoken Content, including Siri voices.
///
/// Siri voices are not offered to apps through `AVSpeechSynthesisVoice`. The system voice can
/// still be rendered to an audio file by macOS's own `say` tool, which is what this does — the
/// audio is then played through the call's engine like any other voice.
@MainActor
final class SystemVoice {
    private var running: Process?
    private var previewer: Process?
    /// Why the last `render` returned nil.
    private(set) var lastFailure = ""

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

    /// One sentence as audio, or nil if the system voice couldn't produce it.
    func render(_ text: String) async -> AVAudioPCMBuffer? {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("daydream-\(UUID().uuidString)")
        let input = base.appendingPathExtension("txt")
        let output = base.appendingPathExtension("aiff")
        defer {
            try? FileManager.default.removeItem(at: input)
            try? FileManager.default.removeItem(at: output)
        }

        do {
            // The text goes through a file so it is never interpreted as command-line options.
            try text.write(to: input, atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            process.arguments = ["-o", output.path, "-f", input.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            running = process
            // `say` normally takes about half a second; one that hangs must not hang the call.
            let watchdog = Task {
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled, process.isRunning {
                    Diagnostics.note("say did not finish within 8 s; terminated")
                    process.terminate()
                }
            }
            defer { watchdog.cancel() }
            try await Self.run(process)
            running = nil

            let file = try AVAudioFile(forReading: output)
            guard file.length > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
                lastFailure = "empty file"
                return nil
            }
            try file.read(into: buffer)
            return buffer
        } catch {
            running = nil
            lastFailure = error.localizedDescription
            Logger.daydream.error("System voice produced no audio: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private nonisolated static func run(_ process: Process) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { _ in continuation.resume() }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    /// Plays a sample straight to the speakers (used for the menu preview, outside a call).
    func speakAloud(_ text: String) {
        stopPreview()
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

    private func stopPreview() {
        if let previewer, previewer.isRunning { previewer.terminate() }
        previewer = nil
    }

    func cancel() {
        stopPreview()
        if let running, running.isRunning { running.terminate() }
    }
}
