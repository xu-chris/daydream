import AppKit
import DaydreamCore
import SwiftUI

/// Connecting a coding assistant to Daydream with one click.
///
/// Every assistant keeps its list of MCP servers somewhere else and in its own shape, so each
/// gets its own way in. Where the format is well known, Daydream writes the entry itself —
/// after saying what it will change and asking, and keeping a copy of the file. Where an
/// assistant can only be set up in its own window, Daydream hands over what to paste.
@MainActor @Observable
final class ClientSetup {
    struct Client: Identifiable {
        enum Method {
            /// Claude Code's own `claude mcp add`.
            case claudeCLI
            /// An entry in a TOML file (Codex).
            case toml(path: String)
            /// An entry in a JSON file, in the client's own shape.
            case json(path: String, shape: ClientConfig.JSONShape)
            /// The client starts Daydream itself as a program (`Daydream mcp`), entered in a JSON file.
            case program(path: String)
            /// Set up inside the client: Daydream copies what to paste; `where` says where.
            case paste(shape: ClientConfig.JSONShape?, where: String)
        }

        let id: String
        let name: String
        let icon: Icon
        let method: Method
        /// Any of these existing means the assistant is on this Mac (paths under the home
        /// folder start with "~/"; others are absolute).
        let traces: [String]
    }

    enum Status: Equatable {
        /// `outdated`: connected once, under an address that no longer lets it in.
        case notInstalled, ready, outdated, connected
    }

