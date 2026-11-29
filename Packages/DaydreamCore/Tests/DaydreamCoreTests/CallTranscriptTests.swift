import Testing
@testable import DaydreamCore

@Suite("CallTranscript")
struct CallTranscriptTests {
    @Test func `lines and recent lines`() {
        var transcript = CallTranscript()
        transcript.append(.assistant, "Hi!")
        transcript.append(.user, "Hallo")
        transcript.append(.assistant, "Wie geht's?")
        #expect(transcript.lines.count == 3)
        #expect(transcript.lines[1].speaker == .user)
        #expect(transcript.lines[1].text == "Hallo")
        #expect(transcript.recentLines(2) == ["User: Hallo", "Claude: Wie geht's?"])
        #expect(transcript.recentLines(10) == ["Claude: Hi!", "User: Hallo", "Claude: Wie geht's?"])
        #expect(transcript.recentLines(0).isEmpty)
    }

    @Test func `raw values`() {
        #expect(CallTranscript.Speaker.user.rawValue == "User")
        #expect(CallTranscript.Speaker.assistant.rawValue == "Claude")
    }

    @Test func `report with lines and images`() {
        var transcript = CallTranscript()
        transcript.append(.assistant, "Hi!")
        transcript.append(.user, "Look [☞1]")
        let expected = """
        Voice call with the user: 2 min 5 s, ended by the user.
        The user's lines are on-device speech recognition and may contain mis-heard words; "[☞n]" marks a moment they pointed at something.

        Claude: Hi!
        User: Look [☞1]

        Attached: 1 image(s) of what the user pointed at during the call, in order.
        """
        #expect(transcript.report(durationSeconds: 125, endedBy: "the user", imageCount: 1) == expected)
    }

    @Test func `report of an empty call`() {
        let expected = """
        Voice call with the user: 0 min 0 s, ended by an error.
        The user's lines are on-device speech recognition and may contain mis-heard words; "[☞n]" marks a moment they pointed at something.

        (Nothing was said.)
        """
        #expect(CallTranscript().report(durationSeconds: 0, endedBy: "an error", imageCount: 0) == expected)
    }
}
