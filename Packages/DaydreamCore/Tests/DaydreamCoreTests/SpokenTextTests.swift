import Testing
@testable import DaydreamCore

@Suite("SpokenText")
struct SpokenTextTests {
    @Test func `plain sentences are kept word for word`() {
        #expect(SpokenText.sentences("Fertig, die Buttons sind jetzt blau. Soll ich auch die Ränder anpassen?")
            == ["Fertig, die Buttons sind jetzt blau.", "Soll ich auch die Ränder anpassen?"])
    }

    @Test func `a short text without punctuation is one sentence`() {
        #expect(SpokenText.sentences("Moment") == ["Moment"])
    }

    @Test func `nothing to say gives no sentences`() {
        #expect(SpokenText.sentences("  \n ").isEmpty)
        #expect(SpokenText.sentences("```\nlet x = 1\n```").isEmpty)
    }

    @Test func `emphasis and inline code lose their marks, not their words`() {
        #expect(SpokenText.sentences("I changed **CallManager** and the `tell` tool.")
            == ["I changed CallManager and the tell tool."])
        #expect(SpokenText.sentences("That is _really_ odd.") == ["That is really odd."])
    }

    @Test func `underscores inside words stay`() {
        #expect(SpokenText.plain("The file is call_manager notes") == "The file is call_manager notes")
    }

    @Test func `list items become sentences of their own`() {
        #expect(SpokenText.sentences("Two things:\n- the colours\n- the spacing")
            == ["Two things:", "the colours", "the spacing"])
        #expect(SpokenText.sentences("1. Build\n2) Test") == ["Build", "Test"])
    }

    @Test func `headings and quotes lose their marks`() {
        #expect(SpokenText.sentences("## Result\n> It works.") == ["Result", "It works."])
    }

    @Test func `links keep their label and bare addresses are left out`() {
        #expect(SpokenText.sentences("See [the release notes](https://example.com/notes) for more.")
            == ["See the release notes for more."])
        #expect(SpokenText.sentences("It is at https://example.com/a/b now.") == ["It is at now."])
    }

    @Test func `a code block is left out and the words around it stay`() {
        #expect(SpokenText.sentences("Here is the fix.\n```swift\nlet a = 1\n```\nIt builds again.")
            == ["Here is the fix.", "It builds again."])
    }
}
