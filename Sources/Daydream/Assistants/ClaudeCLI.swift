import Foundation

/// Where the `claude` command-line tool lives, for connecting Claude Code to Daydream.
enum ClaudeCLI {
    static func find() -> URL? {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
}