    static let clients: [Client] = [
        Client(id: "claude-desktop", name: "Claude", icon: .logo(.logoClaude),
               method: .program(path: "~/Library/Application Support/Claude/claude_desktop_config.json"),
               traces: ["~/Library/Application Support/Claude", "/Applications/Claude.app"]),
        Client(id: "claude-code", name: "Claude Code", icon: .logo(.logoClaudeCode), method: .claudeCLI, traces: []),
        Client(id: "codex", name: "Codex", icon: .logo(.logoCodex),
               method: .toml(path: "~/.codex/config.toml"), traces: ["~/.codex"]),
        Client(id: "cursor", name: "Cursor", icon: .logo(.logoCursor),
               method: .json(path: "~/.cursor/mcp.json", shape: .init()), traces: ["~/.cursor", "/Applications/Cursor.app"]),
        Client(id: "vscode", name: "VS Code", icon: .logo(.logoVscode),
               method: .json(path: "~/Library/Application Support/Code/User/mcp.json", shape: .init(key: "servers", type: "http")),
               traces: ["~/Library/Application Support/Code/User", "/Applications/Visual Studio Code.app"]),
        Client(id: "windsurf", name: "Windsurf", icon: .logo(.logoWindsurf),
               method: .json(path: "~/.codeium/windsurf/mcp_config.json", shape: .init(urlField: "serverUrl")),
               traces: ["~/.codeium/windsurf", "/Applications/Windsurf.app"]),
        Client(id: "gemini", name: "Gemini CLI", icon: .logo(.logoGeminiCli),
               method: .json(path: "~/.gemini/settings.json", shape: .init(urlField: "httpUrl")), traces: ["~/.gemini"]),

        // Set up in the assistant's own window: Daydream supplies what to paste.
        Client(id: "cline", name: "Cline", icon: .logo(.logoCline),
               method: .paste(shape: .init(type: "streamableHttp"), where: "Cline → MCP Servers → Configure"), traces: ["~/.cline"]),
        Client(id: "zed", name: "Zed", icon: .logo(.logoZed),
               method: .paste(shape: .init(key: "context_servers"), where: "Zed → settings.json"), traces: ["~/.config/zed", "/Applications/Zed.app"]),
        Client(id: "lmstudio", name: "LM Studio", icon: .logo(.logoLmstudio),
               method: .paste(shape: .init(), where: "Program → Install → Edit mcp.json"), traces: ["~/.lmstudio", "/Applications/LM Studio.app"]),
        Client(id: "jetbrains", name: "JetBrains AI Assistant", icon: .logo(.logoJetbrains),
               method: .paste(shape: .init(), where: "Settings → Tools → AI Assistant → MCP"), traces: ["~/Library/Application Support/JetBrains"]),
        Client(id: "kiro", name: "Kiro", icon: .logo(.logoKiro),
               method: .paste(shape: .init(), where: "the MCP panel"), traces: ["~/.kiro", "/Applications/Kiro.app"]),
        Client(id: "copilot", name: "GitHub Copilot CLI", icon: .logo(.logoCopilot),
               method: .paste(shape: .init(type: "http"), where: "~/.copilot/mcp-config.json"), traces: ["~/.copilot"]),
        Client(id: "warp", name: "Warp", icon: .logo(.logoWarp),
               method: .paste(shape: .init(), where: "Settings → AI → MCP Servers"), traces: ["~/.warp", "/Applications/Warp.app"]),
        Client(id: "cherry", name: "Cherry Studio", icon: .logo(.logoCherry),
               method: .paste(shape: .init(type: "streamableHttp"), where: "Settings → MCP Servers → Import from JSON"), traces: ["/Applications/Cherry Studio.app"]),
        Client(id: "goose", name: "Goose", icon: .logo(.logoGoose),
               method: .paste(shape: nil, where: "Extensions → Add custom extension → Streamable HTTP"), traces: ["~/.config/goose", "/Applications/Goose.app"]),
        Client(id: "opencode", name: "OpenCode", icon: .logo(.logoOpencode),
               method: .paste(shape: nil, where: "opencode mcp add → Remote"), traces: ["~/.config/opencode"]),
        Client(id: "raycast", name: "Raycast", icon: .logo(.logoRaycast),
               method: .paste(shape: nil, where: "Install Server → HTTP"), traces: ["/Applications/Raycast.app"]),
        Client(id: "msty", name: "Msty Studio", icon: .symbol("m.circle"),
               method: .paste(shape: nil, where: "Settings → Toolbox → Add Tool"), traces: ["/Applications/Msty Studio.app", "/Applications/Msty.app"]),
        Client(id: "chatwise", name: "ChatWise", icon: .symbol("ellipsis.bubble"),
               method: .paste(shape: nil, where: "Settings → MCP Servers"), traces: ["/Applications/ChatWise.app"]),
        Client(id: "boltai", name: "BoltAI", icon: .symbol("bolt.fill"),
               method: .paste(shape: nil, where: "Settings → Plugins → MCP"), traces: ["~/.boltai", "/Applications/BoltAI.app"]),
        Client(id: "anythingllm", name: "AnythingLLM", icon: .logo(.logoAnythingllm),
               method: .paste(shape: .init(type: "streamable"), where: "Agent Skills → MCP Servers"), traces: ["/Applications/AnythingLLM.app"]),

    ]

    private(set) var status: [String: Status] = [:]
    /// What went wrong the last time a connection was attempted, per client.
    private(set) var problem: [String: String] = [:]
    /// The client that was connected or copied for most recently, for a word of what to do next.
    private(set) var lastActedOn: String?

    let url: String

    init(url: String) {
        self.url = url
        refresh()
    }

    /// Whether any assistant has been connected to Daydream at all.
    var anyConnected: Bool { status.values.contains(.connected) }

    /// Assistants on this Mac that Daydream can connect by itself and hasn't yet: what to offer
    /// someone who tries to call before connecting anything.
    var toConnect: [Client] {
        Self.clients.filter { client in
            guard status[client.id] == .ready || status[client.id] == .outdated else { return false }
            switch client.method {
            case .claudeCLI, .toml, .json, .program: return true
            case .paste: return false
            }
        }
    }

    /// Assistants found on this Mac, connected ones first; then the rest.
    var installed: [Client] { Self.clients.filter { status[$0.id] != .notInstalled } }
    var notInstalled: [Client] { Self.clients.filter { status[$0.id] == .notInstalled } }

