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

    /// Whether the file already mentions Daydream as a server, in any of the ways TOML allows:
    /// its own table (`[mcp_servers.daydream]`, with quotes, spaces or a trailing comment) or a
    /// dotted key (`mcp_servers.daydream.url = …`). Missing one of these would mean appending a
    /// second table of the same name, which makes the whole file invalid.
    public static func codexHasServer(_ toml: String) -> Bool {
        toml.split(whereSeparator: \.isNewline).contains { line in
            let code = line.prefix { $0 != "#" }.filter { !$0.isWhitespace && $0 != "\"" && $0 != "'" }
            let key = "mcp_servers.\(serverName)"
            return code == "[\(key)]" || code.hasPrefix("[\(key).") || code.hasPrefix("\(key).") || code.hasPrefix("\(key)=")
        }
    }

    /// The address the file gives for Daydream, if it has one.
    public static func codexServerURL(_ toml: String) -> String? {
        codexAddressLine(in: toml)?.url
    }

    /// The file with Daydream's section appended — or, if Daydream is already in it under a
    /// different address, with that address brought up to date. Nil if nothing needs changing
    /// (or if Daydream is there in a form this code doesn't rewrite).
    public static func codex(adding url: String, to toml: String) -> String? {
        guard codexHasServer(toml) else {
            let section = "[mcp_servers.\(serverName)]\nurl = \"\(url)\"\n"
            if toml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return section }
            return toml + (toml.hasSuffix("\n") ? "\n" : "\n\n") + section
        }
        guard let line = codexAddressLine(in: toml), line.url != url else { return nil }
        var lines = toml.components(separatedBy: "\n")
        lines[line.index] = line.prefix + "\"\(url)\""
        return lines.joined(separator: "\n")
    }

    /// Where the file states Daydream's address: the line's number, everything up to the value,
    /// and the value. Either `url = "…"` inside Daydream's table, or the dotted form anywhere.
    private static func codexAddressLine(in toml: String) -> (index: Int, prefix: String, url: String)? {
        let table = "[mcp_servers.\(serverName)]"
        var inside = false
        for (index, line) in toml.components(separatedBy: "\n").enumerated() {
            let code = line.prefix { $0 != "#" }.filter { !$0.isWhitespace && $0 != "\"" && $0 != "'" }
            if code.hasPrefix("[") {
                inside = code == table
                continue
            }
            guard (inside && code.hasPrefix("url=")) || code.hasPrefix("mcp_servers.\(serverName).url=") else { continue }
            guard let equals = line.firstIndex(of: "="),
                  let open = line[equals...].firstIndex(where: { $0 == "\"" || $0 == "'" }),
                  let close = line[line.index(after: open)...].firstIndex(of: line[open]) else { return nil }
            return (index, String(line[...equals]) + " ", String(line[line.index(after: open)..<close]))
        }
        return nil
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

    /// The address the file gives for Daydream, if it has one.
    public static func jsonServerURL(_ data: Data, shape: JSONShape = JSONShape()) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root[shape.key] as? [String: Any],
              let entry = servers[serverName] as? [String: Any] else { return nil }
        return entry[shape.urlField] as? String
    }

    /// The file with Daydream added under the given address (everything else kept, including
    /// what an existing entry for Daydream holds besides its address), or nil if it already says
    /// exactly that. An empty or missing file becomes a new one. A file that isn't plain JSON —
    /// some clients allow comments — is reported as unreadable and must be left alone.
    public static func json(adding url: String, to data: Data?, shape: JSONShape = JSONShape()) throws(Problem) -> Data? {
        var root: [String: Any] = [:]
        if let data, !data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            guard let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw .unreadable }
            root = existing
        }
        // Something else under that name (a list, a string) isn't this code's to replace.
        if let other = root[shape.key], !(other is [String: Any]) { throw .unreadable }
        var servers = root[shape.key] as? [String: Any] ?? [:]
        var entry = servers[serverName] as? [String: Any] ?? [:]
        guard entry[shape.urlField] as? String != url else { return nil }
        entry[shape.urlField] = url
        if let type = shape.type { entry["type"] = type }
        servers[serverName] = entry
        root[shape.key] = servers
        guard let result = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            throw .unreadable
        }
        return result + Data("\n".utf8)
    }

    // MARK: Clients that start a program — Claude's desktop app

    /// The program the client would start for Daydream, and with what, if it has an entry.
    public static func jsonProgram(_ data: Data, key: String = "mcpServers") -> (command: String, arguments: [String])? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root[key] as? [String: Any],
              let entry = servers[serverName] as? [String: Any],
              let command = entry["command"] as? String else { return nil }
        return (command, entry["args"] as? [String] ?? [])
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
        // Something else under that name (a list, a string) isn't this code's to replace.
        if let other = root[key], !(other is [String: Any]) { throw .unreadable }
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
