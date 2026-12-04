import DaydreamCore
import Foundation

/// Speaks JSON-RPC / MCP and maps tool calls onto the `CallManager`.
@MainActor
final class MCPRouter {
    private let call: CallManager

    /// Returns a picture of the island, if it is on screen.
    private let snapshot: @MainActor (_ window: String, _ open: Bool?, _ page: Int?) async -> Data?

    init(call: CallManager, snapshot: @escaping @MainActor (_ window: String, _ open: Bool?, _ page: Int?) async -> Data?) {
        self.call = call
        self.snapshot = snapshot
    }

    static let instructions = """
    Daydream puts you on a live voice and video call with the user: a working session between colleagues, where \
    they explain, sketch on paper in front of the camera and point at their screen, and you do the work while they talk. \
    The work can be anything: going through a sketch and giving honest, constructive criticism, turning a hand-drawn \
    diagram into a digital one, research, writing, planning, code. Many callers don't program at all; take your cue \
    from what they ask for, and don't assume a codebase.

    How a call works:
    • You are the one on the line. There is no other voice: what you send with `tell` is spoken to the user word \
    for word, and what they say reaches you through `listen`. While you work, Daydream's island shows that you \
    are on it, but only your `tell` says anything.
    • `call_user` rings them. Once they pick up, loop: `listen` → act on what they said and showed → `tell` them \
    what you did, found or need to know → `listen` again. Keep that loop going for as long as the call is open; \
    do not wait for the call to end before acting, and do not end your turn while it is open.
    • Answer at once: a call goes quiet while you think. Whenever they have said something, your very next \
    tool call is `tell` — before you read, search, test or build anything — even if all it says is that you \
    heard them and what you will do. When a call starts, greet them in a few words. Before \
    anything that takes longer than a few seconds, `tell` them in one short line what you are doing, and use \
    `show_activity` so the island shows it while you work. Be incremental: make the smallest useful change, show \
    it, `tell` in one sentence, listen again. When a requirement is \
    ambiguous, ask with `tell` instead of guessing. A drawing, diagram or file that makes the idea visible is \
    often better than more words.
    • `tell` text is spoken exactly as written: one or two plain spoken sentences in the user's language. No \
    markdown, lists, code, file paths or links; say what they mean instead.
    • The user can also start the call themselves, choosing in Daydream's menu which chat to call. `listen` \
    waits for that too, so an idle `listen` is how you stay reachable — and `chat_name` is how they recognise \
    you among several chats. A call belongs to one chat; the others hear nothing of it.
    • Transcripts are on-device speech recognition (German or English): expect mis-heard words and read for \
    meaning. `[☞n]` marks a moment the user said "here"/"there"; the attached images show what they pointed at \
    (camera frame, or screenshot with the cursor circled), followed by the current camera view when it is on.
    • If you rebuild and restart Daydream itself during a call, the call reconnects by itself within a few seconds.
    """

    // MARK: - JSON-RPC

