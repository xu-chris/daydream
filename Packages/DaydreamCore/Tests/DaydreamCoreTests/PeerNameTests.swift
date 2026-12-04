import Testing
@testable import DaydreamCore

@Suite("PeerName")
struct PeerNameTests {
    @Test(arguments: [
        ("claude-code", "Claude"),
        ("Claude Desktop", "Claude"),
        ("codex-mcp-client", "Codex"),
        ("gemini-cli", "Gemini"),
        ("Cursor", "Cursor"),
        ("github-copilot", "Copilot"),
        ("ChatGPT", "ChatGPT"),
        ("openai-mcp", "ChatGPT"),
    ])
    func `known assistants map to a label by name`(name: String, expected: String) {
        #expect(PeerName.displayName(title: nil, name: name) == expected)
    }

    @Test func `title wins over name`() {
        #expect(PeerName.displayName(title: "Codex", name: "claude-code") == "Codex")
    }

    @Test func `empty title falls back to name`() {
        #expect(PeerName.displayName(title: "", name: "claude-code") == "Claude")
    }

    @Test(arguments: [
        (String?.none, String?.none),
        ("", ""),
        (nil, ""),
        ("", nil),
        (nil, "mcp-client"),
        (nil, "MCP"),
        (nil, "  "),
    ])
    func `nothing usable yields Assistant`(title: String?, name: String?) {
        #expect(PeerName.displayName(title: title, name: name) == "Assistant")
    }

    @Test func `unknown names are cleaned and capitalized`() {
        #expect(PeerName.displayName(title: nil, name: "my_cool-tool") == "My Cool Tool")
        #expect(PeerName.displayName(title: nil, name: "zed-mcp-client") == "Zed")
    }

    @Test func `long unknown names are truncated to 18 characters`() {
        let result = PeerName.displayName(title: nil, name: "abcdefghijklmnopqrstuvwxyz")
        #expect(result == "Abcdefghijklmnopqr")
        #expect(result.count == 18)
    }

    @Test func `long names of several words lose whole words, never half of one`() {
        #expect(PeerName.displayName(title: nil, name: "local-agent-mode-desktop") == "Local Agent Mode")
        #expect(PeerName.displayName(title: nil, name: "very long assistant name") == "Very Long")
    }
}
