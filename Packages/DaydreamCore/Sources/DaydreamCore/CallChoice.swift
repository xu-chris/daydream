/// What happens when the user asks for a call without saying whom to call.
///
/// A call reaches one chat, and that chat is who answers. Which one must never be a guess the user
/// can't see: with exactly one chat waiting there is nothing to choose, otherwise they are asked.
public nonisolated enum CallChoice: Equatable, Sendable {
    /// Call the one chat that is waiting, without asking.
    case direct
    /// Ask: several chats are waiting — or none, and the user should learn how one gets there.
    case ask

    public static func when(chatsWaiting count: Int) -> CallChoice {
        count == 1 ? .direct : .ask
    }

    /// How many chats the question lists; with more waiting than this, the list scrolls.
    public static let visibleChats = 4
}
