import Foundation
import os

/// Where the `codex` command-line tool lives.
enum CodexCLI {
    static func find() -> URL? {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.npm-global/bin/codex"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
}

/// The voice, spoken by Codex.
///
/// The same job as `VoiceBrain`, through Codex's app server (`codex app-server`): one process
/// and one conversation for the length of the call, replies streamed as they are written.
///
/// A phone voice must not be an agent. Codex has no switch for "no tools" (the `claude` CLI has
/// one), so the session is kept as far from being one as it can be: a home folder of its own
/// that holds nothing but the user's sign-in (so none of their MCP servers, hooks or plugins
/// load), an empty working folder, read-only, never asked for approval, and told it has no
/// tools. That last part is an instruction, not a lock: its shell remains, read-only.
@MainActor
final class CodexVoice: VoiceEngine {
    let name = "Codex"

    private struct NotSignedIn: LocalizedError {
        var errorDescription: String? { "Codex isn't signed in. Run `codex login` in a terminal, then call again." }
    }

    private var process: Process?
    private var writer: Writer?
    private var reader: Task<Void, Never>?
    private var current: AsyncStream<VoiceBrain.Event>.Continuation?
    /// Counts sessions, so that a previous session's reader can't touch the current one.
    private var generation = 0
    private var nextID = 0
    /// What each request sent to Codex was, by its id, to make sense of the answer.
    private var pending: [Int: Request] = [:]

    private enum Request { case initialize, models, thread, turn, other }

    private var systemPrompt = ""
    private var workingFolder = ""
    /// The conversation, once Codex has opened it.
    private var thread: String?
    /// A reply is being written (from `turn/start` until Codex reports the turn completed).
    private var turnRunning = false
    /// The running turn's id, needed to interrupt it; known a moment after it starts.
    private var turn: String?
    private var interruptWanted = false
    /// False once the running turn's reply is no longer wanted (interrupted, or superseded).
    private var delivering = false
    /// A message waiting for the conversation to open, or for an interrupted reply to wind down.
    private var queued: [[String: Any]]?
    private var queueTimeout: Task<Void, Never>?

    func start(systemPrompt: String, folder: String) throws {
        stop()
        guard let executable = CodexCLI.find() else { throw VoiceEngines.NoneInstalled() }
        let home = try Self.privateHome()

        let process = Process()
        process.executableURL = executable
        process.arguments = ["app-server"]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        environment["CODEX_HOME"] = home.path
        process.environment = environment
        let empty = home.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        process.currentDirectoryURL = empty

        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        VoiceBrain.logErrors(from: stderr.fileHandleForReading)
        try process.run()
        Diagnostics.note("voice session started (Codex)")

        self.process = process
        self.systemPrompt = systemPrompt
        workingFolder = empty.path
        // Only this session's writer may report a failure: a write still queued for the previous
        // session's dead process fails late, when a new session is already running.
        let writing = generation + 1
        writer = Writer(handle: stdin.fileHandleForWriting) { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == writing else { return }
                self.finish(.failed("The voice session closed its input."))
            }
        }
        generation += 1
        let session = generation

        request(.initialize, "initialize", ["clientInfo": ["name": "daydream", "title": "Daydream", "version": "0.1.0"], "capabilities": NSNull()])

        let lines = VoiceBrain.lines(from: stdout.fileHandleForReading)
        reader = Task { [weak self] in
            for await line in lines {
                guard let self, self.generation == session else { return }
                self.handle(line)
            }
            guard let self, self.generation == session, !Task.isCancelled else { return }
            self.finish(.failed("The voice session ended unexpectedly."))
        }
    }

