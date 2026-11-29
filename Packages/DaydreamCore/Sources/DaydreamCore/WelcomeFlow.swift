/// The first conversation with Daydream: what it asks for, in which order, and what it says.
///
/// The welcome is not a tour of pages but a short exchange in the island: Daydream says hello,
/// asks for what it needs one thing at a time, and moves on. A step
/// that is already taken care of (the microphone was allowed last time, an assistant is
/// connected) is skipped, so coming back to the welcome never asks twice.
public nonisolated enum WelcomeStep: Int, CaseIterable, Sendable {
    case hello, microphone, camera, assistant, ready
}

/// What is already in place when the welcome looks.
public nonisolated struct WelcomeState: Equatable, Sendable {
    public var microphoneAllowed: Bool
    public var cameraAllowed: Bool
    public var assistantConnected: Bool
    /// Steps the user chose to leave for later; they are passed over.
    public var skipped: Set<WelcomeStep>

    public init(microphoneAllowed: Bool = false, cameraAllowed: Bool = false, assistantConnected: Bool = false, skipped: Set<WelcomeStep> = []) {
        self.microphoneAllowed = microphoneAllowed
        self.cameraAllowed = cameraAllowed
        self.assistantConnected = assistantConnected
        self.skipped = skipped
    }

    /// Whether the step is already taken care of.
    public func isTicked(_ step: WelcomeStep) -> Bool {
        switch step {
        case .hello, .ready: false
        case .microphone: microphoneAllowed
        case .camera: cameraAllowed
        case .assistant: assistantConnected
        }
    }

    /// The step to show after `step`: the next one that still needs the user.
    public func next(after step: WelcomeStep) -> WelcomeStep {
        let later = WelcomeStep.allCases.filter { $0.rawValue > step.rawValue }
        return later.first { !isTicked($0) && !skipped.contains($0) } ?? .ready
    }
}

/// What Daydream says aloud during the welcome, in the user's language. Only at the two ends:
/// a voice that comments on every button would be the opposite of welcoming.
public nonisolated enum WelcomeVoice {
    public static func line(for step: WelcomeStep, language: CallLanguage) -> String? {
        switch (step, language) {
        case (.hello, .german): "Hallo. Schön, dass du da bist."
        case (.hello, .english): "Hello. Good to have you here."
        case (.ready, .german): "Das war's. Ruf mich an, wann immer du etwas durchsprechen willst."
        case (.ready, .english): "That's it. Call me whenever you want to talk something through."
        default: nil
        }
    }
}
