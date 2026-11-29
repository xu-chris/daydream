import Testing
@testable import DaydreamCore

@Suite("Deixis")
struct DeixisTests {
    @Test func `tokens lowercases and keeps apostrophes, letters and digits`() {
        #expect(Deixis.tokens("Don't Look, HERE! 42 Äpfel").map(String.init) == ["don't", "look", "here", "42", "äpfel"])
    }

    @Test func `tokens of empty or punctuation-only text is empty`() {
        #expect(Deixis.tokens("").isEmpty)
        #expect(Deixis.tokens("... !?").isEmpty)
    }

    @Test func `wordCount counts tokens`() {
        #expect(Deixis.wordCount("one two  three") == 3)
        #expect(Deixis.wordCount("") == 0)
    }

    @Test(arguments: [
        ("", 0),
        ("nothing to see", 0),
        ("look here", 1),
        ("Hier und da und DORT", 3),
        ("here there here", 3),
        ("hereby", 0),
    ])
    func `count of pointing words`(text: String, expected: Int) {
        #expect(Deixis.count(in: text) == expected)
    }

    @Test func `annotate without markers returns text unchanged`() {
        #expect(Deixis.annotate("look here", markers: [:]) == "look here")
    }

    @Test func `annotate inserts marker after the matching occurrence`() {
        #expect(Deixis.annotate("look here and there", markers: [1: 1, 2: 2]) == "look here [☞1] and there [☞2]")
    }

    @Test func `annotate only marks requested occurrences`() {
        #expect(Deixis.annotate("here, there, hier", markers: [2: 7]) == "here, there [☞7], hier")
    }

    @Test func `annotate keeps punctuation after the word`() {
        #expect(Deixis.annotate("Schau hier.", markers: [1: 1]) == "Schau hier [☞1].")
    }

    @Test func `annotate matches case-insensitively`() {
        #expect(Deixis.annotate("HERE we go", markers: [1: 3]) == "HERE [☞3] we go")
    }

    @Test func `annotate appends markers for occurrences that no longer exist`() {
        #expect(Deixis.annotate("no pointing", markers: [1: 1]) == "no pointing [☞1]")
        #expect(Deixis.annotate("here", markers: [1: 1, 3: 5, 2: 4]) == "here [☞1] [☞4] [☞5]")
    }

    @Test(arguments: [
        ("Das ist fertig.", true),
        ("Ist das fertig?", true),
        ("Super!", true),
        ("Das ist fertig", false),
        ("Ich möchte und.", false),
        ("Ich möchte, dass.", false),
        ("I want to.", false),
        ("Wait for the.", false),
        ("  Fertig.  \n", true),
        ("", false),
        (".", false),
        ("Hmm...", true),
    ])
    func `looksFinished`(text: String, expected: Bool) {
        #expect(Deixis.looksFinished(text) == expected)
    }

    @Test(arguments: [
        (0, "one two three", "one two three"),
        (1, "one two three", "two three"),
        (2, "one, two, three", "three"),
        (3, "one two three", ""),
        (5, "one two three", ""),
        (1, "", ""),
        (0, "", ""),
        (1, "  one   two", "two"),
    ])
    func `droppingFirstWords`(count: Int, text: String, expected: String) {
        #expect(Deixis.droppingFirstWords(count, from: text) == expected)
    }

    @Test func `echo with no heard words counts as echo`() {
        #expect(Deixis.isEcho("", of: "anything"))
        #expect(Deixis.isEcho("...", of: "anything"))
    }

    @Test func `echo when most heard words were spoken`() {
        #expect(Deixis.isEcho("the quick brown fox", of: "The quick brown fox jumps"))
        // 7 of 10 words overlap: exactly at the threshold.
        #expect(Deixis.isEcho("a b c d e f g x y z", of: "a b c d e f g"))
    }

    @Test func `not echo when below the threshold`() {
        #expect(!Deixis.isEcho("completely different words", of: "the quick brown fox"))
        // 6 of 10 overlap.
        #expect(!Deixis.isEcho("a b c d e f w x y z", of: "a b c d e f g"))
    }
}
