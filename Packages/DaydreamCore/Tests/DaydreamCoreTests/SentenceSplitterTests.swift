import Testing
@testable import DaydreamCore

@Suite("SentenceSplitter")
struct SentenceSplitterTests {
    @Test func `pops a sentence ended by punctuation and whitespace`() {
        var buffer = "Hallo zusammen. Wie geht's"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Hallo zusammen.")
        #expect(buffer == " Wie geht's")
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer == " Wie geht's")
    }

    @Test func `leading newline does not crash and is skipped`() {
        var buffer = "\nHallo zusammen. Wie geht's"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Hallo zusammen.")
        #expect(buffer == " Wie geht's")
    }

    @Test func `multiple consecutive newlines are skipped`() {
        var buffer = "\n\n\n\nHallo zusammen. Wie"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Hallo zusammen.")
        #expect(buffer == " Wie")
    }

    @Test func `only newlines yields nil and empties the buffer`() {
        var buffer = "\n\n\n"
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer.isEmpty)
    }

    @Test func `newline ends a sentence regardless of length`() {
        var buffer = "Hi\nDu da"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Hi")
        #expect(buffer == "Du da")
    }

    @Test func `empty buffer yields nil`() {
        var buffer = ""
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer.isEmpty)
    }

    @Test func `buffer of only a marker is never consumed`() {
        var buffer = "[[wait]]"
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer == "[[wait]]")
    }

    @Test func `text before a marker without terminator stays in the buffer`() {
        var buffer = "Das ist ein Satz[[hang_up]]"
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer == "Das ist ein Satz[[hang_up]]")
    }

    @Test func `sentence before a marker is popped, marker remains`() {
        var buffer = "Das ist ein Satz.\n[[hang_up]]"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Das ist ein Satz.")
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer == "[[hang_up]]")
    }

    @Test func `unfinished marker is never consumed`() {
        var buffer = "Hallo zusammen. [[wa"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Hallo zusammen.")
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer == " [[wa")
    }

    @Test func `punctuation inside a marker is ignored`() {
        var buffer = "[[wait. now ]] and more text here"
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
    }

    @Test func `punctuation before 12 characters does not end a sentence`() {
        var buffer = "Hi. Das ist"
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer == "Hi. Das ist")
    }

    @Test(arguments: [".", "!", "?", "…"])
    func `all terminators end a sentence once long enough`(terminator: String) {
        var buffer = "Hallo zusammen\(terminator) Weiter"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Hallo zusammen\(terminator)")
    }

    @Test func `terminator at the very end waits for following whitespace`() {
        var buffer = "Hallo zusammen."
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer == "Hallo zusammen.")
    }

    @Test func `multi-scalar characters count as one character each`() {
        var buffer = "Das war toll 👍🏽👨‍👩‍👧. Und weiter"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Das war toll 👍🏽👨‍👩‍👧.")
        #expect(buffer == " Und weiter")
    }

    @Test func `emoji before the threshold keep the count in characters`() {
        // 4 characters before the period: too short even though it is many UTF-8 bytes.
        var buffer = "👍🏽👨‍👩‍👧🎉🎉. Weiter"
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
    }

    @Test func `multiple sentences are popped one by one`() {
        var buffer = "Erster langer Satz. Zweiter langer Satz! Rest"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Erster langer Satz.")
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Zweiter langer Satz!")
        #expect(SentenceSplitter.popSentence(from: &buffer) == nil)
        #expect(buffer == " Rest")
    }

    @Test func `streaming one character at a time reproduces the words`() {
        let input = "\nHallo zusammen. Wie geht's euch heute?\nIch bin gleich fertig! 👍🏽 Dann gibt es Kuchen… Und Kaffee.\n\nEnde"
        var buffer = ""
        var popped: [String] = []
        for character in input {
            buffer.append(character)
            while let sentence = SentenceSplitter.popSentence(from: &buffer) { popped.append(sentence) }
        }
        let rebuilt = (popped + [buffer]).joined(separator: " ").split(whereSeparator: \.isWhitespace)
        let expected = input.split(whereSeparator: \.isWhitespace)
        #expect(rebuilt == expected)
        #expect(popped.count >= 4)
    }

    @Test func `streaming a text with a trailing marker keeps the marker in the remainder`() {
        let input = "Alles klar, bis gleich. [[hang_up]]"
        var buffer = ""
        var popped: [String] = []
        for character in input {
            buffer.append(character)
            while let sentence = SentenceSplitter.popSentence(from: &buffer) { popped.append(sentence) }
        }
        #expect(popped == ["Alles klar, bis gleich."])
        #expect(buffer.trimmingCharacters(in: .whitespaces) == "[[hang_up]]")
    }

    @Test func `CRLF line ending ends a sentence`() {
        // "\r\n" is a single Character in Swift, distinct from "\n"; both count as a line break.
        var buffer = "Hi\r\nDu da"
        #expect(SentenceSplitter.popSentence(from: &buffer) == "Hi")
        #expect(buffer == "Du da")
    }
}
