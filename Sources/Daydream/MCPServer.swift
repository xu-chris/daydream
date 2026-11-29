import DaydreamCore
import Foundation
import Network

/// A minimal MCP "Streamable HTTP" server bound to localhost.
///
/// Plain requests are answered with JSON. `tools/call` is answered as a short SSE stream so
/// that a tool which blocks for minutes (waiting for the user to speak) keeps the connection
/// alive with comment pings.
final class MCPServer: Sendable {
    struct Reply: Sendable {
        /// JSON-RPC response; nil for notifications.
        var body: Data?
        /// Set when a session was just created (on `initialize`).
        var newSessionID: String?
    }

    /// Takes a JSON-RPC payload and the client's session id, if it sent one.
    typealias Handler = @Sendable (Data, String?) async -> Reply

    private let listener: NWListener
    private let handler: Handler
    private let queue = DispatchQueue(label: "daydream.mcp")

    init(port: UInt16, handler: @escaping Handler) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? 4747)
        listener = try NWListener(using: parameters)
        self.handler = handler
    }

    func start(onFailure: @escaping @Sendable (String) -> Void) {
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state { onFailure(error.localizedDescription) }
        }
        listener.newConnectionHandler = { [handler, queue] connection in
            connection.start(queue: queue)
            Task { await Self.serve(connection, handler: handler) }
        }
        listener.start(queue: queue)
    }

    // MARK: - Connection handling

    private struct Request {
        var method: String
        var headers: [String: String]
        var body: Data
    }

    private static func serve(_ connection: NWConnection, handler: @escaping Handler) async {
        defer { connection.cancel() }
        do {
            guard let request = try await readRequest(connection) else { return }

            // A web page must never reach this server. Browsers send Origin on cross-site requests,
            // and after DNS rebinding they still send the attacker's name as Host; both are refused.
            if let origin = request.headers["origin"], !isLocal(origin: origin) {
                try await connection.sendAll(plain(403, "Forbidden"))
                return
            }
            if let host = request.headers["host"], !isLocal(host: host) {
                try await connection.sendAll(plain(403, "Forbidden"))
                return
            }

            switch request.method {
            case "POST":
                // MCP is JSON. A form or plain-text post (what a page can send without the browser
                // asking this server first) is not a client.
                guard request.headers["content-type"]?.lowercased().hasPrefix("application/json") == true else {
                    try await connection.sendAll(plain(415, "Unsupported Media Type"))
                    return
                }
                try await handlePost(request.body, session: request.headers["mcp-session-id"], connection: connection, handler: handler)
            case "DELETE":
                try await connection.sendAll(plain(200, "OK"))
            default:
                try await connection.sendAll(plain(405, "Method Not Allowed", extra: "Allow: POST\r\n"))
            }
        } catch {
            // Client went away; nothing to do.
        }
    }

    private static func handlePost(_ body: Data, session: String?, connection: NWConnection, handler: @escaping Handler) async throws {
        let (method, expectsResponse) = peek(body)

        guard expectsResponse else {
            Task { _ = await handler(body, session) }
            try await connection.sendAll(plain(202, "Accepted"))
            return
        }

        guard method == "tools/call" else {
            let reply = await handler(body, session)
            try await connection.sendAll(json(reply.body ?? Data("{}".utf8), session: reply.newSessionID))
            return
        }

        try await connection.sendAll(Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n".utf8))

        let work = Task { await handler(body, session).body }
        // If the client disconnects (e.g. the user pressed Esc in Claude), stop waiting.
        let watcher = Task {
            _ = try? await connection.receiveChunk()
            work.cancel()
        }
        let pinger = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { break }
                try? await connection.sendAll(Data(": ping\n\n".utf8))
            }
        }
        let response = await work.value
        pinger.cancel()
        watcher.cancel()

        if let response, let text = String(data: response, encoding: .utf8) {
            try await connection.sendAll(Data("event: message\ndata: \(text)\n\n".utf8))
        }
    }

    private static func readRequest(_ connection: NWConnection) async throws -> Request? {
        var buffer = Data()
        let separator = Data("\r\n\r\n".utf8)
        var headerEnd: Data.Index?

        while headerEnd == nil {
            guard let chunk = try await connection.receiveChunk() else { return nil }
            buffer.append(chunk)
            headerEnd = buffer.range(of: separator)?.upperBound
            if buffer.count > 64 * 1024, headerEnd == nil { return nil }
        }
        guard let headerEnd, let head = String(data: buffer[..<headerEnd], encoding: .utf8) else { return nil }

        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard let method = requestLine.first else { return nil }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        let length = min(Int(headers["content-length"] ?? "") ?? 0, 16 * 1024 * 1024)
        var body = Data(buffer[headerEnd...])
        while body.count < length {
            guard let chunk = try await connection.receiveChunk() else { return nil }
            body.append(chunk)
        }
        return Request(method: String(method), headers: headers, body: body)
    }

    // MARK: - Helpers

    /// Returns the JSON-RPC method and whether the client expects a response (requests have an id).
    private static func peek(_ body: Data) -> (method: String?, expectsResponse: Bool) {
        guard let object = try? JSONSerialization.jsonObject(with: body) else { return (nil, true) }
        if let message = object as? [String: Any] {
            let method = message["method"] as? String
            return (method, method != nil && message["id"] != nil && !(message["id"] is NSNull))
        }
        if let batch = object as? [[String: Any]] {
            return (nil, batch.contains { $0["method"] != nil && $0["id"] != nil })
        }
        return (nil, true)
    }

    private static func isLocal(origin: String) -> Bool {
        guard let host = URLComponents(string: origin)?.host else { return false }
        return ClientConfig.isLoopback(host: host)
    }

    /// A Host header: a name or address, with an optional port.
    private static func isLocal(host: String) -> Bool {
        guard let name = URLComponents(string: "http://\(host)")?.host else { return false }
        return ClientConfig.isLoopback(host: name)
    }

    private static func plain(_ status: Int, _ reason: String, extra: String = "") -> Data {
        Data("HTTP/1.1 \(status) \(reason)\r\n\(extra)Content-Length: 0\r\nConnection: close\r\n\r\n".utf8)
    }

    private static func json(_ body: Data, session: String?) -> Data {
        let sessionHeader = session.map { "Mcp-Session-Id: \($0)\r\n" } ?? ""
        var data = Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\(sessionHeader)Content-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        data.append(body)
        return data
    }
}

private extension NWConnection {
    /// Next chunk of bytes, or nil at end of stream.
    func receiveChunk() async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    func sendAll(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }
}
