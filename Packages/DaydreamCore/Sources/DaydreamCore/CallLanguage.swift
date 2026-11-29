public nonisolated enum CallLanguage: String, Sendable, CaseIterable {
    case german = "de"
    case english = "en"

    public var localeIdentifier: String {
        switch self {
        case .german: "de-DE"
        case .english: "en-US"
        }
    }

    /// Restores a persisted value; anything unknown or missing falls back to English.
    public init(storedValue: String?) {
        self = storedValue.flatMap(CallLanguage.init(rawValue:)) ?? .english
    }
}
