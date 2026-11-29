import Testing
@testable import DaydreamCore

@Suite("CallLanguage")
struct CallLanguageTests {
    @Test(arguments: [
        (CallLanguage.german, "de", "de-DE"),
        (CallLanguage.english, "en", "en-US"),
    ])
    func `raw values and locale identifiers`(language: CallLanguage, raw: String, locale: String) {
        #expect(language.rawValue == raw)
        #expect(language.localeIdentifier == locale)
    }

    @Test(arguments: [
        (String?.some("de"), CallLanguage.german),
        ("en", .english),
        (nil, .english),
        ("", .english),
        ("fr", .english),
        ("DE", .english),
    ])
    func `stored value restores with English fallback`(stored: String?, expected: CallLanguage) {
        #expect(CallLanguage(storedValue: stored) == expected)
    }

    @Test func `all cases are covered`() {
        #expect(Set(CallLanguage.allCases) == [.german, .english])
    }
}