    func refresh() {
        for client in Self.clients { status[client.id] = currentStatus(of: client) }
    }

    /// What an assistant runs to reach Daydream: this app's own program, with `mcp`.
    private static var program: String { Bundle.main.executablePath ?? "" }

    private static func expand(_ path: String) -> URL {
        path.hasPrefix("~/")
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(String(path.dropFirst(2)))
            : URL(fileURLWithPath: path)
    }

    private func currentStatus(of client: Client) -> Status {
        let isHere = client.traces.contains { FileManager.default.fileExists(atPath: Self.expand($0).path) }
        switch client.method {
        case .claudeCLI:
            guard ClaudeCLI.find() != nil else { return .notInstalled }
            let config = try? Data(contentsOf: Self.expand("~/.claude.json"))
            return standing(of: config.flatMap { ClientConfig.jsonServerURL($0) })
        case .toml(let path):
            guard isHere else { return .notInstalled }
            let text = (try? String(contentsOf: Self.expand(path), encoding: .utf8)) ?? ""
            return standing(of: ClientConfig.codexServerURL(text), present: ClientConfig.codexHasServer(text))
        case .json(let path, let shape):
            guard isHere else { return .notInstalled }
            let config = try? Data(contentsOf: Self.expand(path))
            return standing(of: config.flatMap { ClientConfig.jsonServerURL($0, shape: shape) })
        case .program(let path):
            guard isHere else { return .notInstalled }
            let config = try? Data(contentsOf: Self.expand(path))
            let entered = config.flatMap { ClientConfig.jsonProgram($0) }
            return entered?.command == Self.program && entered?.arguments == [StdioBridge.argument] ? .connected : .ready
        case .paste:
            return isHere ? .ready : .notInstalled
        }
    }

    /// Connected means holding today's address, secret included; an entry with another address
    /// was connected once and is now refused by the server.
    private func standing(of entered: String?, present: Bool = false) -> Status {
        guard let entered else { return present ? .outdated : .ready }
        return entered == url ? .connected : .outdated
    }

