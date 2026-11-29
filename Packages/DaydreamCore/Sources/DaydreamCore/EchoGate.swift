import Foundation

/// Keeps the voice from hearing itself while still letting the user cut in.
///
/// While the assistant speaks the recogniser is fed silence. Echo cancellation removes most of
/// the voice from the microphone but not all; the user talking over it is distinctly louder than
/// that residue. The gate learns the residue's level and reopens for anything well above it.
public nonisolated struct EchoGate: Sendable {
    public enum Action: Equatable, Sendable {
        case closeGate
        case openGate(replayingRecent: Bool)
        case userCutIn
    }

    private var wasSpeaking = false
    private var echoTail = false
    private var echoLevel: Float = 0
    private var loudTicks = 0
    public private(set) var userCutIn = false

    public init() {}

    public mutating func tick(
        now: Date,
        speaking: Bool,
        level: Float,
        playbackStartedAt: Date?,
        speechEndedAt: Date,
        allowInterrupt: Bool
    ) -> [Action] {
        var actions: [Action] = []

        if speaking, !wasSpeaking {
            userCutIn = false
            echoTail = false
            echoLevel = 0
            loudTicks = 0
            actions.append(.closeGate)
        }
        if !speaking, wasSpeaking, !userCutIn {
            echoTail = true
        }
        wasSpeaking = speaking

        // The voice finished: wait out the last of the sound from the speakers, then listen again.
        if echoTail, now.timeIntervalSince(speechEndedAt) > 0.25 {
            echoTail = false
            actions.append(.openGate(replayingRecent: false))
        }

        guard speaking, !userCutIn, let started = playbackStartedAt else { return actions }
        let elapsed = now.timeIntervalSince(started)
        let threshold = max(echoLevel * 2.2, 0.006)

        if elapsed < 0.7 || level <= threshold {
            // Learning (or still just echo): follow the residue level, forgetting old peaks slowly.
            echoLevel = max(level, echoLevel * 0.985)
            loudTicks = 0
        } else {
            loudTicks += 1
            if loudTicks >= 3, allowInterrupt {
                userCutIn = true
                actions.append(.openGate(replayingRecent: true))
                actions.append(.userCutIn)
            }
        }
        return actions
    }
}
