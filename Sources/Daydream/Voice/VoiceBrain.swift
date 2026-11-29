import Foundation
import os

/// Where the `claude` command-line tool lives.
enum ClaudeCLI {
    struct Missing: LocalizedError {
        var errorDescription: String? { "Claude Code (`claude`) wasn't found. Install it, then call again." }
    }

    static func find() -> URL? {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
}

/// The voice on the other end of the line.
///
/// A conversation only feels live if replies start within about a second, so the call is not
/// driven by a coding agent making tool calls. Instead Daydream keeps one small, fast Claude
/// session open for the length of the call (through the `claude` CLI's streaming JSON mode, using
/// the user's existing login). What the user says goes in as it is transcribed; the reply
/// streams back token by token and is spoken sentence by sentence while it is still being written.
/// What a call needs from the voice, whichever assistant provides it.
@MainActor
protocol VoiceEngine: AnyObject {
    /// Who the voice is to the user: "Claude", "Codex".
    var name: String { get }
    func start(systemPrompt: String, folder: String) throws
    /// Sends what the user said (with what they showed) and returns the reply as it is written.
    func send(text: String, images: [Data]) -> AsyncStream<VoiceBrain.Event>
    /// Stops the reply being written right now (the user started talking).
    func interrupt()
    /// Gives up on the reply being waited for (nothing came back in time).
    func giveUp(_ message: String)
    func stop()
}

/// Which assistant speaks on a call. Daydream needs one of them installed and signed in, not a
/// particular one.
@MainActor
enum VoiceEngines {
    struct NoneInstalled: LocalizedError {
        var errorDescription: String? { "Daydream needs Claude Code or Codex on this Mac for its voice. Install one and sign in, then call again." }
    }

    /// The engine to use. Nobody should have to choose this: the voice is the assistant being
    /// called when that one is installed (calling a Codex chat, Codex speaks), and otherwise
    /// whichever is. `override` is a hidden default for testing ("claude" or "codex").
    static func make(calling client: String?, override: String) throws -> any VoiceEngine {
        let claude = ClaudeCLI.find() != nil
        let codex = CodexCLI.find() != nil
        let wanted = ["claude", "codex"].contains(override) ? override
            : client?.localizedCaseInsensitiveContains("codex") == true ? "codex"
            : client?.localizedCaseInsensitiveContains("claude") == true ? "claude" : ""
        switch wanted {
        case "codex" where codex: return CodexVoice()
        case "claude" where claude: return VoiceBrain()
        default:
            if claude { return VoiceBrain() }
            if codex { return CodexVoice() }
            throw NoneInstalled()
        }
    }

    static var installed: (claude: Bool, codex: Bool) { (ClaudeCLI.find() != nil, CodexCLI.find() != nil) }
}

@MainActor
final class VoiceBrain: VoiceEngine {
    let name = "Claude"

    enum Event: Sendable {
        case text(String)
        case done(interrupted: Bool)
        case failed(String)
    }

    private var process: Process?
    private var writer: Writer?
    private var reader: Task<Void, Never>?
    private var current: AsyncStream<Event>.Continuation?
    /// Messages sent / replies completed. A reply's events belong to the newest message only
    /// once every earlier one has reported its result (an interrupted reply still reports one).
    private var sent = 0
    private var completed = 0
    /// Counts sessions, so that a previous session's reader can't end the current one's reply.
    private var generation = 0
    /// A message that has to wait until the reply before it (just interrupted) has wound down.
    /// Writing it earlier leaves no way to tell which reply the following text belongs to.
    private var queued: [String: Any]?
    private var queueTimeout: Task<Void, Never>?

    func start(systemPrompt: String, folder: String) throws {
        let model = UserDefaults.standard.string(forKey: "voiceModel") ?? "haiku"
        stop()
        guard let executable = ClaudeCLI.find() else { throw ClaudeCLI.Missing() }

        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--include-partial-messages",
            "--verbose",
            "--model", model,
            "--effort", "low",
            "--system-prompt", systemPrompt,
            // A phone voice, not an agent: no tools, no project settings, nothing saved to history.
            "--tools", "",
            "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
            "--setting-sources", "",
            "--no-session-persistence",
        ]
        process.currentDirectoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment

        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        // What the CLI complains about (not signed in, rate limited, bad flag) is the only clue
        // when the voice stays silent, so it goes to the diagnostics log.
        let stderr = Pipe()
        process.standardError = stderr
        Self.logErrors(from: stderr.fileHandleForReading)
        try process.run()
        Diagnostics.note("voice session started (model \(model))")

        self.process = process
        // Only this session's writer may report a failure: a write still queued for the previous
        // session's dead process fails late, when a new session is already running.
        let writing = generation + 1
        writer = Writer(handle: stdin.fileHandleForWriting) { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == writing else { return }
                self.finish(.failed("The voice session closed its input."))
            }
        }
        sent = 0
        completed = 0
        queued = nil
        generation += 1
        let session = generation

