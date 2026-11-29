import Testing
@testable import DaydreamCore

@Suite struct CallChoiceTests {
    @Test func `one waiting chat is called without asking`() {
        #expect(CallChoice.when(chatsWaiting: 1) == .direct)
    }

    @Test func `several waiting chats are offered to choose from`() {
        #expect(CallChoice.when(chatsWaiting: 2) == .ask)
        #expect(CallChoice.when(chatsWaiting: 7) == .ask)
    }

    @Test func `with no chat waiting the user is told how one gets there`() {
        #expect(CallChoice.when(chatsWaiting: 0) == .ask)
    }
}
