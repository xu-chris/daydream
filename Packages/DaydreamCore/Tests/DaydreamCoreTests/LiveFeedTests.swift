import Testing
@testable import DaydreamCore

@Suite("LiveFeed")
struct LiveFeedTests {
    @Test func `empty feed has no news and nothing to take`() {
        var feed = LiveFeed<Int>()
        #expect(!feed.hasNews)
        #expect(feed.takeUndelivered().isEmpty)
    }

    @Test func `voice lines alone are not news`() {
        var feed = LiveFeed<Int>()
        feed.append(.voice, "Hello!")
        #expect(!feed.hasNews)
        feed.append(.status, "A call is in progress.")
        #expect(feed.hasNews)
    }

    @Test(arguments: [LiveFeed<Int>.Kind.user, .status])
    func `user and status entries are news`(kind: LiveFeed<Int>.Kind) {
        var feed = LiveFeed<Int>()
        feed.append(kind, "x")
        #expect(feed.hasNews)
    }

    @Test func `taking delivers everything once`() {
        var feed = LiveFeed<Int>()
        feed.append(.user, "one", attachments: [1, 2])
        feed.append(.voice, "two")
        let first = feed.takeUndelivered()
        #expect(first.map(\.text) == ["one", "two"])
        #expect(first.map(\.kind) == [.user, .voice])
        #expect(first[0].attachments == [1, 2])
        #expect(first[1].attachments.isEmpty)
        #expect(!feed.hasNews)
        #expect(feed.takeUndelivered().isEmpty)
        feed.append(.user, "three")
        #expect(feed.hasNews)
        #expect(feed.takeUndelivered().map(\.text) == ["three"])
    }

    @Test func `news that was already delivered does not count`() {
        var feed = LiveFeed<Int>()
        feed.append(.user, "a")
        _ = feed.takeUndelivered()
        feed.append(.voice, "b")
        #expect(!feed.hasNews)
    }

    @Test func `line formats`() {
        let entries: [LiveFeed<Int>.Entry] = [
            .init(kind: .user, text: "Look [☞1]"),
            .init(kind: .voice, text: "Sure."),
            .init(kind: .status, text: "The call has ended"),
        ]
        #expect(LiveFeed<Int>.lines(for: entries) == [
            "User: Look [☞1]",
            "Voice (already said to the user): Sure.",
            "[The call has ended]",
        ])
    }

    @Test func `trimming keeps the newest 201 once 401 are reached`() {
        var feed = LiveFeed<Int>()
        for index in 0..<400 { feed.append(.user, "\(index)") }
        feed.append(.user, "400")
        let all = feed.takeUndelivered()
        #expect(all.count == 201)
        #expect(all.first?.text == "200")
        #expect(all.last?.text == "400")
    }

    @Test func `trimming keeps the delivered cursor consistent`() {
        var feed = LiveFeed<Int>()
        for index in 0..<300 { feed.append(.user, "\(index)") }
        _ = feed.takeUndelivered()                       // delivered = 300
        for index in 300..<401 { feed.append(.user, "\(index)") }  // trims at 401: drops 200, cursor 100
        let rest = feed.takeUndelivered()
        #expect(rest.map(\.text) == (300...400).map(String.init))
    }

    @Test func `trimming past an undelivered cursor makes the rest undelivered`() {
        var feed = LiveFeed<Int>()
        for index in 0..<100 { feed.append(.user, "\(index)") }
        _ = feed.takeUndelivered()                       // delivered = 100
        for index in 100..<401 { feed.append(.voice, "\(index)") }
        // Cursor was 100, minus 200 clamps to 0: the 201 kept entries are all undelivered.
        let rest = feed.takeUndelivered()
        #expect(rest.count == 201)
        #expect(rest.first?.text == "200")
    }
}