    /// What the client of each MCP session calls itself, as it sent it; the short name the
    /// island shows ("Claude", "Codex", …) is made from it when needed, so a better way of
    /// shortening applies to sessions already open.
    /// Kept across launches: a chat keeps its session id when Daydream restarts, and should keep its name.
    private var clients: [String: String] = UserDefaults.standard.dictionary(forKey: "mcpClientNames") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(clients, forKey: "mcpClientNames") }
    }
    /// What one HTTP request gives rise to besides its answer. Kept per request: two requests
    /// can be under way at once, and one must not report the session the other opened.
    private final class Exchange {
        var newSession: String?
    }

    func handle(_ body: Data, session: String?) async -> MCPServer.Reply {
        let exchange = Exchange()
        let peer = session.flatMap { clients[$0] }.map { PeerName.displayName(title: nil, name: $0) }
        let response = await handle(body, peer: peer, session: session, exchange: exchange)
        return MCPServer.Reply(body: response, newSessionID: exchange.newSession)
    }

    private func handle(_ body: Data, peer: String?, session: String?, exchange: Exchange) async -> Data? {
        guard let json = try? JSONSerialization.jsonObject(with: body) else {
            return encode(failure(id: NSNull(), code: -32700, message: "Parse error"))
        }
        if let batch = json as? [[String: Any]] {
            var responses: [[String: Any]] = []
            for message in batch {
                if let response = await handle(message: message, peer: peer, session: session, exchange: exchange) { responses.append(response) }
            }
            return responses.isEmpty ? nil : encode(responses)
        }
        guard let message = json as? [String: Any] else {
            return encode(failure(id: NSNull(), code: -32600, message: "Invalid request"))
        }
        return await handle(message: message, peer: peer, session: session, exchange: exchange).map(encode)
    }

    private func handle(message: [String: Any], peer: String?, session: String?, exchange: Exchange) async -> [String: Any]? {
        guard let method = message["method"] as? String else { return nil }
        guard let id = message["id"], !(id is NSNull) else { return nil }  // notification
        let params = message["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            let info = params["clientInfo"] as? [String: Any]
            let sessionID = UUID().uuidString
            if clients.count > 200 { clients.removeAll() }
            let title = info?["title"] as? String, name = info?["name"] as? String
            // The title is the client's human name; without one, its id has to do.
            clients[sessionID] = title?.isEmpty == false ? title : name
            // As sent, for when the short name made from it looks wrong.
            Diagnostics.note("session opened by \(name ?? "-") (title \(title ?? "-")), shown as \(PeerName.displayName(title: title, name: name))")
            exchange.newSession = sessionID
            let supported = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
            return success(id: id, result: [
                "protocolVersion": supported.contains(requested) ? requested : "2025-06-18",
                "capabilities": ["tools": [String: Any](), "prompts": [String: Any]()],
                "serverInfo": ["name": "daydream", "title": "Daydream", "version": "0.1.0"],
                "instructions": Self.instructions,
            ])
        case "ping":
            return success(id: id, result: [String: Any]())
        case "tools/list":
            return success(id: id, result: ["tools": Self.tools])
        case "prompts/list":
            return success(id: id, result: ["prompts": [Self.waitPrompt]])
        case "prompts/get":
            guard params["name"] as? String == Self.waitPromptName else {
                return failure(id: id, code: -32602, message: "Unknown prompt")
            }
            let about = ((params["arguments"] as? [String: Any])?["about"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return success(id: id, result: [
                "description": "Wait for my call on Daydream",
                "messages": [["role": "user", "content": ["type": "text", "text": Self.waitPromptText(about: about)]]],
            ])
        case "tools/call":
            guard let name = params["name"] as? String else {
                return failure(id: id, code: -32602, message: "Missing tool name")
            }
            // Who asked for what, without what was said: the trail to look at when something odd happened.
            Diagnostics.note("tool \(name) by \(peer ?? "Assistant")")
            let output = await run(tool: name, arguments: params["arguments"] as? [String: Any] ?? [:], peer: peer ?? "Assistant", session: session)
            var content: [[String: Any]] = [["type": "text", "text": output.text]]
            for image in output.images {
                content.append(["type": "image", "data": image.base64EncodedString(), "mimeType": "image/jpeg"])
            }
            return success(id: id, result: ["content": content, "isError": output.isError])
        default:
            return failure(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func success(id: Any, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private func failure(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private func encode(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
    }

    // MARK: - Prompts

    /// The one thing a user has to do in a chat before they can call it: have it wait. Offered as
    /// an MCP prompt so assistants that show prompts as commands make it a single command.
    static let waitPromptName = "wait_for_call"

    private static var waitPrompt: [String: Any] {
        [
            "name": waitPromptName,
            "title": "Wait for my call",
            "description": "Have this chat wait for a call from Daydream, so you can pick it there and talk to it.",
            "arguments": [["name": "about", "description": "A few words naming what this chat is working on (shown when choosing whom to call).", "required": false]],
        ]
    }

    private static func waitPromptText(about: String) -> String {
        let name = about.isEmpty
            ? "two or three words naming what this chat is working on"
            : "\"\(about)\""
        return """
        Wait for my call on Daydream. Call the `listen` tool of the daydream server now, with `chat_name` set to \(name), \
        and keep calling it again whenever it returns without a call, until I call or tell you to stop. \
        When I call, stay on the call as Daydream's instructions describe: listen, act, tell, listen again.
        """
    }

    // MARK: - Tools

    private func run(tool: String, arguments: [String: Any], peer: String, session: String?) async -> ToolOutput {
        func seconds(_ key: String, default value: Double, max: Double) -> Double {
            let raw = (arguments[key] as? NSNumber)?.doubleValue ?? value
            return Swift.min(Swift.max(raw, 1), max)
        }

        switch tool {
        case "call_user":
            return await call.ring(
                reason: arguments["reason"] as? String ?? "",
                from: peer,
                session: session
            )
        case "listen":
            return await call.listen(timeout: seconds("timeout_seconds", default: 240, max: 3600),
                                     session: session, name: arguments["chat_name"] as? String, client: peer)
        case "tell":
            return call.tell(arguments["message"] as? String ?? "", session: session, client: peer)
        case "last_call":
            return call.lastCallOutput()
        case "show_activity":
            return call.showActivity(named: arguments["activity"] as? String ?? "", label: arguments["label"] as? String ?? "", session: session, client: peer)
        case "call_status":
            return call.status()
        case "look_closely":
            var region: CGRect?
            if let part = arguments["region"] as? [String: Any],
               let x = (part["x"] as? NSNumber)?.doubleValue, let y = (part["y"] as? NSNumber)?.doubleValue,
               let width = (part["width"] as? NSNumber)?.doubleValue, let height = (part["height"] as? NSNumber)?.doubleValue {
                region = CGRect(x: x, y: y, width: width, height: height)
            }
            return await call.lookClosely(region: region, enhance: arguments["enhance"] as? Bool ?? true)
        case "look_at_island":
            let window = arguments["window"] as? String ?? "island"
            guard let image = await snapshot(window, arguments["open"] as? Bool, (arguments["page"] as? NSNumber)?.intValue) else {
                return ToolOutput(text: window == "island" ? "The island is not on screen right now (no call, no notice)." : "That window could not be shown. Windows: \(WindowSnapshot.inventory)")
            }
            return ToolOutput(text: "Daydream's \(window) as it is drawn right now.", images: [image])
        default:
            return ToolOutput(text: "Unknown tool: \(tool)", isError: true)
        }
    }

    /// - Parameter readOnly: the tool only reports; it changes nothing and reaches nobody. A hint
    ///   for the assistant's own permission prompts, not something this server relies on.
    private static func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:],
                             required: [String] = [], readOnly: Bool = false) -> [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": ["type": "object", "properties": properties, "required": required] as [String: Any],
            "annotations": ["readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false] as [String: Any],
        ]
    }

    private static var tools: [[String: Any]] {
        [
            tool("call_user",
                 "Ring the user on their Mac to start a live working call. Returns as soon as they pick up (or decline, or don't answer within ~40 s) — the call then stays open. Greet them and say why you called with `tell`, then follow the call with `listen`.",
                 [
                    "reason": ["type": "string", "description": "One short line shown while ringing, e.g. \"Quick question about the login flow\"."],
                 ],
                 required: ["reason"]),
            tool("listen",
                 "Call this when the user says \"wait for my call\" (\"warte auf meinen Anruf\") or asks you to be reachable on Daydream: it is the only way this chat can be called, so answering in words alone leaves them unable to reach you. Your ear on the call. Blocks until the user has said or shown something new (or a call has started or ended), then returns it with images of what they pointed at and the current camera view. Call it in a loop for as long as the call is open, acting between calls. Also waits for the user to start a call when none is running.",
                 [
                    "timeout_seconds": ["type": "number", "description": "How long to wait for something new (default 240)."],
                    "chat_name": ["type": "string", "description": "Two or three words naming what this chat is working on, e.g. the project (\"Daydream\"). The user sees it in Daydream's Call menu and picks the chat they want to talk to. Always pass it."],
                 ]),
            tool("tell",
                 "Speak to the user on the open call: what you just did, what you found, or a question. Your words are spoken exactly as written, at the next pause, so write one or two plain spoken sentences in their language: no markdown, lists, code, paths or links. Returns immediately; use `listen` for their reaction.",
                 ["message": ["type": "string", "description": "What the user should hear, word for word."]],
                 required: ["message"]),
            tool("last_call", "The full transcript of the most recent finished Daydream call, with images of what the user pointed at.", readOnly: true),
            tool("show_activity",
                 "Show the user what you are doing right now while they wait on the call: the island animates accordingly and shows your label. Call it when you start something that takes more than a few seconds, and again when the kind of work changes. It clears by itself when you call `listen`.",
                 [
                    "activity": ["type": "string", "enum": ["working", "thinking", "searching", "reading", "building"],
                                 "description": "thinking: weighing options or designing. searching: looking through code or the web. reading: studying a file, document or image. building: compiling, running tests, restarting. working: anything else."],
                    "label": ["type": "string", "description": "A few words in the user's language saying what exactly, e.g. \"Baue die App neu\". Optional."],
                 ],
                 required: ["activity"]),
            tool("look_at_island", "A picture of Daydream's own island (the call interface around the notch) as it is drawn right now. For checking interface changes while building Daydream itself; it shows nothing of the user's screen.",
                 [
                    "window": ["type": "string", "enum": ["island", "welcome", "settings", "chooser", "ready", "update"], "description": "Which of Daydream's own windows to look at (default: the island). \"welcome\" and \"settings\" open that window first; \"chooser\" shows the island asking whom to call."],
                    "open": ["type": "boolean", "description": "Island, during a call: open (true) or close (false) it for the picture. Omit to leave it as it is."],
                    "page": ["type": "number", "description": "Welcome: which step to show, 0–4. Settings: which section, 0–3; 4 opens About."],
                 ]),
            tool("look_closely",
                 "Look carefully at what the user's camera shows right now: for reading handwriting, small print or fine detail in a sketch. The pictures that arrive with `listen` are small; this one comes at the camera's full size, cleaned up so that pale pencil reads as dark strokes, as an overview plus four enlarged quarters, together with what the Mac's own text recognition makes of it. Use it whenever the user refers to something written or drawn that you can't make out — don't guess at writing you can't read.",
                 [
                    "region": ["type": "object",
                               "description": "Only this part of the view, enlarged: fractions of the picture from its top-left corner, e.g. {\"x\":0.5,\"y\":0,\"width\":0.5,\"height\":0.4} for the top of the right half. Omit for everything.",
                               "properties": ["x": ["type": "number"], "y": ["type": "number"], "width": ["type": "number"], "height": ["type": "number"]] as [String: Any]] as [String: Any],
                    "enhance": ["type": "boolean", "description": "Clean the picture up for reading (default true). Pass false to see true colours."],
                 ]),
            tool("call_status", "Whether a call is in progress, ringing or idle, and which of camera / screen sharing are on.", readOnly: true),
        ]
    }
}
