import Foundation

/// What the assistant sends with `tell`, made ready to be spoken word for word.
///
/// Assistants are asked for plain spoken sentences, but chat habits slip through: emphasis,
/// bullets, inline code, links. Read out, those come out as "asterisk" or a URL spelled letter by
/// letter, so the markup is taken off and the words are kept. Nothing is reworded.
public nonisolated enum SpokenText {
    /// The text as sentences, in order, ready to be spoken one after another.
    public static func sentences(_ text: String) -> [String] {
        var buffer = plain(text) + "\n"
        var sentences: [String] = []
        while let sentence = SentenceSplitter.popSentence(from: &buffer) { sentences.append(sentence) }
        return sentences
    }

    /// The text without markdown, line breaks kept so that each list item stays a sentence.
    static func plain(_ text: String) -> String {
        var lines: [String] = []
        var inCodeBlock = false
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // A code block can't be spoken; it is left out whole.
            if trimmed.hasPrefix("```") {
                inCodeBlock.toggle()
                continue
            }
            if inCodeBlock { continue }
            var words = trimmed
            // Headings, quotes and list markers at the start of a line.
            words = words.replacing(/^(#{1,6}|>|[-*+•]|\d+[.)])\s+/, with: "")
            // [label](https://…) keeps its label; a bare address is not read out.
            words = words.replacing(/\[([^\]]+)\]\([^)]*\)/) { String($0.output.1) }
            words = words.replacing(/https?:\/\/\S+/, with: "")
            // Emphasis and inline code keep their words.
            words = words.replacing(/(\*\*|__|\*|`)/, with: "")
            words = words.replacing(/(^|[^A-Za-z0-9])_([^_]+)_(?![A-Za-z0-9])/) { String($0.output.1) + String($0.output.2) }
            words = words.replacing(/\s{2,}/, with: " ").trimmingCharacters(in: .whitespaces)
            if !words.isEmpty { lines.append(words) }
        }
        return lines.joined(separator: "\n")
    }
}
