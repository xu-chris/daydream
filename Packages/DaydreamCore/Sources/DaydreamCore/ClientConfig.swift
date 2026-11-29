import Foundation

/// How Daydream writes itself into the configuration files of coding assistants, so that
/// connecting one is a click instead of a terminal command. Pure text and JSON handling: what
/// a file would become, never the writing itself.
public nonisolated enum ClientConfig {
    public static let serverName = "daydream"

    public enum Problem: Error, Equatable, Sendable {
        /// The existing file isn't what this code knows how to extend; it is left alone.
        case unreadable
    }

    /// Whether a host name from an Origin or Host header means this Mac itself. Anything else is
    /// a web page (or a rebound DNS name) trying to reach the local server.
    public static func isLoopback(host: String) -> Bool {
        ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
    }

    // MARK: Codex — ~/.codex/config.toml

    public static func codexHasServer(_ toml: String) -> Bool {
        toml.split(whereSeparator: \.isNewline).contains {
            $0.trimmingCharacters(in: .whitespaces) == "[mcp_servers.\(serverName)]"
        }
    }

    /// The file with Daydream's section appended, or nil if it is already there.
    public static func codex(adding url: String, to toml: String) -> String? {
        guard !codexHasServer(toml) else { return nil }
        let section = "[mcp_servers.\(serverName)]\nurl = \"\(url)\"\n"
        if toml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return section }
        return toml + (toml.hasSuffix("\n") ? "\n" : "\n\n") + section
    }

    // MARK: JSON files — Cursor, VS Code, Windsurf, Gemini CLI, Claude Code …

    /// Where a client keeps its servers inside its JSON file, and what an entry for a server
    /// reached over HTTP looks like there. The clients agree on neither.
    public struct JSONShape: Sendable, Equatable {
        /// The top-level object holding the servers: "mcpServers" for most, "servers" for VS Code.
        public var key: String
        /// The field that takes the address: "url", "serverUrl" (Windsurf), "httpUrl" (Gemini CLI).
        public var urlField: String
        /// A "type" some clients require, e.g. "http".
        public var type: String?

        public init(key: String = "mcpServers", urlField: String = "url", type: String? = nil) {
            self.key = key
            self.urlField = urlField
            self.type = type
        }
    }

    public static func jsonHasServer(_ data: Data, shape: JSONShape = JSONShape()) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root[shape.key] as? [String: Any] else { return false }
        return servers[serverName] != nil
    }

    /// The file with Daydream added (everything else kept), or nil if it is already there. An
    /// empty or missing file becomes a new one. A file that isn't plain JSON — some clients
    /// allow comments — is reported as unreadable and must be left alone.
    public static func json(adding url: String, to data: Data?, shape: JSONShape = JSONShape()) throws(Problem) -> Data? {
        var root: [String: Any] = [:]
        if let data, !data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            guard let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw .unreadable }
            root = existing
        }
        var servers = root[shape.key] as? [String: Any] ?? [:]
        guard servers[serverName] == nil else { return nil }
        var entry: [String: Any] = [shape.urlField: url]
        if let type = shape.type { entry["type"] = type }
        servers[serverName] = entry
        root[shape.key] = servers
        guard let result = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            throw .unreadable
        }
        return result + Data("\n".utf8)
    }

    // MARK: Clients that start a program — Claude's desktop app

    /// The program the client would start for Daydream, if it has an entry.
    public static func jsonCommand(_ data: Data, key: String = "mcpServers") -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root[key] as? [String: Any],
              let entry = servers[serverName] as? [String: Any] else { return nil }
        return entry["command"] as? String
    }

    /// The file with Daydream entered as a program to start (everything else kept), or nil if
    /// it already says exactly that. Unlike an address, the path changes when the app is moved,
    /// so an existing entry is brought up to date rather than left alone.
    public static func json(settingCommand command: String, arguments: [String], in data: Data?, key: String = "mcpServers") throws(Problem) -> Data? {
        var root: [String: Any] = [:]
        if let data, !data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            guard let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw .unreadable }
            root = existing
        }
        var servers = root[key] as? [String: Any] ?? [:]
        if let entry = servers[serverName] as? [String: Any],
           entry["command"] as? String == command, entry["args"] as? [String] == arguments { return nil }
        servers[serverName] = ["command": command, "args": arguments] as [String: Any]
        root[key] = servers
        guard let result = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            throw .unreadable
        }
        return result + Data("\n".utf8)
    }

    /// What to paste into a client that has to be set up by hand.
    public static func snippet(url: String, shape: JSONShape = JSONShape()) -> String {
        let type = shape.type.map { "\n      \"type\": \"\($0)\"," } ?? ""
        return """
        {
          "\(shape.key)": {
            "\(serverName)": {\(type)
              "\(shape.urlField)": "\(url)"
            }
          }
        }
        """
    }
}
