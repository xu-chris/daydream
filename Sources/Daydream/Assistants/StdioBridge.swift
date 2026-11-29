import DaydreamCore
import Foundation
import os

/// Daydream as a program an assistant starts itself: `Daydream mcp`.
///
/// Some apps — Claude's desktop app among them — can't be given the address of a local server;
/// they start a program and talk MCP to it over its standard input and output. Run this way,
/// Daydream shows no interface. It passes every message on to the Daydream that is running in
/// the menu bar (starting it if need be) and hands the answers back.
enum StdioBridge {
    static let argument = "mcp"

    static func run() async {
        let bridge = Bridge()
        do {
            for try await line in FileHandle.standardInput.bytes.lines {
                let message = Data(line.utf8)
                guard !message.isEmpty else { continue }
                await bridge.accept(message)
            }
        } catch {
            // Input closed with an error: the assistant has gone away.
        }
        // Requests still under way get their answers before the program ends.
        await bridge.finish()
    }
}

/// One conversation between an assistant and the running Daydream.
private actor Bridge {
    private let endpoint: URL
    private let session: URLSession
    /// Given by Daydream on `initialize`; identifies this chat on every later message.
    private var sessionID: String?
    /// Requests under way, by their JSON-RPC id, so the assistant can cancel one.
    private var running: [String: Task<Void, Never>] = [:]
    private var triedLaunching = false

    init() {
        let stored = UserDefaults.standard.integer(forKey: "port")
        // The same secret the app reads: both are this program, run by the same user.
        endpoint = URL(string: ServerAccess.address(port: stored == 0 ? 4747 : stored, token: ServerToken.current))!
        let configuration = URLSessionConfiguration.ephemeral
        // `listen` waits for minutes; Daydream keeps the connection alive with pings meanwhile.
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 24 * 3600
        session = URLSession(configuration: configuration)
    }

    func accept(_ message: Data) async {
        let object = (try? JSONSerialization.jsonObject(with: message)) as? [String: Any]
        let method = object?["method"] as? String
        let id = object?["id"].flatMap(Self.key)

        // The assistant gave up on a request: closing its connection tells Daydream to stop waiting.
        if method == "notifications/cancelled",
           let cancelled = (object?["params"] as? [String: Any])?["requestId"].flatMap(Self.key) {
            running.removeValue(forKey: cancelled)?.cancel()
            return
        }

        // The first message must be answered before the next goes out: it yields the session.
        if method == "initialize" {
            await forward(message, id: object?["id"])
            return
        }
        let task = Task { await self.forward(message, id: object?["id"]) }
        if let id {
            running[id] = task
            Task {
                await task.value
                self.finished(id, task)
            }
        }
    }

    /// Waits for every request still being answered.
    func finish() async {
        for task in running.values { await task.value }
    }

    private func finished(_ id: String, _ task: Task<Void, Never>) {
        if running[id] == task { running[id] = nil }
    }

    private func forward(_ message: Data, id: Any?) async {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = message
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }

        // Daydream may not be running, or may be restarting: start it once and keep trying a while.
        var refusal: String?
        attempts: for _ in 0..<24 {
            do {
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else { break }
                if let given = http.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionID = given }
                var answered = false
                if http.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("text/event-stream") == true {
                    for try await line in bytes.lines where line.hasPrefix("data: ") {
                        Self.emit(Data(line.dropFirst(6).utf8))
                        answered = true
                    }
                } else {
                    var body = Data()
                    for try await byte in bytes { body.append(byte) }
                    if http.statusCode == 200, !body.isEmpty {
                        Self.emit(body)
                        answered = true
                    } else if http.statusCode >= 400 {
                        refusal = "Daydream refused the request (HTTP \(http.statusCode))."
                        break attempts
                    }
                }
                // A notification needs no answer. A request whose stream simply ended — Daydream
                // quit or was rebuilt while it was waiting — is asked again once Daydream is back.
                if answered || id == nil { return }
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch let error as URLError where error.code == .cannotConnectToHost || error.code == .networkConnectionLost {
                if !triedLaunching {
                    triedLaunching = true
                    Self.launchDaydream()
                }
            } catch {
                // Standard error is the assistant's log of this program; say why it failed.
                FileHandle.standardError.write(Data("daydream: \(error)\n".utf8))
                break
            }
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return }
        }
        // A request must always get an answer, or the assistant waits forever.
        if let id {
            let failure: [String: Any] = ["jsonrpc": "2.0", "id": id,
                                          "error": ["code": -32000, "message": refusal ?? "Daydream isn't running and could not be started."]]
            if let data = try? JSONSerialization.data(withJSONObject: failure) { Self.emit(data) }
        }
    }

    /// One message per line on standard output; nothing else may ever be written there.
    private static func emit(_ message: Data) {
        let line = Data(message.filter { $0 != 0x0A && $0 != 0x0D }) + Data([0x0A])
        output.withLock { try? $0.write(contentsOf: line) }
    }

    private static let output = OSAllocatedUnfairLock(initialState: FileHandle.standardOutput)

    private static func key(_ id: Any) -> String? {
        if let text = id as? String { return "s:\(text)" }
        if let number = id as? NSNumber { return "n:\(number)" }
        return nil
    }

    /// Opens the app this program is part of, in the background.
    private static func launchDaydream() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-g", Bundle.main.bundlePath]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            FileHandle.standardError.write(Data("daydream: could not open the app: \(error.localizedDescription)\n".utf8))
        }
    }
}
