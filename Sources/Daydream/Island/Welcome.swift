import DaydreamCore
import SwiftUI

/// The first conversation with Daydream, held in the island (see `WelcomeStep`).
@MainActor @Observable
final class Welcome {
    private(set) var step: WelcomeStep
    let permissions = Permissions()
    let clients: ClientSetup
    private let call: CallManager
    private let settings: Settings
    private var skipped: Set<WelcomeStep> = []
    /// Called when the welcome is over, however it ended.
    private let finished: () -> Void

    init(startingAt step: WelcomeStep, call: CallManager, settings: Settings, clients: ClientSetup, finished: @escaping () -> Void) {
        self.step = step
        self.call = call
        self.settings = settings
        self.clients = clients
        self.finished = finished
        clients.refresh()
    }

    var state: WelcomeState {
        WelcomeState(microphoneAllowed: permissions.microphone == .granted,
                     cameraAllowed: permissions.camera == .granted,
                     assistantConnected: clients.anyConnected,
                     skipped: skipped)
    }

    /// Assistants on this Mac that can be connected with one click; two fit beside the notch.
    var assistants: [ClientSetup.Client] { Array(clients.toConnect.prefix(2)) }

    /// Daydream's first words, aloud.
    func begin() { speak() }

    func advance() {
        permissions.refresh()
        step = state.next(after: step)
        speak()
    }

    /// Leaves the step for later: passed over, and not ticked.
    func skip() {
        skipped.insert(step)
        advance()
    }

    func allowMicrophone() async {
        await permissions.askForMicrophone()
        if permissions.microphone == .granted { advance() }
    }

    func allowCamera() async {
        await permissions.askForCamera()
        if permissions.camera == .granted { advance() }
    }

    func connect(_ client: ClientSetup.Client) async {
        await clients.act(on: client)
        if clients.anyConnected { advance() }
    }

    func finish(thenCall: Bool = false) {
        settings.onboarded = true
        finished()
        if thenCall { call.startCall() }
    }

    private func speak() {
        guard let line = WelcomeVoice.line(for: step, language: CallLanguage(storedValue: settings.language)) else { return }
        call.say(line)
    }
}

/// What the island shows during the welcome: one thing at a time, said plainly, with the one
/// button that takes care of it.
struct WelcomePanel: View {
    let welcome: Welcome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: welcome.step == .hello ? 28 : 18, weight: .bold, design: .rounded))
                .frame(height: welcome.step == .hello ? 34 : 24, alignment: .leading)
            Text(explanation)
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: 50, alignment: .topLeading)
                .padding(.top, 4)

            if welcome.step == .assistant {
                VStack(spacing: NotchModel.chooserRowSpacing) {
                    ForEach(welcome.assistants) { client in
                        ChooserRow(symbol: client.symbol, title: client.name, detail: "On this Mac", trailing: .label("Connect")) {
                            Task { await welcome.connect(client) }
                        }
                    }
                }
                .padding(.bottom, welcome.assistants.isEmpty ? 0 : 10)
            }

            HStack(spacing: 8) {
                StepDots(current: welcome.step)
                Spacer(minLength: 0)
                if let later {
                    WelcomeButton(title: later, prominent: false) { secondary() }
                }
                if let action {
                    WelcomeButton(title: action, prominent: true) { primary() }
                }
            }
        }
        .padding(.horizontal, 4)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 1), value: welcome.step)
    }

    private var title: String {
        switch welcome.step {
        case .hello: "Hello."
        case .microphone: "First, your voice"
        case .camera: "Sketches and paper"
        case .assistant: "Who is on the other end?"
        case .ready: "You're set."
        }
    }

    private var explanation: String {
        switch welcome.step {
        case .hello: "I'm Daydream. Call your AI assistant and talk things through: show it a sketch, get an honest second opinion, hand it a task."
        case .microphone:
            welcome.permissions.microphone == .denied
                ? "The microphone is switched off for Daydream. You can allow it in System Settings."
                : "I listen while we are on a call. What you say is turned into text here on your Mac."
        case .camera:
            welcome.permissions.camera == .denied
                ? "The camera is switched off for Daydream. You can allow it in System Settings."
                : "With the camera I see what you draw and point at — only while we are on a call."
        case .assistant:
            welcome.assistants.isEmpty
                ? "I didn't find an assistant on this Mac. You can connect one any time in Settings."
                : "Connect the assistant you work with. It hears the call and does the work."
        case .ready: "I live in the menu bar. Click my icon to call — or try it right now."
        }
    }

    private var action: String? {
        switch welcome.step {
        case .hello: "Get Started"
        case .microphone: welcome.permissions.microphone == .denied ? "Open System Settings" : "Allow Microphone"
        case .camera: welcome.permissions.camera == .denied ? "Open System Settings" : "Allow Camera"
        case .assistant: nil
        case .ready: "Try a Call"
        }
    }

    private var later: String? {
        switch welcome.step {
        case .hello: "Not Now"
        case .microphone, .camera: "Later"
        case .assistant: welcome.assistants.isEmpty ? "Continue" : "Skip"
        case .ready: "Done"
        }
    }

    private func primary() {
        switch welcome.step {
        case .hello: welcome.advance()
        case .microphone: Task { await welcome.allowMicrophone() }
        case .camera: Task { await welcome.allowCamera() }
        case .assistant: break
        case .ready: welcome.finish(thenCall: true)
        }
    }

    private func secondary() {
        switch welcome.step {
        case .hello, .ready: welcome.finish()
        case .microphone, .camera, .assistant: welcome.skip()
        }
    }
}

struct WelcomeButton: View {
    var title: String
    var prominent: Bool
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 30)
                .fixedSize()
                .background(prominent ? AnyShapeStyle(Theme.mine) : AnyShapeStyle(Color.white.opacity(0.16)), in: Capsule())
                .brightness(hovering ? 0.08 : 0)
                .contentShape(Capsule())
        }
        .buttonStyle(PressFeedback())
        .onHover { hovering = $0 }
        .pointerStyle(.link)
    }
}

/// Where in the welcome one is: a dot per step, the current one drawn out into a short bar.
private struct StepDots: View {
    let current: WelcomeStep
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            ForEach(WelcomeStep.allCases, id: \.self) { step in
                Capsule()
                    .fill(.white.opacity(step == current ? 0.95 : step.rawValue < current.rawValue ? 0.5 : 0.22))
                    .frame(width: step == current ? 18 : 6, height: 6)
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 1), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current.rawValue + 1) of \(WelcomeStep.allCases.count)")
    }
}

/// The island's line when a new version of Daydream is ready: what, and the one button.
struct UpdatePanel: View {
    let offer: NotchModel.UpdateOffer
    let later: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Daydream \(offer.version) is ready")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .frame(height: 24, alignment: .leading)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                WelcomeButton(title: "Later", prominent: false, action: later)
                WelcomeButton(title: "Install…", prominent: true, action: offer.install)
            }
        }
        .padding(.horizontal, 4)
    }
}
