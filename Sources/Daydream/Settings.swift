import Foundation
import Observation
import os

extension Logger {
    /// Never log transcripts or images — only operational events.
    static let daydream = Logger(subsystem: "app.daydream.mac", category: "call")
}

/// User preferences, persisted in UserDefaults.
@MainActor @Observable
final class Settings {
    static let shared = Settings()

    @ObservationIgnored private let defaults = UserDefaults.standard

    /// "de" or "en" — the language the on-device transcriber listens for.
    var language: String { didSet { defaults.set(language, forKey: "language") } }
    var cameraEnabled: Bool { didSet { defaults.set(cameraEnabled, forKey: "cameraEnabled") } }
    /// Prefer the Desk View camera (top-down view of the desk in front of the MacBook).
    var preferDeskView: Bool { didSet { defaults.set(preferDeskView, forKey: "preferDeskView") } }
    /// Capture the screen (with the cursor circled) when the user says "here"/"hier" while using the mouse.
    var shareScreen: Bool { didSet { defaults.set(shareScreen, forKey: "shareScreen") } }
    /// Talking over Claude stops its speech.
    var allowInterrupt: Bool { didSet { defaults.set(allowInterrupt, forKey: "allowInterrupt") } }
    /// Folder the `claude` session is started in when the user places a call.
    var callFolder: String { didSet { defaults.set(callFolder, forKey: "callFolder") } }

    /// Voice identifiers chosen for Claude; empty means "pick the best installed one".
    var voiceDE: String { didSet { defaults.set(voiceDE, forKey: "voiceDE") } }
    var voiceEN: String { didSet { defaults.set(voiceEN, forKey: "voiceEN") } }


    /// Use the Mac's system voice (Spoken Content) when it is one apps can't pick directly, such as a Siri voice.
    var systemVoice: Bool { didSet { defaults.set(systemVoice, forKey: "systemVoice") } }

    /// Play the small tones during a call ("heard you", "captured"). Ringing and the sounds for
    /// a call beginning and ending are not affected.
    var cueSounds: Bool { didSet { defaults.set(cueSounds, forKey: "cueSounds") } }
    /// The welcome guide has been seen (or dismissed) once.
    var onboarded: Bool { didSet { defaults.set(onboarded, forKey: "onboarded") } }

    /// Which assistant speaks on a call: "auto" (whichever is installed, Claude first), "claude" or "codex".
    var voiceEngine: String { didSet { defaults.set(voiceEngine, forKey: "voiceEngine") } }

    /// `uniqueID` of the camera to use; empty means choose automatically.
    var cameraID: String { didSet { defaults.set(cameraID, forKey: "cameraID") } }

    let port: UInt16

    var mcpURL: String { "http://127.0.0.1:\(port)/mcp" }

    private init() {
        let systemIsGerman = Locale.current.language.languageCode?.identifier == "de"
        defaults.register(defaults: [
            "language": systemIsGerman ? "de" : "en",
            "cameraEnabled": true,
            "preferDeskView": true,
            "shareScreen": false,
            "allowInterrupt": true,
            "callFolder": NSHomeDirectory(),
            "port": 4747,
        ])
        language = defaults.string(forKey: "language") ?? "en"
        cameraEnabled = defaults.bool(forKey: "cameraEnabled")
        preferDeskView = defaults.bool(forKey: "preferDeskView")
        shareScreen = defaults.bool(forKey: "shareScreen")
        allowInterrupt = defaults.bool(forKey: "allowInterrupt")
        callFolder = defaults.string(forKey: "callFolder") ?? NSHomeDirectory()
        voiceDE = defaults.string(forKey: "voiceDE") ?? ""
        voiceEN = defaults.string(forKey: "voiceEN") ?? ""
        systemVoice = defaults.object(forKey: "systemVoice") as? Bool ?? true
        cameraID = defaults.string(forKey: "cameraID") ?? ""
        voiceEngine = defaults.string(forKey: "voiceEngine") ?? "auto"
        cueSounds = defaults.object(forKey: "cueSounds") as? Bool ?? true
        onboarded = defaults.bool(forKey: "onboarded")
        port = UInt16(clamping: defaults.integer(forKey: "port"))
    }
}