    /// The button's action: connect (after asking), or copy what to paste.
    func act(on client: Client) async {
        problem[client.id] = nil
        switch client.method {
        case .paste(let shape, _):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(shape.map { ClientConfig.snippet(url: url, shape: $0) } ?? url, forType: .string)
            lastActedOn = client.id
            return
        case .claudeCLI, .toml, .json, .program:
            break
        }

        let alert = NSAlert()
        alert.icon = AppIcon.image
        alert.messageText = String(localized: "Connect \(client.name) to Daydream?")
        // What Daydream will write is shown as it is; only the words around it are translated.
        switch client.method {
        case .claudeCLI:
            alert.informativeText = String(localized: "Daydream will run Claude Code's own command to add itself as a connection for all your projects:")
                + "\n\nclaude mcp add --transport http --scope user daydream \(url)"
        case .program(let path):
            alert.informativeText = Self.explaining(
                String(localized: "Daydream will add itself to \(path), so that \(client.name) can start it. Your other entries are kept, and a copy of the file as it was before Daydream changed it is kept next to it. \(client.name) picks it up the next time it is opened."),
                entry: "\"daydream\": { \"command\": \"\(Self.program)\", \"args\": [\"\(StdioBridge.argument)\"] }")
        case .toml(let path):
            alert.informativeText = Self.explaining(Self.addingEntry(to: path), entry: "[mcp_servers.daydream]\nurl = \"\(url)\"")
        case .json(let path, let shape):
            alert.informativeText = Self.explaining(Self.addingEntry(to: path), entry: ClientConfig.snippet(url: url, shape: shape))
        default:
            break
        }
        alert.addButton(withTitle: String(localized: "Connect"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            switch client.method {
            case .claudeCLI:
                // An entry under an old address has to go first: Claude Code won't replace one.
                _ = try? await runClaudeCLI(["mcp", "remove", ClientConfig.serverName, "--scope", "user"])
                try await runClaudeCLI(["mcp", "add", "--transport", "http", "--scope", "user", ClientConfig.serverName, url])
            case .toml(let path):
                let file = Self.expand(path)
                // Only a file that isn't there means "start a new one". One that can't be read
                // must never be taken for empty: writing would replace everything in it.
                let existing = FileManager.default.fileExists(atPath: file.path) ? try String(contentsOf: file, encoding: .utf8) : ""
                if let updated = ClientConfig.codex(adding: url, to: existing) {
                    try replace(file, with: Data(updated.utf8))
                }
            case .program(let path):
                let file = Self.expand(path)
                let updated: Data?
                do {
                    updated = try ClientConfig.json(settingCommand: Self.program, arguments: [StdioBridge.argument], in: try? Data(contentsOf: file))
                } catch {
                    throw Failure(errorDescription: String(localized: "\(path) has a form Daydream won't rewrite, so it was left as it is."))
                }
                if let updated { try replace(file, with: updated) }
            case .json(let path, let shape):
                let file = Self.expand(path)
                let updated: Data?
                do {
                    updated = try ClientConfig.json(adding: url, to: try? Data(contentsOf: file), shape: shape)
                } catch {
                    // Typically a file with comments, which plain JSON tools can't rewrite safely.
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ClientConfig.snippet(url: url, shape: shape), forType: .string)
                    throw Failure(errorDescription: String(localized: "\(path) has comments or a form Daydream won't rewrite, so it was left as it is. The entry is on the clipboard for you to paste in."))
                }
                if let updated {
                    try replace(file, with: updated)
                }
            default:
                break
            }
            lastActedOn = client.id
        } catch {
            problem[client.id] = error.localizedDescription
        }
        refresh()
    }

    // MARK: Helpers

    private struct Failure: LocalizedError {
        var errorDescription: String?
    }

    private static func addingEntry(to path: String) -> String {
        String(localized: "Daydream will add an entry named “daydream” to \(path). Your other entries are kept, and a copy of the file as it was before Daydream changed it is kept next to it.")
    }

    /// What the confirmation says: the change in words, then the entry exactly as it will be written.
    private static func explaining(_ prose: String, entry: String) -> String {
        prose + "\n\n" + String(localized: "The entry:") + "\n" + entry
    }

    private func runClaudeCLI(_ arguments: [String]) async throws {
        guard let executable = ClaudeCLI.find() else { throw Failure(errorDescription: String(localized: "Claude Code wasn't found.")) }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        guard status != 0 else { return }
        let said = String(decoding: errors.fileHandleForReading.availableData.prefix(300), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // "Already exists" is success as far as the user is concerned.
        if said.localizedCaseInsensitiveContains("already") { return }
        throw Failure(errorDescription: said.isEmpty ? String(localized: "Claude Code reported an error (\(status)).") : said)
    }

    /// Writes an assistant's configuration file, keeping a copy of the old one. These files can
    /// hold tokens for other servers: the new file keeps the old one's permissions (a new one is
    /// private), and a file that is a link — as with managed dotfiles — stays a link.
    private func replace(_ file: URL, with data: Data) throws {
        let manager = FileManager.default
        let target = file.resolvingSymlinksInPath()
        let permissions = (try? manager.attributesOfItem(atPath: target.path))?[.posixPermissions] as? NSNumber
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try keepCopy(of: target)
        try data.write(to: target, options: .atomic)
        try manager.setAttributes([.posixPermissions: permissions ?? NSNumber(value: 0o600)], ofItemAtPath: target.path)
    }

    /// Before changing someone else's file: the way it was, next to it.
    private func keepCopy(of file: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let copy = file.appendingPathExtension("before-daydream")
        // The first copy is the file as it was before Daydream ever touched it; a later change
        // must not replace that with a file Daydream has already edited.
        guard !FileManager.default.fileExists(atPath: copy.path) else { return }
        try FileManager.default.copyItem(at: file, to: copy)
    }
}

/// The assistants on this Mac, each with its state and the button that connects it.
struct ClientSetupList: View {
    let setup: ClientSetup
    /// In the welcome guide there is only room for what is installed.
    var compact = false
    @State private var showsOthers = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let installed = compact ? Array(setup.installed.prefix(4)) : setup.installed
            ForEach(Array(installed.enumerated()), id: \.element.id) { index, client in
                if index > 0 { Divider().padding(.vertical, 8) }
                row(client)
            }
            if installed.isEmpty {
                Text("Daydream didn't find an assistant on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if compact, setup.installed.count > installed.count {
                Text("\(setup.installed.count - installed.count) more in Settings → Assistants.")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.top, 10)
            }
            if !compact, !setup.notInstalled.isEmpty {
                Divider().padding(.vertical, 8)
                DisclosureGroup(isExpanded: $showsOthers) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(setup.notInstalled.enumerated()), id: \.element.id) { index, client in
                            if index > 0 { Divider().padding(.vertical, 8) }
                            row(client)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text("\(setup.notInstalled.count) more assistants, not found on this Mac")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { setup.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in setup.refresh() }
    }