        let lines = Self.lines(from: stdout.fileHandleForReading)
        reader = Task { [weak self] in
            for await line in lines {
                guard let self, self.generation == session else { return }
                self.handle(line)
            }
            // Only the session that is still current may report its own end.
            guard let self, self.generation == session, !Task.isCancelled else { return }
            self.finish(.failed("The voice session ended unexpectedly."))
        }
    }

    /// Sends what the user said (with what they showed) and returns the reply as it is written.
    func send(text: String, images: [Data]) -> AsyncStream<Event> {
        finish(.done(interrupted: true))
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        guard let writer else {
            continuation.yield(.failed("The voice session isn't running."))
            continuation.finish()
            return stream
        }
        current = continuation

        var content: [[String: Any]] = images.map {
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0.base64EncodedString()]]
        }
        content.append(["type": "text", "text": text])
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": content]]

        queueTimeout?.cancel()
        if completed < sent {
            // The previous reply is still winding down. Make sure it is stopping, and send this
            // once it has reported back — or give the session up if it never does.
            interrupt()
            queued = message
            let session = generation
            queueTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard let self, !Task.isCancelled, self.generation == session, self.queued != nil else { return }
                Diagnostics.note("voice session never confirmed an interrupted reply")
                self.queued = nil
                self.finish(.failed("The voice session stopped responding."))
            }
        } else {
            sent += 1
            writer.write(message)
        }
        return stream
    }

    /// Stops the reply being written right now (the user started talking).
    func interrupt() {
        guard completed < sent else { return }
        writer?.write(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"]])
    }

    /// Gives up on the reply being waited for (nothing came back in time).
    func giveUp(_ message: String) {
        finish(.failed(message))
    }

    func stop() {
        generation += 1
        queued = nil
        queueTimeout?.cancel()
        reader?.cancel()
        reader = nil
        finish(.done(interrupted: true))
        writer?.close()
        writer = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
    }

    // MARK: - Reading the stream

    private func handle(_ line: Data) {
        guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = event["type"] as? String else { return }

        switch type {
        case "stream_event":
            guard completed == sent - 1, queued == nil,
                  let inner = event["event"] as? [String: Any], inner["type"] as? String == "content_block_delta",
                  let delta = inner["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return }
            current?.yield(.text(text))
        case "result":
            // Never past what was sent: a stray extra result must not leave every later reply unheard.
            completed = min(completed + 1, sent)
            if completed == sent, let message = queued {
                // The interrupted reply is done; now the waiting message can go.
                queued = nil
                queueTimeout?.cancel()
                sent += 1
                writer?.write(message)
                return
            }
            guard completed == sent else { return }
            let subtype = event["subtype"] as? String ?? ""
            if subtype == "success" || subtype == "error_during_execution" {
                finish(.done(interrupted: subtype != "success"))
            } else {
                Logger.daydream.error("Voice session error: \(subtype, privacy: .public)")
                finish(.failed("The voice session reported an error (\(subtype))."))
            }
        default:
            break
        }
    }

    private func finish(_ event: Event) {
        current?.yield(event)
        current?.finish()
        current = nil
    }

    nonisolated static func logErrors(from handle: FileHandle) {
        handle.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data.prefix(400), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { Diagnostics.note("voice session stderr: \(text)") }
        }
    }

    nonisolated static func lines(from handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            let buffer = LineBuffer()
            handle.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    continuation.finish()
                    return
                }
                for line in buffer.append(data) { continuation.yield(line) }
            }
        }
    }
}

/// Splits a byte stream into newline-terminated lines.
/// Safe to share: only ever touched from the pipe's reader queue, which runs one handler at a time.
final class LineBuffer: @unchecked Sendable {
    private var pending = Data()

    func append(_ data: Data) -> [Data] {
        pending.append(data)
        var lines: [Data] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            lines.append(pending[pending.startIndex..<newline])
            pending = Data(pending[pending.index(after: newline)...])
        }
        return lines
    }
}

/// Writes JSON lines to the session's input off the main thread (images make them large).
/// Safe to share: the file handle is only ever touched on `queue`.
final class Writer: @unchecked Sendable {
    private let handle: FileHandle
    private let queue = DispatchQueue(label: "daydream.brain.writer")
    private let onFailure: @Sendable () -> Void

    init(handle: FileHandle, onFailure: @escaping @Sendable () -> Void) {
        self.handle = handle
        self.onFailure = onFailure
    }

    func write(_ object: [String: Any]) {
        guard let json = try? JSONSerialization.data(withJSONObject: object) else { return }
        let line = json + Data([0x0A])
        queue.async { [handle, onFailure] in
            do {
                try handle.write(contentsOf: line)
            } catch {
                Diagnostics.note("write to voice session failed: \(error.localizedDescription)")
                onFailure()
            }
        }
    }

    func close() {
        queue.async { [handle] in try? handle.close() }
    }
}
