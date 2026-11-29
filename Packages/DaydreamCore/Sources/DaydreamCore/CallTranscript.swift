import Foundation

/// What was said on a call, and the report agents receive when it ends.
public nonisolated struct CallTranscript: Sendable {
    public enum Speaker: String, Sendable { case user = "User", assistant = "Claude" }

    public struct Line: Sendable {
        public var speaker: Speaker
        public var text: String

        public init(speaker: Speaker, text: String) {
            self.speaker = speaker
            self.text = text
        }
    }

    public private(set) var lines: [Line] = []

    public init() {}

    public mutating func append(_ speaker: Speaker, _ text: String) {
        lines.append(Line(speaker: speaker, text: text))
    }

    /// The last `limit` lines as "User: …" / "Claude: …".
    public func recentLines(_ limit: Int) -> [String] {
        lines.suffix(limit).map { "\($0.speaker.rawValue): \($0.text)" }
    }

    /// The text of the finished call, as agents receive it.
    public func report(durationSeconds seconds: Int, endedBy: String, imageCount: Int) -> String {
        let body = lines.map { "\($0.speaker.rawValue): \($0.text)" }.joined(separator: "\n")
        var text = """
        Voice call with the user: \(seconds / 60) min \(seconds % 60) s, ended by \(endedBy).
        The user's lines are on-device speech recognition and may contain mis-heard words; \
        "[☞n]" marks a moment they pointed at something.

        \(body.isEmpty ? "(Nothing was said.)" : body)
        """
        if imageCount > 0 {
            text += "\n\nAttached: \(imageCount) image(s) of what the user pointed at during the call, in order."
        }
        return text
    }
}
