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
        return cleaned.isEmpty ? "Assistant" : short(cleaned).capitalized
    }

    /// At most 18 characters, cut between words so that no word is left half there
    /// ("local agent mode desktop" → "local agent mode", not "local agent mode d").
    static func short(_ name: String) -> String {
        var kept = ""
        for word in name.split(separator: " ") {
            let longer = kept.isEmpty ? String(word) : kept + " " + word
            guard longer.count <= 18 else { break }
            kept = longer
        }
        // A single word longer than that is cut where it has to be.
        return kept.isEmpty ? String(name.prefix(18)) : kept
    }
}
