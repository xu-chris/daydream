import AppKit
import DaydreamCore
@preconcurrency import AVFoundation
import Observation
import SwiftUI

/// Daydream starts in one of two ways: as the menu bar app, or — when an assistant runs it with
/// `mcp` — as a go-between that speaks to the app already running (see `StdioBridge`).
@main
enum Launcher {
    static func main() {
        if CommandLine.arguments.dropFirst().first == StdioBridge.argument {
            // Writing to an assistant that has gone away must not kill the process mid-message.
            signal(SIGPIPE, SIG_IGN)
            Task {
                await StdioBridge.run()
                exit(0)
            }
            dispatchMain()
        }
        // An AppKit app at heart: its menu bar item answers the two mouse buttons differently,
        // which SwiftUI's menu bar scene can't do.
        MainActor.assumeIsolated {
            let application = NSApplication.shared
            let delegate = AppDelegate()
            application.delegate = delegate
            application.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) { application.run() }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // AppKit hands out a placeholder for this icon format (in alerts, and as the app's own icon
        // image); the icon file in the bundle is the real one.
        NSApp.applicationIconImage = AppIcon.image
        // Writing to the voice session's pipe after that process has died would otherwise
        // terminate Daydream (SIGPIPE). Ignored, the write fails with an error we can handle.
        signal(SIGPIPE, SIG_IGN)
        Diagnostics.watchForHangs()
        BackgroundPointer.allow()
        statusItem = StatusItemController(app: AppModel.shared)
        Installer.offerIfNeeded()
        // Once the menu bar has settled, and unless a call was picked straight back up.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            self?.statusItem?.announce()
        }
    }

    /// Opened again while already running: there is no window to bring forward, so say where it is.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        statusItem?.announce()
        return false
    }
}

/// Walks the user to the better voices macOS offers as a free download.
@MainActor
enum VoiceGuide {
    /// True when the best installed voice for the language is one of the small built-in ones.
    static func voiceIsBasic(language: String) -> Bool {
        if Settings.shared.systemVoice, SystemVoice.isOnlyReachableHere(language: language) { return false }
        return AudioPipeline.voices(for: language).first.map { $0.quality == .default } ?? true
    }

    static func present() {
        let alert = NSAlert()
        alert.icon = AppIcon.image
        alert.messageText = String(localized: "Get a better voice for your calls")
        alert.informativeText = String(localized: """
        macOS includes far more natural voices as a free download. Daydream uses the best one installed, automatically.

        1. Open System Settings → Accessibility → Spoken Content.
        2. Click the System Voice menu and choose Manage Voices…
        3. Under German and English, download a voice marked Premium (or Enhanced) — for example Anna or Petra for German, Ava or Zoe for English.

        Or choose a Siri voice as the System Voice there. Daydream then speaks with it.
        """)
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Later"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Shown once, after the first call that had to use a basic voice.
    static func suggestOnce(language: String) {
        let key = "voiceGuideSuggested"
        guard voiceIsBasic(language: language), !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        present()
    }
}

/// Owns the long-lived pieces: call state, notch window, MCP server.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let settings = Settings.shared
    let call: CallManager
    private(set) var serverError: String?
    /// One-click connections to the coding assistants on this Mac.
    let clients: ClientSetup
    /// Finds new versions of Daydream and installs them (see `Updates`).
    let updates = Updates()
    /// A page of Settings to turn to (its position in the sidebar), for looking at a page from outside.
    var settingsPage: Int?

    func showSettings() {
        SettingsWindow.show(app: self)
    }

    /// The first conversation with Daydream, in the island: on first launch, and again on request.
    func showWelcome(at step: WelcomeStep = .hello) {
        notch.startWelcome(at: step, settings: settings, clients: clients)
    }

    var isWelcoming: Bool { notch.isWelcoming }

    /// During a call: opens the island, or folds it away.
    func toggleIsland() { notch.toggleExpanded() }

    @ObservationIgnored private let notch: NotchController
    @ObservationIgnored private var server: MCPServer?

