import Foundation

/// Who may speak to Daydream's server.
///
/// Listening only on this Mac is not protection by itself: every program on it — and, without
/// further checks, every web page open in a browser — can reach a local port. So each request
/// must present a secret that only Daydream and the assistants it was connected to know. The
/// secret travels either in the address (`/mcp/<token>`), which every assistant can be given
/// whatever its configuration format, or as a standard `Authorization: Bearer` header.
public nonisolated enum ServerAccess {
    public static let basePath = "/mcp"

    /// The address an assistant is given.
    public static func address(port: Int, token: String) -> String {
        "http://127.0.0.1:\(port)\(basePath)/\(token)"
    }

    /// - Parameters:
    ///   - target: the request target from the request line (path, possibly with a query).
    ///   - authorization: the `Authorization` header, if sent.
    public static func isGranted(target: String, authorization: String?, token: String) -> Bool {
        // No token configured must mean nobody gets in, never everybody.
        guard token.count >= 16 else { return false }
        let path = target.prefix { $0 != "?" }
        if path.hasPrefix(basePath + "/"), same(String(path.dropFirst(basePath.count + 1)), token) { return true }
        if let authorization {
            let parts = authorization.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            if parts.count == 2, parts[0].lowercased() == "bearer",
               same(parts[1].trimmingCharacters(in: .whitespaces), token) { return true }
        }
        return false
    }

    /// Compares in time that depends only on the lengths, so that how long a wrong guess takes
    /// to be refused says nothing about how much of it was right.
    static func same(_ candidate: String, _ secret: String) -> Bool {
        let a = Array(candidate.utf8), b = Array(secret.utf8)
        var difference = UInt8(a.count == b.count ? 0 : 1)
        for index in 0..<b.count {
            difference |= (index < a.count ? a[index] : 0) ^ b[index]
        }
        return difference == 0
    }

    /// A new secret from the given random bytes (32 of them from the system's generator), as text
    /// that is safe in an address.
    public static func token(from bytes: [UInt8]) -> String {
        bytes.map { byte in
            let digits = Array("0123456789abcdef")
            return String([digits[Int(byte >> 4)], digits[Int(byte & 0x0F)]])
        }.joined()
    }
}
