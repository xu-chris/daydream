import DaydreamCore
import Foundation
import Security

/// Where Daydream keeps what it writes: call transcripts, the diagnostics log, the note that lets
/// a call survive a restart. Transcripts are private, so the folder is readable by its owner only.
enum AppFolder {
    static let url: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Daydream", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        return folder
    }()
}

/// The secret every request to Daydream's server must present (see `ServerAccess`).
///
/// Made once, from the system's random generator, and kept in a file only the user can read,
/// in Daydream's folder. A file rather than the Keychain: the assistants Daydream is connected
/// to hold the same secret in their own configuration files, so the Keychain would protect
/// only one of several copies — and the go-between that assistants start (`Daydream mcp`)
/// must be able to read it without a Keychain prompt.
enum ServerToken {
    static let current: String = {
        let file = AppFolder.url.appendingPathComponent("server-token")
        if let stored = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           stored.count >= 32 {
            return stored
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            // Without randomness there is no secret; an empty one lets nobody in (see ServerAccess).
            return ""
        }
        let token = ServerAccess.token(from: bytes)
        FileManager.default.createFile(atPath: file.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
        return token
    }()
}

/// A small running log of what the app did (never what was said), kept next to the call
/// transcripts. When a call misbehaves, this is where to look first.
enum Diagnostics {
    private static let queue = DispatchQueue(label: "daydream.diagnostics")
    private static let file = AppFolder.url.appendingPathComponent("daydream.log")

    /// Logs whenever the main thread was unresponsive for more than half a second — the kind
    /// of stall that shows up as a frozen island or a late greeting.
    static func watchForHangs() {
        let watcher = DispatchSource.makeTimerSource(queue: queue)
        watcher.schedule(deadline: .now() + 1, repeating: 0.25)
        watcher.setEventHandler {
            let asked = Date.now
            DispatchQueue.main.async {
                let delay = Date.now.timeIntervalSince(asked)
                if delay > 0.5 { note("main thread was blocked for \(Int(delay * 1000)) ms") }
            }
        }
        watcher.resume()
        hangWatcher = watcher
    }

    nonisolated(unsafe) private static var hangWatcher: DispatchSourceTimer?   // set once at launch, then only kept alive

    static func note(_ message: String) {
        let line = "\(Date.now.formatted(.iso8601.time(includingFractionalSeconds: true))) \(message)\n"
        queue.async {
            // Start over once the file has grown past a megabyte.
            // Asked of the file system each time: a URL remembers the size it was first told.
            if let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int, size > 1_000_000 {
                try? FileManager.default.removeItem(at: file)
            }
            if let handle = try? FileHandle(forWritingTo: file) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            } else {
                try? Data(line.utf8).write(to: file)
            }
        }
    }
}