    private func row(_ client: ClientSetup.Client) -> some View {
        let status = setup.status[client.id] ?? .notInstalled
        return HStack(alignment: .center, spacing: 12) {
            IconImage(icon: client.icon, size: 14, weight: .medium)
                .foregroundStyle(.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(client.name).font(.body.weight(.medium))
                Text(detail(client, status))
                    .font(.callout)
                    .foregroundStyle(setup.problem[client.id] == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control(client, status)
        }
        .opacity(status == .notInstalled ? 0.7 : 1)
    }

    @ViewBuilder
    private func control(_ client: ClientSetup.Client, _ status: ClientSetup.Status) -> some View {
        switch client.method {
        case .paste(let shape, _):
            Button(setup.lastActedOn == client.id ? "Copied" : (shape == nil ? "Copy Address" : "Copy Entry")) {
                Task { await setup.act(on: client) }
            }
        case .claudeCLI, .toml, .json, .program:
            if status == .connected {
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 18))
                    .foregroundStyle(.green)
                    .accessibilityLabel("\(client.name) is connected")
            } else if status == .ready {
                Button("Connect…") { Task { await setup.act(on: client) } }
            } else if status == .outdated {
                Button("Reconnect…") { Task { await setup.act(on: client) } }
            }
        }
    }

    private func detail(_ client: ClientSetup.Client, _ status: ClientSetup.Status) -> String {
        if let problem = setup.problem[client.id] { return problem }
        if status == .outdated { return String(localized: "Connected under an old address that Daydream no longer answers. Reconnect to keep calling it.") }
        let justDone = setup.lastActedOn == client.id
        switch client.method {
        case .paste(_, let place):
            return justDone ? String(localized: "Copied. Paste it in \(place).") : String(localized: "Set up in \(place).")
        case .claudeCLI:
            if status == .connected { return justDone ? String(localized: "Connected. Start a new session to use it.") : String(localized: "Connected.") }
            return String(localized: "Adds Daydream with Claude Code's own command.")
        case .program:
            if status == .connected {
                return justDone
                    ? String(localized: "Connected. Quit and reopen \(client.name); Daydream then appears under Connectors.")
                    : String(localized: "Connected. Switch it on per chat under Connectors.")
            }
            return String(localized: "Adds Daydream to the \(client.name) app's connectors.")
        case .toml(let path), .json(let path, _):
            if status == .connected { return justDone ? String(localized: "Connected. Restart \(client.name) to use it.") : String(localized: "Connected through \(path).") }
            return String(localized: "Adds an entry to \(path).")
        }
    }
}
