import Testing
@testable import DaydreamCore

@Suite("ReplyParser")
struct ReplyParserTests {
    @Test func `complete sentences are returned as they arrive`() {
        var parser = ReplyParser()
        #expect(parser.consume("Okay, I will do that now. ").isEmpty == false)
        var second = ReplyParser()
        #expect(second.consume("Okay, I will do that now. And then") == ["Okay, I will do that now."])
        #expect(second.consume(" more text here.") == [])
        #expect(second.finish() == "And then more text here.")
    }

    @Test func `a newline ends a sentence`() {
        var parser = ReplyParser()
        #expect(parser.consume("First line\nsecond") == ["First line"])
        #expect(parser.finish() == "second")
    }

    @Test func `a marker split across deltas is detected and removed`() {
        var parser = ReplyParser()
        #expect(parser.consume("Goodbye then. [[han").isEmpty == false)
        #expect(!parser.wantsHangUp)
        #expect(parser.consume("g_up]]").isEmpty)
        #expect(parser.wantsHangUp)
        #expect(parser.finish() == nil)
    }

    @Test func `text before a split marker is held back correctly`() {
        var parser = ReplyParser()
        var spoken: [String] = []
        for piece in ["Tsch", "üss, bis bald. ", "[[ha", "ng_", "up]]"] { spoken += parser.consume(piece) }
        #expect(spoken == ["Tschüss, bis bald."])
        #expect(parser.wantsHangUp)
        #expect(parser.finish() == nil)
    }

    @Test func `a reply that is only wait produces nothing`() {
        var parser = ReplyParser()
        #expect(parser.consume("[[wait]]").isEmpty)
        #expect(!parser.wantsHangUp)
        #expect(parser.finish() == nil)
    }

    @Test func `wait split across deltas produces nothing`() {
        var parser = ReplyParser()
        #expect(parser.consume("[[wa").isEmpty)
        #expect(parser.consume("it]]").isEmpty)
        #expect(parser.finish() == nil)
    }

    @Test func `streamed one character at a time`() {
        let reply = "Das mache ich gleich. Einen Moment noch bitte! Fertig [[hang_up]]"
        var parser = ReplyParser()
        var spoken: [String] = []
        for character in reply { spoken += parser.consume(String(character)) }
        #expect(spoken == ["Das mache ich gleich.", "Einen Moment noch bitte!"])
        #expect(parser.wantsHangUp)
        #expect(parser.finish() == "Fertig")
    }

    @Test func `one character at a time gives the same result as one delta`() {
        let reply = "Okay, das sieht gut aus. Ich baue es um.\nNoch eine Frage: [[wait]]"
        var whole = ReplyParser()
        var wholeSpoken = whole.consume(reply)
        let wholeRest = whole.finish()
        var streamed = ReplyParser()
        var streamedSpoken: [String] = []
        for character in reply { streamedSpoken += streamed.consume(String(character)) }
        wholeSpoken += []
        #expect(streamedSpoken == wholeSpoken)
        #expect(streamed.finish() == wholeRest)
        #expect(wholeRest == "Noch eine Frage:")
    }

    @Test func `an unfinished marker at the end is dropped`() {
        var parser = ReplyParser()
        #expect(parser.consume("Almost done [[han") == [])
        #expect(parser.finish() == "Almost done")
        #expect(!parser.wantsHangUp)
    }

    @Test func `finish trims and returns nil for whitespace`() {
        var parser = ReplyParser()
        _ = parser.consume("   \n  ")
        #expect(parser.finish() == nil)
        var other = ReplyParser()
        _ = other.consume("  tail without end  ")
        #expect(other.finish() == "tail without end")
    }

    @Test func `a stray double bracket holds back later sentences until the end`() {
        // Behaviour kept from the original: "[[" blocks sentence popping for everything after it,
        // and finish() discards it all.
        var parser = ReplyParser()
        #expect(parser.consume("Intro sentence here. See [[note and more. Another long sentence follows. ") == ["Intro sentence here."])
        #expect(parser.finish() == "See")
    }
}
