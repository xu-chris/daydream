import AppKit
import SwiftUI

/// Daydream's settings window: a sidebar of sections on the left, the chosen one on the right.
struct SettingsView: View {
    let app: AppModel
    @State private var selection: Pane = .general

    enum Pane: String, CaseIterable, Identifiable {
        case general, voice, showing, assistants, about
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"
            case .voice: "Voice"
            case .showing: "Camera & Screen"
            case .assistants: "Assistants"
            case .about: "About"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape.fill"
            case .voice: "waveform"
            case .showing: "video.fill"
            case .assistants: "bubble.left.and.bubble.right.fill"
            case .about: "info"
            }
        }

        var tint: Color {
            switch self {
            case .general: Color(white: 0.52)
            case .voice: Color(red: 0.93, green: 0.33, blue: 0.47)
            case .showing: Color(red: 0.18, green: 0.52, blue: 0.96)
            case .assistants: Color(red: 0.25, green: 0.70, blue: 0.47)
            case .about: Color(white: 0.52)
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            // Built by hand rather than as a List: the reference look is a quiet grey pill behind
            // the chosen section, not the accent-coloured selection a sidebar list draws.
            VStack(spacing: 2) {
                ForEach(Pane.allCases.filter { $0 != .about }) { pane in
                    sidebarButton(pane)
                }
                Spacer(minLength: 12)
                // About sits at the foot of the sidebar, apart from the settings themselves.
                sidebarButton(.about)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 10)
            .frame(width: 220)
            .navigationSplitViewColumnWidth(min: 220, ideal: 220, max: 220)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch selection {
                case .general: GeneralSettings(app: app)
                case .voice: VoiceSettings(app: app)
                case .showing: ShowingSettings(app: app)
                case .assistants: AssistantSettings(app: app)
                case .about: AboutSettings(app: app)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Text(selection.title).font(.headline).padding(.leading, 6)
                }
                // A title, not a control: without this the toolbar gives it a button's glass backing.
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .frame(width: 800, height: 560)
        .onAppear { turnToRequestedPage() }
        .onChange(of: app.settingsPage) { turnToRequestedPage() }
    }

    private func turnToRequestedPage() {
        guard let page = app.settingsPage, Pane.allCases.indices.contains(page) else { return }
        selection = Pane.allCases[page]
        app.settingsPage = nil
    }

    private func sidebarButton(_ pane: Pane) -> some View {
        Button { selection = pane } label: {
            HStack(spacing: 10) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(
                        LinearGradient(colors: [pane.tint.opacity(0.82), pane.tint], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                Text(pane.title).font(.system(size: 14)).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(SidebarRowStyle(selected: selection == pane))
        .accessibilityAddTraits(selection == pane ? .isSelected : [])
    }
}

/// A sidebar row: a grey pill when chosen, and a fainter one the moment it is pressed.
private struct SidebarRowStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Concentric with the icon tile: 7 + 6 of padding.
            .background(.primary.opacity(selected ? 0.10 : (configuration.isPressed ? 0.06 : 0)),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
    }
}

// MARK: - About

private struct AboutSettings: View {
    let app: AppModel

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(nsImage: AppIcon.image)
                        .resizable()
                        .frame(width: 96, height: 96)
                        .accessibilityHidden(true)
                    Text("Daydream").font(.system(size: 26, weight: .semibold))
                    Text(version).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Text("Talk it through with your AI assistant.")
                        .font(.callout).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .listRowBackground(Color.clear)

            Section("Help") {
                if app.updates.canCheck {
                    link("arrow.down.circle", "Check for Updates") { app.updates.check() }
                }
                link("hand.wave", "Welcome") { app.showWelcome() }
                link("folder", "Call Transcripts") { reveal("Calls") }
                link("doc.text.magnifyingglass", "Diagnostics Log") { reveal("daydream.log") }
            }

            Section {
                Text("Speech is recognised on this Mac. What you say and show on a call goes to the voice and to the assistant you connected, and nowhere else. Transcripts are kept on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: {
                Text("Privacy")
            }
        }
        .formStyle(.grouped)
    }

    private func link(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(.secondary)
                Text(title)
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func reveal(_ name: String) {
        let folder = AppFolder.url
        let target = folder.appendingPathComponent(name)
        NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.fileExists(atPath: target.path) ? target : folder])
    }
}

// MARK: - General

