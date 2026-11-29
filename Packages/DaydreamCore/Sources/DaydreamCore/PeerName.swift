import Foundation

public nonisolated enum PeerName {
    /// A short, human name for whoever is on the other end, from the MCP client's self-description.
    public static func displayName(title: String?, name: String?) -> String {
        let raw = (title?.isEmpty == false ? title : name) ?? ""
        let lowered = raw.lowercased()
        for (needle, label) in [("claude", "Claude"), ("codex", "Codex"), ("gemini", "Gemini"), ("cursor", "Cursor"),
                                ("copilot", "Copilot"), ("chatgpt", "ChatGPT"), ("openai", "ChatGPT")] where lowered.contains(needle) {
            return label
        }
        let cleaned = raw.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "mcp", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "client", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Assistant" : String(cleaned.prefix(18)).capitalized
    }
}
