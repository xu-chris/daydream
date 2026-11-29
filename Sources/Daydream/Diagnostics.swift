import Foundation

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

    /// Records what every thread of the app is doing for the next few seconds, into a file
    /// next to the log. Used to catch a stall in the act (hanging up, connecting).
    static func recordActivity(named name: String, seconds: Int = 4) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        let output = file.deletingLastPathComponent().appendingPathComponent("sample-\(name).txt")
        process.arguments = ["\(ProcessInfo.processInfo.processIdentifier)", "\(seconds)", "1", "-file", output.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    static func note(_ message: String) {
        let line = "\(Date.now.formatted(.iso8601.time(includingFractionalSeconds: true))) \(message)\n"
        queue.async {
            // Start over once the file has grown past a megabyte.
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1_000_000 {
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
