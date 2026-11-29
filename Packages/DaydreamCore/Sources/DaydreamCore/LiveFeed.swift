import Foundation

/// The live feed that agents follow: what was said and shown, and how much of it they have been given.
public nonisolated struct LiveFeed<Attachment: Sendable>: Sendable {
    public enum Kind: Sendable, Equatable { case user, voice, status }

    public struct Entry: Sendable {
        public var kind: Kind
        public var text: String
        public var attachments: [Attachment]

        public init(kind: Kind, text: String, attachments: [Attachment] = []) {
            self.kind = kind
            self.text = text
            self.attachments = attachments
        }
    }

    private var entries: [Entry] = []
    private var delivered = 0

    public init() {}

    public mutating func append(_ kind: Kind, _ text: String, attachments: [Attachment] = []) {
        entries.append(Entry(kind: kind, text: text, attachments: attachments))
        // The feed only needs to reach back as far as an agent could still ask for.
        if entries.count > 400 {
            entries.removeFirst(200)
            delivered = max(0, delivered - 200)
        }
    }

    /// An undelivered entry that is worth waking an agent for (anything but the voice's own words).
    public var hasNews: Bool {
        entries[min(delivered, entries.count)...].contains { $0.kind != .voice }
    }

    /// Everything not yet delivered; marks it all delivered.
    public mutating func takeUndelivered() -> [Entry] {
        let batch = Array(entries[min(delivered, entries.count)...])
        delivered = entries.count
        return batch
    }

    /// One line per entry, as `listen` shows them.
    public static func lines(for entries: [Entry]) -> [String] {
        entries.map { entry in
            switch entry.kind {
            case .user: "User: \(entry.text)"
            case .voice: "Voice (already said to the user): \(entry.text)"
            case .status: "[\(entry.text)]"
            }
        }
    }
}
