import Foundation

/// The user's side of turn-taking: collecting recognised text and deciding when a turn is over.
///
/// Time is always injected; nothing here reads the clock.
public nonisolated struct TurnTaker: Sendable {
    public enum Event: Equatable, Sendable {
        /// The recognised words changed (the user is talking).
        case userSpoke
        /// A new pointing word ("here", "hier", …) was recognised; `occurrence` is the running count in this turn.
        case pointingWord(occurrence: Int)
        /// Ask the recogniser to commit pending text now.
        case requestFinalize
        /// The turn is over. `forced` is the "never committed within 5 s" path.
        case turnCompleted(text: String, forced: Bool)
    }

    /// Pause after a finished sentence before it is handed to the voice.
    public var endOfTurnSilence: TimeInterval = 0.7
    /// Pause allowed when the user stopped mid-sentence.
    public var unfinishedSilence: TimeInterval = 1.7

    private var finalized = ""
    private var volatile = ""
    private var lastWords = ""
    private var finalizeRequested = false
    private var ignoreUntilFinal = false
    private var lastChange = Date.distantPast
    private var turnStartedAt = Date.distantPast
    private var pointingWordsSeen = 0
    /// Quietest recent microphone level: the room.
    public private(set) var noiseFloor: Float = 0.002
    /// When the microphone last carried voice (while the assistant was not speaking).
    public private(set) var lastVoiceAt = Date.distantPast

    public init() {}

    /// Everything recognised so far in this turn, trimmed.
    public var currentText: String {
        (finalized + volatile).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The user has said at least one word in the current turn.
    public var isMidTurn: Bool { !lastWords.isEmpty }

    /// Recogniser output.
    public mutating func heard(_ text: String, isFinal: Bool, now: Date) -> [Event] {
        // The tail of a turn that was handed over before the model committed it.
        if ignoreUntilFinal {
            if isFinal { ignoreUntilFinal = false }
            return []
        }

        if isFinal {
            let needsSpace = !finalized.isEmpty && finalized.last?.isWhitespace == false && text.first?.isWhitespace == false
            finalized += (needsSpace ? " " : "") + text
            volatile = ""
        } else {
            volatile = text
        }

        let current = currentText
        let words = Deixis.tokens(current).joined(separator: " ")
        guard !words.isEmpty else { return [] }

        var events: [Event] = []
        // Only new words count as the user still talking, not punctuation settling in.
        if words != lastWords {
            if lastWords.isEmpty { turnStartedAt = now }
            lastWords = words
            lastChange = now
            finalizeRequested = false
            events.append(.userSpoke)
        }

        let pointingWords = Deixis.count(in: current)
        if pointingWords > pointingWordsSeen {
            pointingWordsSeen = pointingWords
            events.append(.pointingWord(occurrence: pointingWords))
        }
        return events
    }

    /// The recognised text was the assistant's own echo. Mirrors the snapshot, where the
    /// ignore-until-final check comes before the echo check.
    public mutating func discardEcho(isFinal: Bool) {
        if ignoreUntilFinal {
            if isFinal { ignoreUntilFinal = false }
            return
        }
        if !isFinal { volatile = "" }
    }

    /// Microphone loudness while the assistant is not speaking.
    public mutating func observeMicrophone(rms: Float, now: Date) {
        let isVoice = rms > max(noiseFloor * 3, 0.004)
        if isVoice {
            // Speech must not teach the floor what "quiet" is: left to rise during a long
            // uninterrupted sentence, it would end up above the voice and stop hearing it.
            lastVoiceAt = now
        } else {
            noiseFloor = rms < noiseFloor ? max(rms, 0.0003) : min(noiseFloor * 1.01, 0.02)
        }
    }

    /// The user cut in over the assistant.
    public mutating func noteVoice(now: Date) {
        lastVoiceAt = now
    }

    /// End-of-turn logic. Call only while the assistant is not speaking.
    public mutating func tick(now: Date) -> [Event] {
        guard !lastWords.isEmpty else { return [] }
        let sinceWords = now.timeIntervalSince(lastChange)
        let sinceVoice = now.timeIntervalSince(lastVoiceAt)
        // Trust the microphone when it noticed this turn at all, and stop trusting it when it
        // claims sound long after the words stopped coming (a noisy room).
        let micIsCredible = lastVoiceAt > turnStartedAt.addingTimeInterval(-3) && sinceWords < 2.5
        let quiet = micIsCredible ? sinceVoice : sinceWords
        let pending = !volatile.trimmingCharacters(in: .whitespaces).isEmpty

        var events: [Event] = []
        if pending, quiet > (micIsCredible ? 0.35 : 0.6), !finalizeRequested {
            finalizeRequested = true
            events.append(.requestFinalize)
        }
        // A finished sentence is handed over after a short pause; trailing off mid-thought
        // gets longer, so thinking aloud isn't cut into fragments.
        let patience = Deixis.looksFinished(currentText) ? endOfTurnSilence : unfinishedSilence
        if quiet > patience, !pending {
            events.append(.turnCompleted(text: currentText, forced: false))
            reset()
        } else if sinceWords > 5 {
            // The model never committed; hand over what we have and skip its late echo.
            events.append(.turnCompleted(text: currentText, forced: true))
            reset()
            ignoreUntilFinal = true
        }
        return events
    }

    /// Starts a fresh turn. Microphone statistics are kept.
    public mutating func reset() {
        finalized = ""
        volatile = ""
        lastWords = ""
        finalizeRequested = false
        ignoreUntilFinal = false
        pointingWordsSeen = 0
    }
}