    func send(text: String, images: [Data]) -> AsyncStream<VoiceBrain.Event> {
        finish(.done(interrupted: true))
        let (stream, continuation) = AsyncStream<VoiceBrain.Event>.makeStream()
        guard writer != nil else {
            continuation.yield(.failed("The voice session isn't running."))
            continuation.finish()
            return stream
        }
        current = continuation

        var input: [[String: Any]] = images.map {
            ["type": "image", "url": "data:image/jpeg;base64,\($0.base64EncodedString())"]
        }
        input.append(["type": "text", "text": text, "text_elements": [Any]()])

        queueTimeout?.cancel()
        if thread != nil, !turnRunning {
            startTurn(input)
        } else {
            // Either the conversation is still opening, or the previous reply is winding down.
            // In the second case make sure it is stopping, and give the session up if it never does.
            queued = input
            if turnRunning { interrupt() }
            let session = generation
            // Opening the conversation takes a few seconds; winding a reply down, a moment.
            let patience: Double = thread == nil ? 20 : 6
            queueTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(patience))
                guard let self, !Task.isCancelled, self.generation == session, self.queued != nil else { return }
                Diagnostics.note("Codex voice session did not become ready for the next message")
                self.queued = nil
                self.finish(.failed("The voice session stopped responding."))
            }
        }
        return stream
    }

    func interrupt() {
        guard turnRunning else { return }
        delivering = false
        guard let thread, let turn else {
            // The turn has started but Codex hasn't said which it is yet; interrupt when it does.
            interruptWanted = true
            return
        }
        interruptWanted = false
        request(.other, "turn/interrupt", ["threadId": thread, "turnId": turn])
    }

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
        pending = [:]
        thread = nil
        turn = nil
        turnRunning = false
        interruptWanted = false
        delivering = false
        failed = nil
    }

    // MARK: - Talking to the app server

    private func request(_ kind: Request, _ method: String, _ params: [String: Any]) {
        nextID += 1
        pending[nextID] = kind
        writer?.write(["id": nextID, "method": method, "params": params])
    }

    private func startTurn(_ input: [[String: Any]]) {
        guard let thread else { return }
        turnRunning = true
        delivering = true
        turn = nil
        interruptWanted = false
        request(.turn, "turn/start", ["threadId": thread, "input": input, "effort": "low"])
    }

    private func handle(_ line: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        let params = message["params"] as? [String: Any] ?? [:]

        if let method = message["method"] as? String {
            if let id = message["id"] {
                // Codex asking for something (an approval): a phone voice grants nothing.
                writer?.write(["id": id, "error": ["code": -32601, "message": "Not available on a voice call."]])
                return
            }
            switch method {
            case "turn/started":
                noteTurn((params["turn"] as? [String: Any])?["id"] as? String)
            case "item/agentMessage/delta":
                guard delivering, let text = params["delta"] as? String else { return }
                current?.yield(.text(text))
            case "turn/completed":
                turnCompleted(status: (params["turn"] as? [String: Any])?["status"] as? String ?? "")
            case "error":
                // Codex retries by itself where it can; only a final error ends the reply.
                guard params["willRetry"] as? Bool != true else { return }
                let text = (params["error"] as? [String: Any])?["message"] as? String ?? "unknown error"
                Diagnostics.note("Codex voice session error: \(text.prefix(300))")
                failed = String(text.prefix(200))
            default:
                break
            }
            return
        }

        guard let id = (message["id"] as? NSNumber)?.intValue, let kind = pending.removeValue(forKey: id) else { return }
        if let error = message["error"] as? [String: Any] {
            let text = error["message"] as? String ?? "unknown error"
            Diagnostics.note("Codex voice session refused a request: \(text.prefix(300))")
            if kind != .other { finish(.failed("The voice session reported an error (\(text.prefix(120))).")) }
            if kind == .turn { turnRunning = false }
            return
        }
        let result = message["result"] as? [String: Any] ?? [:]
        switch kind {
        case .initialize:
            writer?.write(["method": "initialized"])
            request(.models, "model/list", [:])
        case .models:
            openThread(model: Self.model(from: result["data"] as? [[String: Any]] ?? []))
        case .thread:
            thread = (result["thread"] as? [String: Any])?["id"] as? String
            if let input = queued, thread != nil {
                queued = nil
                queueTimeout?.cancel()
                startTurn(input)
            }
        case .turn:
            noteTurn((result["turn"] as? [String: Any])?["id"] as? String)
        case .other:
            break
        }
    }

    /// The last error Codex reported for the running turn; it becomes the reply's outcome.
    private var failed: String?

    private func noteTurn(_ id: String?) {
        guard turnRunning, let id else { return }
        turn = id
        if interruptWanted { interrupt() }
    }

    private func turnCompleted(status: String) {
        let wanted = delivering
        let failure = failed
        turnRunning = false
        turn = nil
        delivering = false
        failed = nil
        if let input = queued {
            // The interrupted reply has wound down; now the waiting message can go.
            queued = nil
            queueTimeout?.cancel()
            startTurn(input)
            return
        }
        if let failure {
            finish(.failed("The voice session reported an error (\(failure))."))
        } else if wanted || status == "interrupted" {
            finish(.done(interrupted: status != "completed"))
        }
    }

    private func openThread(model: String?) {
        var params: [String: Any] = [
            "cwd": workingFolder,
            "approvalPolicy": "never",
            "sandbox": "read-only",
            "ephemeral": true,
            "baseInstructions": systemPrompt + "\n\nYou have no tools on this call: never run commands, read files or search. Only speak.",
            "config": ["features": ["apps": false]],
        ]
        if let model { params["model"] = model }
        request(.thread, "thread/start", params)
    }

    /// The model for the voice: the one named in defaults (`voiceModelCodex`), else Codex's own
    /// default from its list. The user's configured default isn't used — their configuration
    /// isn't loaded at all — and may not be one their account can use here.
    private static func model(from list: [[String: Any]]) -> String? {
        if let chosen = UserDefaults.standard.string(forKey: "voiceModelCodex"), !chosen.isEmpty { return chosen }
        let standard = list.first { $0["isDefault"] as? Bool == true } ?? list.first
        return standard?["id"] as? String ?? standard?["model"] as? String
    }

    private func finish(_ event: VoiceBrain.Event) {
        current?.yield(event)
        current?.finish()
        current = nil
    }

    /// A home folder for the voice's Codex that holds only the sign-in, linked from the user's
    /// own so that renewed tokens are kept. Without it Codex would load every MCP server, hook
    /// and plugin the user has set up — slow, and it would hand the voice their tools.
    private static func privateHome() throws -> URL {
        let manager = FileManager.default
        let own = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? manager.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let signIn = own.appendingPathComponent("auth.json")
        guard manager.fileExists(atPath: signIn.path) else { throw NotSignedIn() }

        let home = AppFolder.url.appendingPathComponent("codex-voice", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        let link = home.appendingPathComponent("auth.json")
        if (try? manager.destinationOfSymbolicLink(atPath: link.path)) != signIn.path {
            try? manager.removeItem(at: link)
            try manager.createSymbolicLink(at: link, withDestinationURL: signIn)
        }
        return home
    }
}
