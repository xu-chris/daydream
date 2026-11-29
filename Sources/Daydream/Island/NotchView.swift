@preconcurrency import AVFoundation
import DaydreamCore
import SwiftUI

struct NotchView: View {
    let call: CallManager
    let model: NotchModel
    let settings: Settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Distance from the island's visible edge to its content — the same at the sides and the bottom.
    private let inset = NotchModel.inset
    /// Mute and Leave travel between the strip and the row of tiles when the island opens.
    @Namespace private var controls
    /// Stored in defaults so they can be tuned on a live call without a restart
    /// (`defaults write app.daydream.mac tune.shadowStrength -float 0.4`).
    @AppStorage("tune.shadowStrength") private var shadowStrength = 0.5
    @AppStorage("tune.shadowRadius") private var shadowRadius = 22.0

    private var island: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 1)
    }

    /// With Reduce Motion, things fade instead of travelling.
    private var dropIn: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }

    var body: some View {
        let size = model.size(for: call)
        let expanded = model.isExpanded(call) && model.presented

        VStack(spacing: 8) {
            ZStack(alignment: .top) {
                NotchShape(bottomRadius: expanded ? NotchModel.inset + 15 : 13)
                    .fill(.black)
                    // Open, the island floats above the windows below it; closed, it is part of the bezel.
                    .shadow(color: .black.opacity(expanded ? shadowStrength : 0), radius: shadowRadius, y: shadowRadius * 0.4)
                content(expanded: expanded)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .clipped()
            }
            .frame(width: size.width, height: size.height)

            // What is being said hangs below the island and grows downward, so the island
            // itself keeps its shape while the words change.
            if expanded, call.phase == .active {
                Captions(call: call)
                    .frame(width: size.width - 2 * NotchShape.shoulder)
                    .transition(dropIn)
                    .allowsHitTesting(false)
            }
        }
        .offset(x: model.offset(for: call))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // One curve for everything the island does, so its content and its outline move together.
        .animation(island, value: size)
        .animation(island, value: expanded)
        .animation(island, value: call.phase)
        .animation(island, value: model.welcome?.step)
        .animation(island, value: model.offset(for: call))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func content(expanded: Bool) -> some View {
        if model.presented {
            VStack(spacing: 0) {
                // The row level with the camera housing. Its middle is hidden behind the housing,
                // so everything here is split into a left and a right "ear" around it — the
                // housing then reads as part of the island instead of a hole in it.
                // During a call each side is exactly as wide as its content (see `NotchModel.ears`);
                // otherwise the two sides share the space equally.
                let ears = model.hasFittedEars(call) ? model.ears(for: call, expanded: expanded && call.phase == .active) : nil
                HStack(spacing: 0) {
                    leftEar(expanded: expanded)
                        .frame(width: ears?.left, alignment: .leading)
                        .frame(maxWidth: ears == nil ? .infinity : nil, alignment: .leading)
                    // A little wider than the housing itself, so nothing is clipped at its edges.
                    Color.clear.frame(width: model.notchSize.width + 8)
                    rightEar(expanded: expanded)
                        .frame(width: ears?.right, alignment: .trailing)
                        .frame(maxWidth: ears == nil ? .infinity : nil, alignment: .trailing)
                }
                .frame(height: model.notchSize.height)
                // Open, the strip lines up with the tiles below it; closed, it hugs the edge.
                .padding(.horizontal, model.stripPadding(expanded: expanded && call.phase == .active))
                .contentShape(Rectangle())
                .onTapGesture { if call.phase == .active { model.expanded.toggle() } }
                // During a call the strip opens and closes the island: the pointer says so.
                .pointerStyle(call.phase == .active ? .link : .default)
                .accessibilityAddTraits(call.phase == .active ? .isButton : [])
                .accessibilityAction { if call.phase == .active { model.expanded.toggle() } }
                .help(call.phase == .active ? (model.expanded ? "Close" : "Open the call") : "")

                if expanded {
                    panel
                        .padding(.horizontal, NotchShape.shoulder + inset)
                        .padding(.top, 6)
                        .padding(.bottom, inset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }
            }
        }
    }

    // MARK: Ears — left and right of the camera housing

    @ViewBuilder
    private func leftEar(expanded: Bool) -> some View {
        if model.welcome(during: call) != nil {
            Image(systemName: "hand.wave.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 28, height: 22)
                .accessibilityHidden(true)
        } else if model.updateOffer(during: call) != nil {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accept)
                .frame(width: 28, height: 22)
                .accessibilityHidden(true)
        } else {
            phaseLeftEar
        }
    }

    @ViewBuilder
    private var phaseLeftEar: some View {
        switch call.phase {
        case .active:
            CallStatus(call: call)
        case .ringing:
            earLabel(symbol: "phone.fill", color: Theme.accept, text: "\(call.peerName) is calling")
        case .dialing:
            earIcon(symbol: "phone.arrow.up.right.fill", label: "Calling \(call.peerName)…")
        case .connecting:
            earIcon(symbol: "phone.fill", label: call.reconnecting ? "Reconnecting…" : "Connecting…")
        case .choosing:
            Image(systemName: "phone.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accept)
                .frame(width: 28, height: 22)
                .accessibilityHidden(true)
        case .idle:
            Image(systemName: "phone.down.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    @ViewBuilder
    private func rightEar(expanded: Bool) -> some View {
        if let welcome = model.welcome(during: call) {
            StripButton(symbol: "xmark", color: .white, help: "Close the welcome") { welcome.finish() }
        } else if model.updateOffer(during: call) != nil {
            StripButton(symbol: "xmark", color: .white, help: "Not now") { model.updateOffer = nil }
        } else {
            phaseRightEar(expanded: expanded)
        }
    }

    @ViewBuilder
    private func phaseRightEar(expanded: Bool) -> some View {
        switch call.phase {
        case .active:
            // Closed: the controls needed mid-call. Camera and screen sharing appear here while
            // they are on, so they can be switched off without opening anything. Open, the
            // buttons move down into the row of tiles.
            if !expanded {
                HStack(spacing: 4) {
                    if settings.shareScreen {
                        StripButton(symbol: "rectangle.inset.filled.and.person.filled", color: .white, help: "Stop sharing the screen") { call.toggleScreenSharing() }
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                    if call.cameraRunning {
                        StripButton(symbol: "video.fill", color: .white, help: "Turn the camera off") { call.toggleCamera() }
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                    StripButton(symbol: call.muted ? "mic.slash.fill" : "mic.fill",
                                color: call.muted ? Theme.hangUp : .white,
                                help: call.muted ? "Unmute" : "Mute") { call.muted.toggle() }
                        .matchedGeometryEffect(id: "mute", in: controls)
                    StripButton(symbol: "phone.down.fill", color: .white, fill: Theme.hangUp, help: "Leave call") { call.hangUp() }
                        .matchedGeometryEffect(id: "leave", in: controls)
                }
                .animation(.spring(response: 0.3, dampingFraction: 1), value: settings.shareScreen)
                .animation(.spring(response: 0.3, dampingFraction: 1), value: call.cameraRunning)
            } else {
                // Open, this side holds nothing — but it still has to take up its width, or the
                // whole row slides over and the status ends up behind the camera housing.
                Color.clear
            }
        case .ringing:
            HStack(spacing: 6) {
                PillButton(title: "Decline", fill: .white.opacity(0.18)) { call.decline() }
                PillButton(title: "Accept", fill: Theme.accept) { call.accept() }
            }
        case .dialing, .connecting:
            Button { call.hangUp() } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 38, height: 22)
                    .background(Theme.hangUp, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PressFeedback())
            .help("Cancel call")
            .accessibilityLabel("Cancel call")
        case .choosing:
            StripButton(symbol: "xmark", color: .white, help: "Don't call") { call.cancelChoosing() }
        case .idle:
            EmptyView()
        }
    }

    /// A lone pulsing symbol for the brief states before a call is up; what it means is in
    /// the tooltip and for VoiceOver.
    private func earIcon(symbol: String, label: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.accept)
            .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            .frame(width: 38, height: 22)
            .help(label)
            .accessibilityLabel(label)
    }

    private func earLabel(symbol: String, color: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize()
        }
    }

    // MARK: Panel — what drops below the housing when there is more to show

    @ViewBuilder
    private var panel: some View {
        if let welcome = model.welcome(during: call) {
            WelcomePanel(welcome: welcome)
        } else if let offer = model.updateOffer(during: call) {
            UpdatePanel(offer: offer) { model.updateOffer = nil }
        } else {
            phasePanel
        }
    }

    @ViewBuilder
    private var phasePanel: some View {
        switch call.phase {
        case .ringing(let reason):
            Text(reason)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .active:
            callWindow
        case .choosing:
            ChatChooser(call: call, model: model)
        case .idle:
            Text(call.notice ?? "")
                .font(.system(size: 12.5, weight: .medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .dialing, .connecting:
            EmptyView()
        }
    }

    private var callWindow: some View {
        VStack(spacing: 8) {
            // Lighter grey: on. Darker, with a struck-through symbol: off. Mute and Leave sit on the
            // right, under where they are in the closed strip, so they barely move when it opens.
            HStack(spacing: 8) {
                TileButton(symbol: settings.cameraEnabled ? "video.fill" : "video.slash.fill", label: "Camera",
                           on: settings.cameraEnabled) { call.toggleCamera() }
                TileButton(symbol: settings.shareScreen ? "rectangle.inset.filled.and.person.filled" : "rectangle.on.rectangle.slash",
                           label: "Share Screen", on: settings.shareScreen) { call.toggleScreenSharing() }
                TileButton(symbol: call.muted ? "mic.slash.fill" : "mic.fill", label: call.muted ? "Unmute" : "Mute",
                           on: !call.muted) { call.muted.toggle() }
                    .matchedGeometryEffect(id: "mute", in: controls)
                TileButton(symbol: "phone.down.fill", label: "Leave call", tint: Theme.hangUp) { call.hangUp() }
                    .matchedGeometryEffect(id: "leave", in: controls)
            }
            if call.cameraRunning {
                CameraPreview(session: call.camera.session)
                    .frame(maxWidth: .infinity)
                    .frame(height: model.previewHeight(for: call))
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .accessibilityLabel("Your camera")
                    .overlay { CaptureFlash(count: call.captures) }
                    .overlay(alignment: .bottomTrailing) { cameraMenu }
                    .transition(.opacity)
            }
        }
    }

    /// Switch camera mid-call (Desk View, FaceTime camera, iPhone, …).
    private var cameraMenu: some View {
        Menu {
            Picker("Camera", selection: Binding(get: { settings.cameraID }, set: { call.selectCamera($0) })) {
                Text("Automatic").tag("")
                ForEach(call.cameraChoices, id: \.id) { camera in
                    Text(camera.name).tag(camera.id)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 7, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(.black.opacity(0.7), in: Circle())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(6)
        .help("Choose camera")
        .accessibilityLabel("Choose camera")
    }
}
