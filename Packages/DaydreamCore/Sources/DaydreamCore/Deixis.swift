import Foundation

/// Pointing words ("here", "there", "hier", "da", "dort"): the moments where the user
/// is showing something rather than describing it.
public nonisolated enum Deixis {
    public static let words: Set<String> = ["here", "there", "hier", "da", "dort"]

    public static func tokens(_ text: String) -> [Substring] {
        text.lowercased().matches(of: /[\p{L}\p{N}']+/).map(\.output)
    }

    public static func wordCount(_ text: String) -> Int { tokens(text).count }

    public static func count(in text: String) -> Int {
        tokens(text).count { words.contains(String($0)) }
    }

    /// Inserts `[☞n]` after the k-th pointing word for every `k` in `markers` (1-based occurrence → image number).
    public static func annotate(_ text: String, markers: [Int: Int]) -> String {
        guard !markers.isEmpty else { return text }
        var result = text
        var occurrence = 0
        var insertions: [(String.Index, String)] = []
        for match in text.matches(of: /[\p{L}\p{N}']+/) where words.contains(match.output.lowercased()) {
            occurrence += 1
            if let number = markers[occurrence] {
                insertions.append((match.range.upperBound, " [☞\(number)]"))
            }
        }
        for (index, marker) in insertions.reversed() {
            result.insert(contentsOf: marker, at: index)
        }
        // Pointing moments whose word was later re-transcribed away still deserve a marker.
        for (key, number) in markers.sorted(by: { $0.key < $1.key }) where key > occurrence {
            result += " [☞\(number)]"
        }
        return result
    }

    /// Words a sentence doesn't end on: if the user stops here, they are still thinking.
    private static let trailingConnectors: Set<String> = [
        "und", "oder", "aber", "also", "weil", "dass", "wenn", "denn", "sondern", "mit", "für", "zum", "zur", "der", "die", "das", "ein", "eine", "ich", "kann",
        "and", "or", "but", "so", "because", "that", "if", "when", "with", "for", "to", "the", "a", "an", "i", "can",
    ]

    /// Whether what was said reads as a complete thought (as opposed to trailing off mid-sentence).
    public static func looksFinished(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, ".?!".contains(last) else { return false }
        guard let finalWord = tokens(trimmed).last else { return false }
        return !trailingConnectors.contains(String(finalWord))
    }

    /// `text` without its first `count` words.
    public static func droppingFirstWords(_ count: Int, from text: String) -> String {
        let matches = text.matches(of: /[\p{L}\p{N}']+/)
        guard count > 0 else { return text }
        guard matches.count > count else { return "" }
        return String(text[matches[count].range.lowerBound...])
    }

    /// True when most of `heard` is just Claude's own voice leaking back into the microphone.
    public static func isEcho(_ heard: String, of spoken: String) -> Bool {
        let heardWords = tokens(heard)
        guard !heardWords.isEmpty else { return true }
        let spokenWords = Set(tokens(spoken))
        let overlap = heardWords.count { spokenWords.contains($0) }
        return Double(overlap) / Double(heardWords.count) >= 0.7
    }
}