    private init() {
        call = CallManager(settings: settings)
        clients = ClientSetup(url: settings.mcpURL)
        notch = NotchController(call: call, settings: settings, clients: clients)

        let router = MCPRouter(call: call) { [notch] window, open, page in
            switch window {
            case "welcome":
                AppModel.shared.showWelcome(at: WelcomeStep(rawValue: page ?? 0) ?? .hello)
                try? await Task.sleep(for: .milliseconds(900))
                return await notch.snapshot(open: nil)
            case "ready":
                return ReadyBubble.visible.flatMap(WindowSnapshot.jpeg)
            case "update":
                // What the island would say about a new version, for looking at it while building.
                notch.offerUpdate("9.9") {}
                try? await Task.sleep(for: .milliseconds(800))
                let picture = await notch.snapshot(open: nil)
                notch.offerUpdate(nil) {}
                return picture
            case "chooser":
                AppModel.shared.call.askWhomToCall()
                try? await Task.sleep(for: .milliseconds(700))
                return await notch.snapshot(open: nil)
            case "settings":
                AppModel.shared.settingsPage = page
                AppModel.shared.showSettings()
                try? await Task.sleep(for: .milliseconds(800))
                // A sheet open on the window (About) is what is in front.
                let window = SettingsWindow.window
                return (window?.attachedSheet ?? window).flatMap(WindowSnapshot.jpeg)
            default:
                return await notch.snapshot(open: open)
            }
        }
        do {
            let server = try MCPServer(port: settings.port, token: ServerToken.current) { body, session in await router.handle(body, session: session) }
            server.start { message in
                Task { @MainActor in AppModel.shared.serverError = message }
            }
            self.server = server
        } catch {
            serverError = error.localizedDescription
        }
        watchForCallEnd(wasActive: false)
        updates.changed = { [notch, updates] version in
            notch.offerUpdate(version) { updates.install() }
        }
        updates.start()
        // Restarted mid-call (typically by an agent rebuilding Daydream): pick the call back up.
        call.resumeIfInterrupted()
        // The first launch starts with the welcome guide — unless a call is being picked back up.
        if !settings.onboarded, call.phase == .idle {
            Task { self.showWelcome() }
        }
    }

    private func watchForCallEnd(wasActive: Bool) {
        withObservationTracking {
            _ = call.phase
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let active = self.call.phase == .active
                if wasActive, self.call.phase == .idle {
                    try? await Task.sleep(for: .seconds(1.5))
                    // Not over a call that began in the meantime: the suggestion is a modal alert.
                    if self.call.phase == .idle { VoiceGuide.suggestOnce(language: self.settings.language) }
                }
                self.watchForCallEnd(wasActive: active || (wasActive && self.call.phase != .idle))
            }
        }
    }

    var claudeSetupCommand: String {
        "claude mcp add --transport http --scope user daydream \(settings.mcpURL)"
    }
}

struct MenuContent: View {
    let app: AppModel

    var body: some View {
        @Bindable var settings = app.settings
        let call = app.call

        if call.phase == .idle {
            // One chat waiting: it is called. Otherwise the island asks whom to call.
            let chats = call.reachableChats
            if chats.count == 1, let only = chats.first {
                Button("Call \(only.title)") { call.startCall() }
                    .keyboardShortcut("d")
            } else {
                Button("Call…") { call.startCall() }
                    .keyboardShortcut("d")
            }
        } else if call.phase == .choosing {
            Button("Don't Call") { call.cancelChoosing() }
        } else {
            Button(call.phase == .active ? "Hang Up" : "Cancel Call") { call.hangUp() }
        }

        Divider()

        // The two things worth switching without opening anything; the rest lives in Settings.
        Toggle("Camera", isOn: Binding(get: { settings.cameraEnabled }, set: { _ in call.toggleCamera() }))
        Toggle("Share Screen When Pointing", isOn: Binding(get: { settings.shareScreen }, set: { _ in call.toggleScreenSharing() }))
        if call.phase == .active {
            Button("Microphone Mode…") {
                // The system's own picker (Standard / Voice Isolation / Wide Spectrum); available while the mic is in use.
                AVCaptureDevice.showSystemUserInterface(.microphoneModes)
            }
        }
        if let error = app.serverError {
            Divider()
            Text("Assistants can't connect: \(error)")
        }

        Divider()

        if app.updates.canCheck {
            Button("Check for Updates…") { app.updates.check() }
        }
        Button("Settings…") { app.showSettings() }
        .keyboardShortcut(",")
        Button("Welcome…") { app.showWelcome() }

        Divider()

        Button("Quit Daydream") {
            app.call.forgetCallOnQuit()
            NSApp.terminate(nil)
        }
            .keyboardShortcut("q")
    }
}
