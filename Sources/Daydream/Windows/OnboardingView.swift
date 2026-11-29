import AppKit
import SwiftUI

/// The welcome guide's window. Shown once on first launch, and again from Settings.
@MainActor
enum Onboarding {
    private static var window: NSWindow?

    private static var closing: (any NSObjectProtocol)?

    static func show(app: AppModel, page: Int = 0) {
        if page != 0 { close() }
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Welcome to Daydream"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: OnboardingView(app: app, page: page) { close() })
            window.center()
            self.window = window
            // Closed with the red button counts as seen, like the button at the end does; and the
            // next time the guide opens it starts from the beginning.
            closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated {
                    app.settings.onboarded = true
                    self.window = nil
                }
            }
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The guide as an image, for checking it while building it.
    static func snapshot() -> Data? { window.flatMap(WindowSnapshot.jpeg) }

    static func close() {
        window?.close()
        window = nil
    }
}

struct OnboardingView: View {
    let app: AppModel
    var done: () -> Void

    init(app: AppModel, page: Int = 0, done: @escaping () -> Void) {
        self.app = app
        self.done = done
        _page = State(initialValue: page)
    }

    @State private var page: Int
    @State private var permissions = Permissions()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let pages = 5

    var body: some View {
        VStack(spacing: 0) {
            hero
            // Each page is a calm column of text; only this part changes between pages.
            Group {
                switch page {
                case 0: welcome
                case 1: access
                case 2: voice
                case 3: assistant
                default: ready
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 44)
            .padding(.top, 26)
            .id(page)
            .transition(reduceMotion ? .opacity : .asymmetric(
                insertion: .opacity.combined(with: .offset(x: 16)),
                removal: .opacity.combined(with: .offset(x: -16))
            ))

            footer
        }
        .frame(width: 560, height: 640)
        .background(.background)
        .onAppear { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refresh() }
    }

    // MARK: The island, as a picture of what a call looks like

    private var hero: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.20), Color(red: 0.22, green: 0.20, blue: 0.36)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 10) {
                MiniIsland(stage: page)
                if page != 1 {
                    VStack(spacing: 5) {
                        MiniBubble(text: heroLines.you, mine: true)
                        MiniBubble(text: heroLines.them, mine: false)
                    }
                    .transition(.opacity)
                    .id(page)
                }
            }
        }
        .frame(height: 168)
        .clipped()
        .animation(.easeOut(duration: 0.25), value: page)
        .accessibilityHidden(true)
    }

    private var heroLines: (you: String, them: String) {
        switch page {
        case 0: ("The button should sit here, next to the title.", "Moving it now — one moment.")
        case 2: ("Kannst du das auch auf Deutsch?", "Klar. Womit fangen wir an?")
        case 3: ("Wait for my call.", "I'm listening.")
        default: ("Let's talk it through.", "I'm here. What are we building?")
        }
    }

    // MARK: Pages

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            title("Talk it through.", "Daydream puts you on a call with your coding assistant. It lives around the notch while you talk, and gets out of the way when you don't.")
            point("waveform", "Just speak", "German or English. Your words are recognised on this Mac, and you can interrupt at any time.")
            point("hand.point.up.left", "Show what you mean", "Hold a sketch under the camera or point at the screen and say “here”. It sees what you are pointing at.")
            point("hammer", "It builds while you talk", "Your assistant follows the call live and works in the background — no hanging up to wait for results.")
        }
    }

    private var access: some View {
        VStack(alignment: .leading, spacing: 18) {
            title("What Daydream may use", "Only the microphone is needed. The other two make showing things possible; you can allow them later in Settings.")
            VStack(spacing: 14) {
                PermissionRow(symbol: "mic", title: "Microphone", purpose: "To hear you during a call. Speech is turned into text on this Mac.",
                              state: permissions.microphone, required: true) { Task { await permissions.askForMicrophone() } }
                Divider()
                PermissionRow(symbol: "video", title: "Camera", purpose: "To see sketches on your desk and what you point at.",
                              state: permissions.camera) { Task { await permissions.askForCamera() } }
                Divider()
                PermissionRow(symbol: "rectangle.dashed", title: "Screen Recording", purpose: "One picture of the screen when you say “here” while using the mouse. Nothing is recorded continuously.",
                              state: permissions.screen) { permissions.askForScreen() }
            }
            .padding(16)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var voice: some View {
        @Bindable var settings = app.settings
        return VStack(alignment: .leading, spacing: 18) {
            title("Your language, its voice", "Choose the language you will speak. The assistant answers in it, with the voice your Mac uses for reading aloud.")
            Picker("I speak", selection: $settings.language) {
                Text("Deutsch").tag("de")
                Text("English").tag("en")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack(spacing: 12) {
                Button("Play a Sample") { app.call.voicesChanged(preview: settings.language) }
                    .disabled(app.call.phase != .idle)
                if VoiceGuide.voiceIsBasic(language: settings.language) {
                    Button("Get a Better Voice…") { VoiceGuide.present() }
                }
            }
            Text(VoiceGuide.voiceIsBasic(language: settings.language)
                 ? "The voice installed for this language is one of the small built-in ones. macOS offers far more natural voices, Siri's among them, as a free download."
                 : "You can pick a different voice at any time in Settings → Voice.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var assistant: some View {
        VStack(alignment: .leading, spacing: 18) {
            title("Bring your assistant", "Daydream's voice can talk on its own. To have things built while you talk, connect the assistant you code with.")
            step(1, "Connect it once") {
                VStack(alignment: .leading, spacing: 8) {
                    ClientSetupList(setup: app.clients, compact: true)
                        .padding(12)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if ClaudeCLI.find() == nil, CodexCLI.find() == nil {
                        Label("Neither Claude Code nor Codex is installed on this Mac yet. Daydream's voice needs one of them.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
            }
            step(2, "Tell a chat to wait for you") {
                Text("In the chat you want to talk to, say “wait for my call” — in Claude Code, the command /mcp__daydream__wait_for_call does the same. When you then choose Call, Daydream asks which waiting chat you mean. A chat can also ring you itself when it has a question.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 18) {
            title("You're set.", "Daydream waits in the menu bar. Click the moon to call, or let your assistant call you.")
            point("moon.stars", "In the menu bar", "Call, switch the camera, and open Settings from there.")
            point("rectangle.topthird.inset.filled", "Around the notch", "During a call: mute and hang up at the edge, click to open the rest.")
            point("phone.down", "It stays until you leave", "The call stays open while your assistant works. Say goodbye, or hang up, when you're done.")
            if permissions.microphone != .granted {
                Label("The microphone isn't allowed yet — a call can't start without it.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if page > 0 {
                Button("Back") { go(to: page - 1) }
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<pages, id: \.self) { index in
                    Circle()
                        .fill(index == page ? Color.primary : Color.secondary.opacity(0.35))
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityLabel("Page \(page + 1) of \(pages)")
            Spacer()
            if page < pages - 1 {
                Button("Continue") { go(to: page + 1) }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Try a Call") {
                    finish()
                    app.call.dial()
                }
                .disabled(permissions.microphone == .denied)
                Button("Done") { finish() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private func go(to target: Int) {
        if reduceMotion { page = target } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 1)) { page = target }
        }
    }

    private func finish() {
        app.settings.onboarded = true
        done()
    }

    // MARK: Pieces

    private func title(_ headline: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(headline).font(.system(size: 28, weight: .bold)).tracking(-0.4)
            Text(body).font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 28, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(_ number: Int, _ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold))
                .frame(width: 24, height: 24)
                .background(.tint.opacity(0.18), in: Circle())
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.body.weight(.semibold))
                content()
            }
        }
    }
}

/// A small, living picture of Daydream's island for the top of the guide.
private struct MiniIsland: View {
    /// Which page it illustrates; the bars behave differently on each.
    var stage: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(Color(red: 0.93, green: 0.27, blue: 0.24)).frame(width: 6, height: 6)
                Text("0:42").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                    HStack(spacing: 2.5) {
                        ForEach(0..<4, id: \.self) { index in
                            Capsule().fill(.white.opacity(0.95))
                                .frame(width: 3, height: height(index, at: context.date.timeIntervalSinceReferenceDate))
                        }
                    }
                    .frame(height: 16)
                }
            }
            .frame(width: 96, alignment: .leading)
            // The camera housing.
            Color.clear.frame(width: 110)
            HStack(spacing: 4) {
                glyph("mic.fill", fill: .white.opacity(0.14))
                glyph("phone.down.fill", fill: Color(red: 0.93, green: 0.27, blue: 0.24))
            }
            .frame(width: 96, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    private func glyph(_ symbol: String, fill: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 22)
            .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func height(_ index: Int, at time: TimeInterval) -> CGFloat {
        guard !reduceMotion else { return [6, 11, 9, 5][index] }
        // The same calm wave the real island shows while the assistant is thinking.
        return 4 + 9 * CGFloat(max(0, sin(time * (stage == 3 ? 3.5 : 5.5) - Double(index) * 1.1)))
    }
}

private struct MiniBubble: View {
    var text: String
    var mine: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(mine ? Theme.mine : Theme.theirs, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
    }
}