private struct GeneralSettings: View {
    let app: AppModel
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchProblem: String?

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section {
                Picker("I speak", selection: $settings.language) {
                    Text("Deutsch").tag("de")
                    Text("English").tag("en")
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Speech is recognised on this Mac, in one language at a time. A call picks up the change when it next connects.")
            }

            Section("During a Call") {
                Toggle(isOn: $settings.allowInterrupt) {
                    explained("Let me interrupt", "The voice stops as soon as it hears you. Turn this off in a noisy room.")
                }
                Toggle(isOn: $settings.cueSounds) {
                    explained("Play small sounds", "A soft tone when your turn has been heard, and a tick when something you point at is captured. Ringing and the sounds for a call starting and ending always play.")
                }
            }

            Section {
                Picker("Clicking the menu bar icon", selection: $settings.menuOnPlainClick) {
                    Text("Asks whom to call").tag(false)
                    Text("Opens the menu").tag(true)
                }
            } footer: {
                Text(settings.menuOnPlainClick
                     ? "A right click (or Control-click) asks whom to call."
                     : "A right click (or Control-click) opens the menu. During a call, a click opens the island.")
            }

            Section("Daydream") {
                Toggle("Open Daydream at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { wanted in
                        launchProblem = LaunchAtLogin.set(wanted)
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                ))
                if let launchProblem {
                    Text(launchProblem).font(.callout).foregroundStyle(.red)
                }
                LabeledContent("Calls start in") {
                    HStack(spacing: 8) {
                        Text((settings.callFolder as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") { chooseFolder() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: app.settings.callFolder)
        panel.message = "The voice on a call you place yourself starts in this folder."
        if panel.runModal() == .OK, let url = panel.url {
            app.settings.callFolder = url.path
        }
    }
}

// MARK: - Voice

private struct VoiceSettings: View {
    let app: AppModel

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section {
                Toggle("Use my Mac's system voice", isOn: Binding(
                    get: { settings.systemVoice },
                    set: { settings.systemVoice = $0; app.call.voicesChanged() }
                ))
            } footer: {
                Text("The voice chosen in System Settings → Accessibility → Spoken Content — including Siri voices, which apps cannot select themselves.")
            }

            Section("Or Choose a Voice") {
                voicePicker("Deutsch", language: "de", selection: $settings.voiceDE)
                voicePicker("English", language: "en", selection: $settings.voiceEN)
            }

            Section {
                HStack {
                    Button("Play a Sample") { app.call.voicesChanged(preview: settings.language) }
                        .disabled(app.call.phase != .idle)
                    Spacer()
                    Button("Get Better Voices…") { VoiceGuide.present() }
                }
            } footer: {
                if VoiceGuide.voiceIsBasic(language: settings.language) {
                    Label("The voice in use is one of the small built-in ones. macOS offers far more natural voices as a free download.", systemImage: "exclamationmark.triangle")
                }
            }
        }
        .formStyle(.grouped)
    }

    private func voicePicker(_ title: String, language: String, selection: Binding<String>) -> some View {
        Picker(title, selection: Binding(
            get: { selection.wrappedValue },
            set: { selection.wrappedValue = $0; app.call.voicesChanged() }
        )) {
            Text("Automatic (best installed)").tag("")
            ForEach(AudioPipeline.voices(for: language), id: \.identifier) { voice in
                Text(AudioPipeline.label(for: voice)).tag(voice.identifier)
            }
        }
    }
}

// MARK: - Camera & Screen

private struct ShowingSettings: View {
    let app: AppModel
    @State private var permissions = Permissions()

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section("Camera") {
                Toggle("Turn the camera on when a call starts", isOn: Binding(
                    get: { settings.cameraEnabled }, set: { _ in app.call.toggleCamera() }
                ))
                Picker("Camera", selection: Binding(get: { settings.cameraID }, set: { app.call.selectCamera($0) })) {
                    Text("Automatic").tag("")
                    ForEach(app.call.cameraChoices, id: \.id) { camera in
                        Text(camera.name).tag(camera.id)
                    }
                }
                Toggle(isOn: $settings.preferDeskView) {
                    explained("Prefer Desk View", "Desk View looks straight down at the desk in front of your MacBook — made for sketches on paper.")
                }
            }

            Section("Screen") {
                Toggle(isOn: Binding(
                    get: { settings.shareScreen }, set: { _ in app.call.toggleScreenSharing(); permissions.refresh() }
                )) {
                    explained("Share my screen when I point", "When you say “here” or “hier” while using the mouse, one picture of the screen is taken with the cursor circled. Nothing is recorded continuously.")
                }
            }

            Section("Permissions") {
                PermissionRow(symbol: "mic", title: "Microphone", purpose: "To hear you during a call.",
                              state: permissions.microphone, required: true) { Task { await permissions.askForMicrophone() } }
                PermissionRow(symbol: "video", title: "Camera", purpose: "To see sketches and what you point at.",
                              state: permissions.camera) { Task { await permissions.askForCamera() } }
                PermissionRow(symbol: "rectangle.dashed", title: "Screen Recording", purpose: "To see what your cursor points at.",
                              state: permissions.screen) { permissions.askForScreen() }
            }
        }
        .formStyle(.grouped)
        .onAppear { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refresh() }
    }
}

// MARK: - Assistants

private struct AssistantSettings: View {
    let app: AppModel
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Address") {
                    Text(app.settings.mcpURL).textSelection(.enabled).foregroundStyle(.secondary)
                }
                if let error = app.serverError {
                    Label("The connection point could not be opened: \(error)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Connection Point")
            } footer: {
                Text("Any assistant that speaks MCP over HTTP can connect to this address. Its last part is a secret that lets an assistant in: only programs on this Mac that know it are answered, so don't share it.")
            }

            Section {
                ClientSetupList(setup: app.clients)
            } header: {
                Text("Quick Setup")
            } footer: {
                HStack {
                    Text("Daydream asks before it changes anything.")
                    Spacer()
                    Button(copied ? "Copied" : "Copy Command for Claude Code") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(app.claudeSetupCommand, forType: .string)
                        copied = true
                    }
                    .buttonStyle(.link)
                }
            }

            Section {
                let chats = app.call.reachableChats
                if chats.isEmpty {
                    Text("No chat is waiting for a call.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(chats) { chat in
                        Label(chat.title, systemImage: chat.waiting > 0 ? "phone.badge.waveform" : "ellipsis.bubble")
                    }
                }
            } header: {
                Text("Chats You Can Call")
            } footer: {
                Text("A chat can be called while it is waiting for you: tell it “wait for my call”, or pick “Wait for my call” where your assistant lists Daydream's prompts. When you choose Call, Daydream asks which waiting chat you mean. Without one, a call reaches the voice alone: good for thinking out loud, but nobody does the work.")
            }
        }
        .formStyle(.grouped)
    }
}

/// A setting's name with a line underneath saying what it does.
@MainActor
private func explained(_ title: String, _ detail: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
        Text(title)
        Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
