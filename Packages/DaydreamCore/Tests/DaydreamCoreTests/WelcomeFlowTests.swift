import Testing
@testable import DaydreamCore

@Suite struct WelcomeFlowTests {
    @Test func `with nothing in place every step comes in order`() {
        let state = WelcomeState()
        #expect(state.next(after: .hello) == .microphone)
        #expect(state.next(after: .microphone) == .camera)
        #expect(state.next(after: .camera) == .assistant)
        #expect(state.next(after: .assistant) == .ready)
        #expect(state.next(after: .ready) == .ready)
    }

    @Test func `what is already in place is not asked for again`() {
        #expect(WelcomeState(microphoneAllowed: true).next(after: .hello) == .camera)
        #expect(WelcomeState(microphoneAllowed: true, cameraAllowed: true).next(after: .hello) == .assistant)
        #expect(WelcomeState(microphoneAllowed: true, cameraAllowed: true, assistantConnected: true).next(after: .hello) == .ready)
        #expect(WelcomeState(assistantConnected: true).next(after: .camera) == .ready)
    }

    @Test func `a step left for later is passed over but does not count as done`() {
        let state = WelcomeState(skipped: [.camera])
        #expect(state.next(after: .microphone) == .assistant)
        #expect(!state.isTicked(.camera))
    }

    @Test func `only what was really granted is ticked`() {
        let state = WelcomeState(microphoneAllowed: true, assistantConnected: true)
        #expect(state.isTicked(.microphone))
        #expect(!state.isTicked(.camera))
        #expect(state.isTicked(.assistant))
        #expect(!state.isTicked(.hello))
        #expect(!state.isTicked(.ready))
    }

    @Test func `the voice speaks only at the two ends, in the user's language`() {
        #expect(WelcomeVoice.line(for: .hello, language: .german)?.hasPrefix("Hallo") == true)
        #expect(WelcomeVoice.line(for: .hello, language: .english)?.hasPrefix("Hello") == true)
        #expect(WelcomeVoice.line(for: .ready, language: .english) != nil)
        for step in [WelcomeStep.microphone, .camera, .assistant] {
            #expect(WelcomeVoice.line(for: step, language: .english) == nil)
        }
    }
}
