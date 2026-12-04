import AppKit
import SwiftUI

/// Daydream's settings window: a sidebar of sections on the left, the chosen one on the right,
/// and the app itself at the foot of the sidebar, which opens what there is to know about it.
struct SettingsView: View {
    let app: AppModel
    @State private var selection: Pane = .general
    @State private var showsAbout = false

    enum Pane: String, CaseIterable, Identifiable {
        case general, voice, showing, assistants
        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .general: "General"
            case .voice: "Voice"
            case .showing: "Camera & Screen"
            case .assistants: "Assistants"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape.fill"
            case .voice: "waveform"
            case .showing: "video.fill"
            case .assistants: "bubble.left.and.bubble.right.fill"
            }
        }

        var tint: Color {
            switch self {
            case .general: Color(white: 0.52)
            case .voice: Color(red: 0.93, green: 0.33, blue: 0.47)
            case .showing: Color(red: 0.18, green: 0.52, blue: 0.96)
            case .assistants: Color(red: 0.25, green: 0.70, blue: 0.47)
            }
        }

        /// The sidebar's groups: how Daydream behaves, then who it talks to.
        static let groups: [[Pane]] = [[.general, .voice, .showing], [.assistants]]
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 2) {
                ForEach(Pane.groups.indices, id: \.self) { index in
                    if index > 0 { Spacer().frame(height: 14) }
                    ForEach(Pane.groups[index]) { pane in sidebarButton(pane) }
                }
                Spacer(minLength: 12)
                aboutButton
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .frame(width: 220)
            .navigationSplitViewColumnWidth(min: 220, ideal: 220, max: 220)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            switch selection {
            case .general: GeneralSettings(app: app)
            case .voice: VoiceSettings(app: app)
            case .showing: ShowingSettings(app: app)
            case .assistants: AssistantSettings(app: app)
            }
        }
        .frame(width: 800, height: 600)
        .sheet(isPresented: $showsAbout) { AboutSheet(app: app) }
        .onAppear { turnToRequestedPage() }
        .onChange(of: app.settingsPage) { turnToRequestedPage() }
    }

    /// A page asked for from outside: a pane by its number, or one past the last for About.
    private func turnToRequestedPage() {
        guard let page = app.settingsPage else { return }
        app.settingsPage = nil
        if Pane.allCases.indices.contains(page) {
            selection = Pane.allCases[page]
        } else if page == Pane.allCases.count {
            showsAbout = true
        }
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

    /// The app at the foot of the sidebar: its icon and version, and a way to more about it.
    private var aboutButton: some View {
        Button { showsAbout = true } label: {
            VStack(spacing: 6) {
                Image(nsImage: AppIcon.image)
                    .resizable()
                    .frame(width: 40, height: 40)
                HStack(spacing: 4) {
                    Text(verbatim: "Daydream")
                    Text(AppVersion.short).foregroundStyle(.secondary)
                }
                .font(.system(size: 12, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressDim())
        .accessibilityLabel("About Daydream \(AppVersion.short)")
    }
}

/// A sidebar row: the accent colour behind the chosen section while the window is in front, a
/// grey one while it isn't, and a faint wash the moment a row is pressed.
private struct SidebarRowStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.appearsActive) private var appearsActive

    func makeBody(configuration: Configuration) -> some View {
        let highlighted = selected && appearsActive
        configuration.label
            .foregroundStyle(highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Concentric with the icon tile: 7 + 6 of padding.
            .background(fill(pressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
    }

    private func fill(pressed: Bool) -> AnyShapeStyle {
        if selected {
            return appearsActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.10))
        }
        return AnyShapeStyle(.primary.opacity(pressed ? 0.06 : 0))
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
            PaneHeader(title: "General", summary: "How Daydream listens to you, and how it starts.")

            Section {
                SettingRow(symbol: "character.bubble", title: "I speak", detail: "Recognised on this Mac, one language at a time.",
                           info: "A call that is already on picks up the change when it next connects.") {
                    Picker("I speak", selection: $settings.language) {
                        // Each language by its own name, whichever language the window is in.
                        Text(verbatim: "Deutsch").tag("de")
                        Text(verbatim: "English").tag("en")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            Section {
                SettingToggle(symbol: "hand.raised", title: "Let me interrupt", detail: "The voice stops as soon as it hears you.",
                              info: "Turn this off in a noisy room, where other voices would cut it off.", isOn: $settings.allowInterrupt)
                SettingToggle(symbol: "speaker.wave.2", title: "Play small sounds", detail: "When your turn is heard, and while the chat works.",
                              info: "A tap when your turn has been handed over, a soft snap now and then while the chat works, and a tick when something you point at is captured. Ringing and the sounds for a call starting and ending always play.",
                              isOn: $settings.cueSounds)
            }

            Section {
                SettingRow(symbol: "menubar.rectangle", title: "Clicking the menu bar icon",
                           detail: settings.menuOnPlainClick
                               ? "A right click asks whom to call."
                               : "A right click opens the menu. During a call, a click opens the island.") {
                    Picker("Clicking the menu bar icon", selection: $settings.menuOnPlainClick) {
                        Text("Asks whom to call").tag(false)
                        Text("Opens the menu").tag(true)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            Section {
                SettingRow(symbol: "power", title: "Open at login", detail: launchProblem.map { .verbatim($0) }, detailTint: .red) {
                    Toggle("Open at login", isOn: Binding(
                        get: { launchAtLogin },
                        set: { wanted in
                            launchProblem = LaunchAtLogin.set(wanted)
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Voice

private struct VoiceSettings: View {
    let app: AppModel

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            PaneHeader(title: "Voice", summary: "The voice that reads out what the chat writes back.")

            Section {
                SettingToggle(symbol: "person.wave.2", title: "Use my Mac's system voice",
                              detail: "The one chosen for Spoken Content, Siri voices included.",
                              info: "System Settings → Accessibility → Spoken Content. Apps can't pick Siri voices by name, so Daydream asks for this one instead.",
                              isOn: Binding(
                                  get: { settings.systemVoice },
                                  set: { settings.systemVoice = $0; app.call.voicesChanged() }
                              ))
            }

            Section {
                voicePicker("German voice", language: "de", selection: $settings.voiceDE)
                voicePicker("English voice", language: "en", selection: $settings.voiceEN)
            } footer: {
                Text("A voice picked here is used for its language instead of the system voice.")
            }

            Section {
                SettingRow(symbol: "play.circle", title: "Hear it", detail: "A sentence in the language you speak.") {
                    Button("Play Sample") { app.call.voicesChanged(preview: settings.language) }
                        .disabled(app.call.phase != .idle)
                }
                let basic = VoiceGuide.voiceIsBasic(language: settings.language)
                SettingRow(symbol: "arrow.down.circle", title: "More natural voices",
                           detail: basic
                               ? "The voice in use is one of the small built-in ones."
                               : "Free to download in System Settings.",
                           detailTint: basic ? .orange : nil) {
                    Button("Get Voices…") { VoiceGuide.present() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func voicePicker(_ title: LocalizedStringKey, language: String, selection: Binding<String>) -> some View {
        SettingRow(symbol: "text.bubble", title: title) {
            Picker(title, selection: Binding(
                get: { selection.wrappedValue },
                set: { selection.wrappedValue = $0; app.call.voicesChanged() }
            )) {
                Text("Automatic").tag("")
                ForEach(AudioPipeline.voices(for: language), id: \.identifier) { voice in
                    Text(AudioPipeline.label(for: voice)).tag(voice.identifier)
                }
            }
            .labelsHidden()
            .fixedSize()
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
            PaneHeader(title: "Camera & Screen", summary: "What Daydream may see when you point at something.")

            Section {
                SettingToggle(symbol: "video", title: "Camera on when a call starts", isOn: Binding(
                    get: { settings.cameraEnabled }, set: { _ in app.call.toggleCamera() }
                ))
                SettingRow(symbol: "web.camera", title: "Camera") {
                    Picker("Camera", selection: Binding(get: { settings.cameraID }, set: { app.call.selectCamera($0) })) {
                        Text("Automatic").tag("")
                        ForEach(app.call.cameraChoices, id: \.id) { camera in
                            Text(camera.name).tag(camera.id)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingToggle(symbol: "pencil.and.scribble", title: "Prefer Desk View",
                              detail: "Looks straight down at the desk in front of your MacBook, for sketches on paper.",
                              isOn: $settings.preferDeskView)
            }

            Section {
                SettingToggle(symbol: "cursorarrow.rays", title: "Share my screen when I point",
                              detail: "One picture when you say “here” while using the mouse.",
                              info: "When you say “here” or “hier” while using the mouse, one picture of the screen is taken, with the cursor circled. Nothing is recorded continuously.",
                              isOn: Binding(
                                  get: { settings.shareScreen }, set: { _ in app.call.toggleScreenSharing(); permissions.refresh() }
                              ))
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
    @State private var copied: Copied?

    private enum Copied { case address, command }

    var body: some View {
        Form {
            PaneHeader(title: "Assistants", summary: "The assistants you can call, and how they reach Daydream.")

            Section {
                ClientSetupList(setup: app.clients)
            } header: {
                Text("Quick Setup")
            } footer: {
                HStack {
                    Text("Daydream asks before it changes anything.")
                    Spacer()
                    Button(copied == .command ? "Copied" : "Copy Command for Claude Code") {
                        copy(app.claudeSetupCommand, as: .command)
                    }
                    .buttonStyle(.link)
                }
            }

            Section {
                let chats = app.call.reachableChats
                if chats.isEmpty {
                    SettingLabel(symbol: "phone.badge.waveform", title: "No chat is waiting for a call",
                                 detail: "Tell a chat “wait for my call”, or pick “Wait for my call” where your assistant lists Daydream's prompts.")
                } else {
                    ForEach(chats) { chat in
                        SettingLabel(symbol: chat.waiting > 0 ? "phone.badge.waveform" : "ellipsis.bubble", title: .verbatim(chat.title),
                                     detail: chat.waiting > 0 ? "Waiting for your call" : nil)
                    }
                }
            } header: {
                Text("Chats You Can Call")
            } footer: {
                Text("When you choose Call, Daydream asks which waiting chat you mean. That chat is who answers: what it writes is read out to you as it wrote it.")
            }

            Section {
                SettingRow(symbol: "link", title: "Connection point",
                           info: "Any assistant that speaks MCP over HTTP can connect to this address. Its last part is a secret that lets an assistant in: only programs on this Mac that know it are answered, so don't share it.") {
                    Button(copied == .address ? "Copied" : "Copy Address") { copy(app.settings.mcpURL, as: .address) }
                }
                Text(app.settings.mcpURL)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let error = app.serverError {
                    SettingLabel(symbol: "exclamationmark.triangle", title: "The connection point could not be opened",
                                 detail: .verbatim(error), detailTint: .red)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func copy(_ text: String, as what: Copied) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = what
    }
}
