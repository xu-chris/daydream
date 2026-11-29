import Testing
@testable import DaydreamCore

@Suite("VoicePrompt")
struct VoicePromptTests {
    @Test func `system prompt without briefing`() {
        let prompt = VoicePrompt.system(language: .english, briefing: nil, caller: nil)
        #expect(prompt.hasPrefix("You are Claude, on a live voice and video call with the user through Daydream"))
        #expect(prompt.hasSuffix("The user is calling you. Greet them in a few words and find out what's on their mind."))
        #expect(prompt.contains("- Speak English unless the user switches language."))
        #expect(prompt.contains("reply with only [[wait]]."))
        #expect(prompt.contains("put [[hang_up]] at the end."))
        #expect(prompt.contains("To the user you are one and the same Claude, so say \"I\", never \"the agent\"."))
    }

    @Test func `system prompt in German`() {
        let prompt = VoicePrompt.system(language: .german, briefing: nil, caller: nil)
        #expect(prompt.contains("- Speak German (informal \"du\") unless the user switches language."))
    }

    @Test func `system prompt with briefing`() {
        let prompt = VoicePrompt.system(language: .english, briefing: "Review the logo.", caller: "Codex")
        #expect(prompt.hasSuffix("""
        Your working half started this call. What it wants to talk about:
        Review the logo.

        After your greeting, get to the point. The call does not end when that is settled — stay on the line and keep working with them.
        """))
        #expect(!prompt.contains("The user is calling you."))
    }

    @Test func `an empty briefing counts as none`() {
        #expect(VoicePrompt.system(language: .english, briefing: "", caller: nil)
            == VoicePrompt.system(language: .english, briefing: nil, caller: nil))
    }

    @Test func `cues and notes`() {
        #expect(VoicePrompt.greetingCue == "[The call has just connected. Greet the user.]")
        #expect(VoicePrompt.resumeCue(conversation: "User: hi") == """
        [The line dropped for a few seconds in the middle of this call (the app was restarted or the connection to you was lost). You are back now. The conversation so far (lines marked "Voice" are what you said):
        User: hi
        Say in three or four words that you are back, nothing else.]
        """)
        #expect(VoicePrompt.cutInNote(heardOnly: "Das ist") == "[The user cut in while you were speaking. They heard only: \"Das ist\"]")
        #expect(VoicePrompt.droppedReplyNote == "[The user kept talking before you could answer, so your last reply was never spoken.]")
        // The wording may change; what it must say is that work needs the assistant to join.
        #expect(VoicePrompt.noAgentNote.contains("no work can be done"))
        #expect(VoicePrompt.noAgentNote.contains("assistant has to join"))
        #expect(VoicePrompt.cameraLegend == "[Attached: what the camera sees right now.]")
    }

    @Test func `agent notes in both cases`() {
        let notes = ["Build finished", "Any questions?"]
        #expect(VoicePrompt.agentNotes(notes, userSpoke: false) == """
        [From your working half: Build finished]
        [From your working half: Any questions?]
        [The user hasn't said anything new. Pass this on now, briefly.]
        """)
        #expect(VoicePrompt.agentNotes(notes, userSpoke: true) == """
        [From your working half: Build finished]
        [From your working half: Any questions?]
        [Answer them, and pass this on, briefly.]
        """)
    }

    @Test func `pointing legends`() {
        #expect(VoicePrompt.pointingLegend(index: 2, isScreen: true)
            == "[☞2 = image 2: their screen at that moment; the cursor, circled in red, is where they pointed.]")
        #expect(VoicePrompt.pointingLegend(index: 1, isScreen: false) == "[☞1 = image 1: the camera at that moment.]")
    }

    @Test func `look words`() {
        #expect(VoicePrompt.lookWords.count == 19)
        #expect(VoicePrompt.lookWords.first == "schau")
        #expect(VoicePrompt.lookWords.last == "picture")
    }

    @Test func `the voice is whoever is behind it`() {
        let codex = VoicePrompt.system(language: .english, briefing: nil, caller: nil, name: "Codex")
        #expect(codex.contains("You are Codex,"))
        #expect(!codex.contains("Claude"))
        #expect(VoicePrompt.system(language: .english, briefing: nil, caller: nil).contains("You are Claude,"))
    }

    @Test func `the voice is for any kind of task, not only for programming`() {
        let prompt = VoicePrompt.system(language: .english, briefing: nil, caller: nil)
        #expect(prompt.contains("sparring partner"))
        #expect(!prompt.contains("coding agent"))
    }
}
