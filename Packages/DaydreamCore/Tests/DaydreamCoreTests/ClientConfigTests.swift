import Foundation
import Testing
@testable import DaydreamCore

@Suite struct ClientConfigTests {
    let url = "http://127.0.0.1:4747/mcp"

    @Test func `codex section is appended to an existing file and kept apart from it`() throws {
        let existing = "model = \"gpt\"\n\n[mcp_servers.other]\ncommand = \"x\"\n"
        let result = try #require(ClientConfig.codex(adding: url, to: existing))
        #expect(result.hasPrefix(existing))
        #expect(result.hasSuffix("[mcp_servers.daydream]\nurl = \"http://127.0.0.1:4747/mcp\"\n"))
        #expect(ClientConfig.codexHasServer(result))
    }

    @Test func `codex: an empty file becomes just the section`() {
        #expect(ClientConfig.codex(adding: url, to: "  \n") == "[mcp_servers.daydream]\nurl = \"http://127.0.0.1:4747/mcp\"\n")
    }

    @Test func `codex: nothing is added twice`() {
        let once = ClientConfig.codex(adding: url, to: "")!
        #expect(ClientConfig.codex(adding: url, to: once) == nil)
        #expect(ClientConfig.codex(adding: url, to: "  [mcp_servers.daydream]  \nurl = \"x\"\n") == nil)
    }

    @Test func `codex: a similarly named server does not count`() {
        #expect(!ClientConfig.codexHasServer("[mcp_servers.daydream2]\n"))
        #expect(!ClientConfig.codexHasServer("# [mcp_servers.daydream]\n"))
    }

    @Test func `json: other servers and other keys are kept`() throws {
        let existing = Data(#"{"theme":"dark","mcpServers":{"other":{"command":"x"}}}"#.utf8)
        let result = try #require(try ClientConfig.json(adding: url, to: existing))
        let root = try #require(try JSONSerialization.jsonObject(with: result) as? [String: Any])
        let servers = try #require(root["mcpServers"] as? [String: Any])
        #expect(root["theme"] as? String == "dark")
        #expect(servers["other"] != nil)
        #expect((servers["daydream"] as? [String: Any])?["url"] as? String == url)
        #expect(ClientConfig.jsonHasServer(result))
    }

    @Test func `json: a missing or empty file becomes a new one`() throws {
        for input in [nil, Data(), Data("\n  ".utf8)] as [Data?] {
            let result = try #require(try ClientConfig.json(adding: url, to: input))
            #expect(ClientConfig.jsonHasServer(result))
        }
    }

    @Test func `json: nothing is added twice`() throws {
        let once = try #require(try ClientConfig.json(adding: url, to: nil))
        #expect(try ClientConfig.json(adding: url, to: once) == nil)
    }

    @Test func `json: a file that is not a JSON object is left alone`() {
        #expect(throws: ClientConfig.Problem.unreadable) { try ClientConfig.json(adding: url, to: Data("[1,2]".utf8)) }
        #expect(throws: ClientConfig.Problem.unreadable) { try ClientConfig.json(adding: url, to: Data("{ not json".utf8)) }
    }

    @Test func `json: each client's own shape is written and recognised`() throws {
        let vscode = ClientConfig.JSONShape(key: "servers", type: "http")
        let result = try #require(try ClientConfig.json(adding: url, to: Data(#"{"servers":{"other":{"type":"stdio","command":"x"}}}"#.utf8), shape: vscode))
        let servers = try #require((try JSONSerialization.jsonObject(with: result) as? [String: Any])?["servers"] as? [String: Any])
        let entry = try #require(servers["daydream"] as? [String: String])
        #expect(entry == ["type": "http", "url": url])
        #expect(servers["other"] != nil)
        #expect(ClientConfig.jsonHasServer(result, shape: vscode))
        // Looked for in the wrong place, it isn't found.
        #expect(!ClientConfig.jsonHasServer(result))

        let windsurf = ClientConfig.JSONShape(urlField: "serverUrl")
        let second = try #require(try ClientConfig.json(adding: url, to: nil, shape: windsurf))
        #expect(String(decoding: second, as: UTF8.self).contains("\"serverUrl\" : \"http://127.0.0.1:4747/mcp\""))
    }

    @Test func `json: a file with comments is left alone`() {
        let jsonc = Data("{\n  // my servers\n  \"servers\": {}\n}".utf8)
        #expect(throws: ClientConfig.Problem.unreadable) { try ClientConfig.json(adding: url, to: jsonc, shape: .init(key: "servers")) }
    }

    @Test func `the snippet for manual setup is valid JSON in the client's shape`() throws {
        let text = ClientConfig.snippet(url: url, shape: .init(type: "streamableHttp"))
        let root = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let entry = try #require((root["mcpServers"] as? [String: Any])?["daydream"] as? [String: String])
        #expect(entry == ["type": "streamableHttp", "url": url])
    }

    @Test func `only this Mac's own names count as loopback`() {
        #expect(ClientConfig.isLoopback(host: "127.0.0.1"))
        #expect(ClientConfig.isLoopback(host: "LocalHost"))
        #expect(ClientConfig.isLoopback(host: "[::1]"))
        #expect(!ClientConfig.isLoopback(host: "127.0.0.1.evil.example"))
        #expect(!ClientConfig.isLoopback(host: "evil.example"))
        #expect(!ClientConfig.isLoopback(host: "192.168.1.5"))
        #expect(!ClientConfig.isLoopback(host: ""))
    }

    @Test func `a program entry is added next to the servers already there`() throws {
        let before = Data(#"{"mcpServers":{"other":{"command":"node","args":["x.js"]}},"preferences":{"a":1}}"#.utf8)
        let after = try #require(try ClientConfig.json(settingCommand: "/Apps/Daydream.app/Contents/MacOS/Daydream", arguments: ["mcp"], in: before))
        let root = try #require(try JSONSerialization.jsonObject(with: after) as? [String: Any])
        let servers = try #require(root["mcpServers"] as? [String: Any])
        #expect((servers["other"] as? [String: Any])?["command"] as? String == "node")
        #expect(root["preferences"] != nil)
        #expect(ClientConfig.jsonCommand(after) == "/Apps/Daydream.app/Contents/MacOS/Daydream")
        #expect((servers["daydream"] as? [String: Any])?["args"] as? [String] == ["mcp"])
    }

    @Test func `a program entry that is already right is left alone`() throws {
        let first = try #require(try ClientConfig.json(settingCommand: "/a/Daydream", arguments: ["mcp"], in: nil))
        #expect(try ClientConfig.json(settingCommand: "/a/Daydream", arguments: ["mcp"], in: first) == nil)
    }

    @Test func `a program entry pointing at an old place is brought up to date`() throws {
        let first = try #require(try ClientConfig.json(settingCommand: "/old/Daydream", arguments: ["mcp"], in: nil))
        let second = try #require(try ClientConfig.json(settingCommand: "/new/Daydream", arguments: ["mcp"], in: first))
        #expect(ClientConfig.jsonCommand(second) == "/new/Daydream")
    }

    @Test func `a file with comments is not rewritten for a program entry either`() {
        let commented = Data("{ // mine\n \"mcpServers\": {} }".utf8)
        #expect(throws: ClientConfig.Problem.unreadable) {
            try ClientConfig.json(settingCommand: "/a/Daydream", arguments: ["mcp"], in: commented)
        }
        #expect(ClientConfig.jsonCommand(commented) == nil)
    }
}
