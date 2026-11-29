import Testing
@testable import DaydreamCore

@Suite struct ServerAccessTests {
    let token = "0123456789abcdef0123456789abcdef"

    @Test func `the secret in the address opens the door`() {
        #expect(ServerAccess.isGranted(target: "/mcp/\(token)", authorization: nil, token: token))
        #expect(ServerAccess.isGranted(target: "/mcp/\(token)?x=1", authorization: nil, token: token))
    }

    @Test func `the secret as a bearer header opens the door`() {
        #expect(ServerAccess.isGranted(target: "/mcp", authorization: "Bearer \(token)", token: token))
        #expect(ServerAccess.isGranted(target: "/mcp", authorization: "bearer  \(token)", token: token))
    }

    @Test(arguments: ["/mcp", "/mcp/", "/", "/mcp/wrong", "/mcp/0123456789abcdef0123456789abcde", "/mcp/0123456789abcdef0123456789abcdef0", "/other/0123456789abcdef0123456789abcdef"])
    func `anything else in the address is refused`(target: String) {
        #expect(!ServerAccess.isGranted(target: target, authorization: nil, token: token))
    }

    @Test(arguments: ["Bearer wrong", "Basic 0123456789abcdef0123456789abcdef", "0123456789abcdef0123456789abcdef", "Bearer", ""])
    func `any other header is refused`(header: String) {
        #expect(!ServerAccess.isGranted(target: "/mcp", authorization: header, token: token))
    }

    @Test func `without a secret configured nobody gets in`() {
        #expect(!ServerAccess.isGranted(target: "/mcp/", authorization: nil, token: ""))
        #expect(!ServerAccess.isGranted(target: "/mcp/short", authorization: "Bearer short", token: "short"))
    }

    @Test func `the address carries the secret`() {
        #expect(ServerAccess.address(port: 4747, token: token) == "http://127.0.0.1:4747/mcp/\(token)")
    }

    @Test func `a secret is text that is safe in an address`() {
        #expect(ServerAccess.token(from: [0x00, 0x0F, 0xA5, 0xFF]) == "000fa5ff")
    }
}
