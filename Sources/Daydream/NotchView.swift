@preconcurrency import AVFoundation
import DaydreamCore
import SwiftUI

enum Theme {
    static let accept = Color(red: 0.2, green: 0.78, blue: 0.42)
    static let hangUp = Color(red: 0.93, green: 0.27, blue: 0.24)
    /// Your own message bubbles.
    static let mine = Color(red: 0.04, green: 0.48, blue: 0.98)
    /// The other side's bubbles: the grey of an incoming message.
    static let theirs = Color(white: 0.24)
}

/// The notch outline: shoulders that flare into the screen edge, rounded bottom corners.
struct NotchShape: Shape {
    static let shoulder: CGFloat = 7
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let s = Self.shoulder
        // Continuous ("squircle") corners like the hardware notch: each curve starts earlier than
        // a circular arc would and eases in, so there is no visible point where it begins.
        // Kept close to a true arc of `bottomRadius`, so that what sits inside at an even inset
        // (radius = bottomRadius − inset) stays concentric with it all the way round the corner.
        let k = min(bottomRadius * 1.06, rect.height * 0.9, (rect.width - 2 * s) / 2)
        let h = k * 0.42
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.minX + s, y: rect.minY + s),
                      control1: CGPoint(x: rect.minX + s * 0.6, y: rect.minY),
                      control2: CGPoint(x: rect.minX + s, y: rect.minY + s * 0.4))
        path.addLine(to: CGPoint(x: rect.minX + s, y: rect.maxY - k))
        path.addCurve(to: CGPoint(x: rect.minX + s + k, y: rect.maxY),
                      control1: CGPoint(x: rect.minX + s, y: rect.maxY - h),
                      control2: CGPoint(x: rect.minX + s + h, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - s - k, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.maxX - s, y: rect.maxY - k),
                      control1: CGPoint(x: rect.maxX - s - h, y: rect.maxY),
                      control2: CGPoint(x: rect.maxX - s, y: rect.maxY - h))
        path.addLine(to: CGPoint(x: rect.maxX - s, y: rect.minY + s))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                      control1: CGPoint(x: rect.maxX - s, y: rect.minY + s * 0.4),
                      control2: CGPoint(x: rect.maxX - s * 0.6, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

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
                captions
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
        switch call.phase {
        case .active:
            // Everything about the state of the call, in one place: on air, how long, and
            // whether the other side is busy (the bars move while it thinks or speaks).
            HStack(spacing: 6) {
                StatusDot(color: call.muted ? .white.opacity(0.35) : Theme.hangUp, pulsing: call.thinking || call.agentWorking)
                timer
                LevelBars(mode: call.claudeSpeaking ? .speaking(call.voiceLevel)
                    // The moment you make a sound the bars are yours again, whatever was running.
                    : call.userTalking || call.userAudible ? .microphone(call.muted ? 0 : call.micLevel)
                    : call.thinking ? .thinking
                    : call.agentActivity.map { .working($0) } ?? .microphone(call.muted ? 0 : call.micLevel))
            }
            .help(call.muted ? "Muted" : activityLabel)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("On a call with \(call.peerName): \(activityLabel)")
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

    private var activityLabel: String {
        if call.claudeSpeaking { return call.peerName }
        if call.userTalking { return "Listening" }
        if call.thinking { return "Thinking…" }
        if let activity = call.agentActivity {
            return call.agentActivityLabel.isEmpty ? activity.rawValue.capitalized + "…" : call.agentActivityLabel
        }
        return call.peerName
    }

    @ViewBuilder
    private func rightEar(expanded: Bool) -> some View {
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

    @ViewBuilder
    private var timer: some View {
        if let start = call.startedAt {
            Text(timerInterval: start...Date.distantFuture, countsDown: false)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize()
        }
    }

    // MARK: Panel — what drops below the housing when there is more to show

    @ViewBuilder
    private var panel: some View {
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

    /// The conversation as message bubbles: theirs on the left, yours on the right.
    private var captions: some View {
        // In the order things happen: what you said, then the answer — or, until there is
        // one, a sign that it is on its way. While you talk, the previous answer steps aside.
        let showsAnswer = !call.claudeCaption.isEmpty && !call.userTalking && !call.thinking
        return VStack(spacing: 5) {
            if !call.userCaption.isEmpty {
                bubble(call.userCaption, mine: true, live: call.userTalking && !call.claudeSpeaking)
            }
            if showsAnswer {
                bubble(call.claudeCaption, mine: false, live: call.claudeSpeaking)
            } else if call.thinking {
                thinkingBubble
            } else if call.agentWorking, !call.userTalking {
                activityBubble
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        // Bubbles animate when they arrive or leave; while words stream in they simply grow.
        .animation(.easeOut(duration: 0.18), value: showsAnswer)
        .animation(.easeOut(duration: 0.18), value: call.thinking)
        .animation(.easeOut(duration: 0.18), value: call.agentWorking)
        .animation(.easeOut(duration: 0.18), value: call.userCaption.isEmpty)
        .animation(.easeOut(duration: 0.18), value: call.claudeSpeaking)
    }

    private var thinkingBubble: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 14, weight: .bold))
            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.theirs, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            .frame(maxWidth: .infinity, alignment: .center)
            .transition(dropIn)
            .accessibilityLabel("\(call.peerName) is thinking")
    }

    /// What the agent is doing in the background, in its own words.
    private var activityBubble: some View {
        HStack(spacing: 6) {
            // The same calm bars as beside the notch, moving the way that kind of work does —
            // rather than a symbol that glows on and off.
            LevelBars(mode: .working(call.agentActivity ?? .working))
                .scaleEffect(0.8)
                .frame(width: 18, height: 13)
            Text(workLabel)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Theme.theirs.opacity(0.92), in: Capsule())
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        .frame(maxWidth: .infinity, alignment: .center)
        .transition(dropIn)
        .animation(.easeOut(duration: 0.15), value: workLabel)
        .accessibilityLabel("\(call.peerName): \(workLabel)")
    }

    private var workLabel: String {
        if !call.agentActivityLabel.isEmpty { return call.agentActivityLabel }
        switch call.agentActivity {
        case .thinking: return "Thinking it through…"
        case .searching: return "Searching…"
        case .reading: return "Reading…"
        case .building: return "Building…"
        case .working, nil: return "Working on it…"
        }
    }

    private func bubble(_ text: String, mine: Bool, live: Bool) -> some View {
        Text(text)
            .font(.system(size: 12))
            // New words settle in softly instead of popping onto the end of the line.
            .textRenderer(SoftReveal(revealed: reduceMotion ? .infinity : Double(text.count) + SoftReveal.edge))
            // No cross-fade between the old and the new wording: the old words stay exactly where
            // they are and only the new ones arrive.
            .contentTransition(.identity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: text.count)
            // Room for a whole answer. If it is longer still, what is cut is the beginning:
            // the part being said right now always stays readable.
            .lineLimit(8)
            .truncationMode(.head)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .padding(mine ? .trailing : .leading, BubbleShape.tail)
            .background(mine ? Theme.mine : Theme.theirs, in: BubbleShape(tailOnRight: mine))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            // Centred under the island, so they stay put instead of drifting to one side.
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 20)
            .transition(dropIn)
            // The bubble grows into its new size as words arrive, instead of jumping to it.
            .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 1), value: text)
            .accessibilityLabel("\(mine ? "You" : call.peerName): \(text)")
    }
}

// MARK: - Pieces

private struct LevelBars: View {
    enum Mode: Equatable {
        /// The user's microphone, 0…1.
        case microphone(Float)
        /// The voice is composing its answer: a wave runs through the bars.
        case thinking
        /// The agent is busy in the background; each kind of work moves differently.
        case working(CallManager.AgentActivity)
        /// The other side is speaking: the bars follow how loud its voice is right now.
        case speaking(Float)
    }

    var mode: Mode
    private let weights: [CGFloat] = [0.55, 1, 0.75, 0.4]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animated: Bool = { if case .microphone = mode { false } else { !reduceMotion } }()
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animated)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(weights.indices, id: \.self) { index in
                    let height = height(of: index, at: time)
                    Capsule()
                        .fill(.white.opacity(opacity))
                        .frame(width: 3, height: height)
                }
            }
            .frame(height: 16)
        }
        .animation(.easeOut(duration: 0.09), value: mode)
        .accessibilityHidden(true)
    }

    // Every state moves the same calm way — a soft bump travelling through the four bars — and
    // differs only in the path the bump takes. Nothing jumps, nothing shakes.

    /// The height of a bar when the bump is centred at `centre` (in bar positions).
    private func bump(_ index: Int, centre: Double) -> CGFloat {
        let distance = abs(Double(index) - centre)
        let lift = max(0, cos(min(distance / 1.6, 1) * .pi / 2))
        return 4 + 9 * CGFloat(lift * lift)
    }

    /// "Searching": the bump travels to the right end and back again, easing into each turn.
    private func backAndForth(at time: TimeInterval) -> Double {
        let phase = time.truncatingRemainder(dividingBy: 2.2) / 2.2
        let there = phase < 0.5 ? phase * 2 : 2 - phase * 2
        return (0.5 - 0.5 * cos(there * .pi)) * Double(weights.count - 1)
    }

    /// "Reading": the bump moves steadily from left to right, rests for a moment past the end
    /// of the line, and begins again on the left.
    private func lineByLine(at time: TimeInterval) -> Double {
        let phase = time.truncatingRemainder(dividingBy: 1.9) / 1.9
        // Out of sight on both sides, so it glides in and out rather than popping.
        return -1.6 + min(1, phase / 0.78) * (Double(weights.count - 1) + 3.2)
    }

    /// "Building": the bars rise one after the other into a staircase, stay, and sink back
    /// together before the next round.
    private func staircase(_ index: Int, at time: TimeInterval) -> CGFloat {
        func ease(_ v: Double) -> Double { let c = min(1, max(0, v)); return c * c * (3 - 2 * c) }
        let x = time.truncatingRemainder(dividingBy: 2.8)
        let risen = ease((x - Double(index) * 0.3) / 0.45)
        let sunk = ease((x - 2.0) / 0.7)
        return 4 + (3 + 2.2 * CGFloat(index)) * CGFloat(risen * (1 - sunk))
    }

    /// Always white and solid; only a silent microphone is dimmed. The bars speak through
    /// their movement, not through brightness.
    private var opacity: Double {
        if case .microphone(let level) = mode, level <= 0 { return 0.35 }
        return 0.95
    }

    private func height(of index: Int, at time: TimeInterval) -> CGFloat {
        switch mode {
        case .microphone(let level):
            return 3 + 12 * CGFloat(level) * weights[index]
        case .thinking:
            // An even wave from left to right: calm, and unmistakably "one moment".
            guard !reduceMotion else { return 6 }
            return 4 + 9 * CGFloat(max(0, sin(time * 5.5 - Double(index) * 1.1)))
        case .working(let activity):
            guard !reduceMotion else { return 6 }
            switch activity {
            case .searching:
                return bump(index, centre: backAndForth(at: time))
            case .thinking:
                // The same even wave as the voice's own thinking.
                return 4 + 9 * CGFloat(max(0, sin(time * 5.5 - Double(index) * 1.1)))
            case .reading:
                return bump(index, centre: lineByLine(at: time))
            case .building:
                return staircase(index, at: time)
            case .working:
                // All four breathe, each a little behind its neighbour, easing in and out of
                // every breath rather than swinging evenly.
                let breath = 0.5 + 0.5 * sin(time * 2.6 - Double(index) * 0.25)
                // The full range, all four nearly together: a clear in-and-out.
                return 4 + 9.5 * CGFloat(breath * breath * (3 - 2 * breath))
            }
        case .speaking(let level):
            // The real loudness, with a slight lean from bar to bar so they don't move as one block.
            let lean = reduceMotion ? 1 : 0.85 + 0.15 * sin(time * 9 + Double(index) * 2.1)
            return 3 + 12 * weights[index] * CGFloat(level) * CGFloat(lean)
        }
    }
}

/// The little light beside the timer: steady on air, breathing while a reply is on its way.
private struct StatusDot: View {
    var color: Color
    var pulsing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 6))
            .foregroundStyle(color)
            .symbolEffect(.pulse, options: .repeating, isActive: pulsing && !reduceMotion)
            // With Reduce Motion the cue is a dimmer dot instead of a moving one.
            .opacity(pulsing && reduceMotion ? 0.6 : 1)
            .animation(.easeOut(duration: 0.15), value: color)
            .animation(.easeOut(duration: 0.15), value: pulsing)
            .frame(width: 9, height: 9)
            .accessibilityHidden(true)
    }
}

/// A softly squared control: the whole tile is the target.
private struct TileButton: View {
    var symbol: String
    var label: String
    /// Lighter grey when the feature is on, darker when off.
    var on = true
    /// A fixed colour for the one destructive control.
    var tint: Color?
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace.magic(fallback: .downUp.wholeSymbol)))
                // The same small nod for every tile, so each toggle visibly registers.
                .symbolEffect(.bounce.down.wholeSymbol, options: .speed(1.5), value: reduceMotion ? false : on)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(tint != nil || on ? 1 : 0.55))
                .frame(maxWidth: .infinity)
                .frame(height: NotchModel.tileHeight)
                .background(tint ?? Color.white.opacity(on ? 0.2 : 0.09), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .brightness(hovering ? 0.08 : 0)
                .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                // Muted or not must read as a change of state, not a flicker.
                .animation(.easeOut(duration: 0.15), value: on)
                .animation(.spring(response: 0.3, dampingFraction: 1), value: symbol)
        }
        .buttonStyle(PressFeedback())
        .onHover { hovering = $0 }
        .pointerStyle(.link)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on && tint == nil ? .isSelected : [])
    }
}

/// Text button for the ringing banner.
private struct PillButton: View {
    var title: String
    var fill: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .frame(height: 22)
                .fixedSize()
                .background(fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressFeedback())
    }
}

/// Bare glyph control that fits in the strip beside the notch.
private struct StripButton: View {
    var symbol: String
    var color: Color
    /// A solid colour for the one control that ends the call; otherwise a faint grey.
    var fill: Color?
    var help: String
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace.magic(fallback: .downUp.wholeSymbol)))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .animation(.spring(response: 0.3, dampingFraction: 1), value: symbol)
                .frame(width: 28, height: 22)
                // A faint backing shows it can be clicked; it brightens under the pointer.
                .background(fill ?? .white.opacity(hovering ? 0.24 : 0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .brightness(fill != nil && hovering ? 0.1 : 0)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback())
        .onHover { hovering = $0 }
        .pointerStyle(.link)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Controls answer the moment they are pressed, not when the click completes.
private struct PressFeedback: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A brief bright frame around the camera picture each time something was captured.
private struct CaptureFlash: View {
    var count: Int
    @State private var lit = false

    var body: some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(.white, lineWidth: 3)
            .opacity(lit ? 0.9 : 0)
            .allowsHitTesting(false)
            .onChange(of: count) {
                lit = true
                withAnimation(.easeOut(duration: 0.35)) { lit = false }
            }
            .accessibilityHidden(true)
    }
}

/// A message bubble with the small tail of a chat app: yours points right, theirs left.
/// One continuous outline, as in Messages: the side runs down into the tail's tip, and the
/// underside curves back into the bottom edge.
private struct BubbleShape: Shape {
    /// How far the tail reaches beyond the bubble's side.
    static let tail: CGFloat = 4
    var tailOnRight: Bool

    func path(in rect: CGRect) -> Path {
        let t = Self.tail
        let b = CGRect(x: rect.minX + (tailOnRight ? 0 : t), y: rect.minY, width: rect.width - t, height: rect.height)
        let r = min(14, b.height / 2)
        // Drawn for the right-hand tail and mirrored for the left.
        var p = Path()
        p.move(to: CGPoint(x: b.minX + r, y: b.maxY))
        p.addCurve(to: CGPoint(x: b.minX, y: b.maxY - r), control1: CGPoint(x: b.minX + r * 0.4, y: b.maxY), control2: CGPoint(x: b.minX, y: b.maxY - r * 0.4))
        p.addLine(to: CGPoint(x: b.minX, y: b.minY + r))
        p.addCurve(to: CGPoint(x: b.minX + r, y: b.minY), control1: CGPoint(x: b.minX, y: b.minY + r * 0.4), control2: CGPoint(x: b.minX + r * 0.4, y: b.minY))
        p.addLine(to: CGPoint(x: b.maxX - r, y: b.minY))
        p.addCurve(to: CGPoint(x: b.maxX, y: b.minY + r), control1: CGPoint(x: b.maxX - r * 0.4, y: b.minY), control2: CGPoint(x: b.maxX, y: b.minY + r * 0.4))
        p.addLine(to: CGPoint(x: b.maxX, y: b.maxY - 8))
        p.addCurve(to: CGPoint(x: b.maxX + t, y: b.maxY), control1: CGPoint(x: b.maxX, y: b.maxY - 1), control2: CGPoint(x: b.maxX + t, y: b.maxY))
        p.addCurve(to: CGPoint(x: b.maxX - 5.5, y: b.maxY - 2.8), control1: CGPoint(x: b.maxX - 0.5, y: b.maxY + 0.4), control2: CGPoint(x: b.maxX - 3.5, y: b.maxY - 0.7))
        p.addCurve(to: CGPoint(x: b.maxX - r - 2, y: b.maxY), control1: CGPoint(x: b.maxX - 9, y: b.maxY), control2: CGPoint(x: b.maxX - 12, y: b.maxY))
        p.closeSubpath()
        return tailOnRight ? p : p.applying(CGAffineTransform(translationX: b.minX + b.maxX, y: 0).scaledBy(x: -1, y: 1))
    }
}

/// Draws text so that its newest characters fade, sharpen and rise into place.
///
/// `revealed` is how many characters are fully in; the few after that are on their way. As the
/// text grows, the value animates to the new length, which is what makes the words flow in.
private struct SoftReveal: TextRenderer, Animatable {
    /// How many characters the soft edge spans.
    static let edge = 8.0
    var revealed: Double

    var animatableData: Double {
        get { revealed }
        set { revealed = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var index = 0.0
        for line in layout {
            for run in line {
                for glyph in run {
                    let progress = min(max((revealed - index) / Self.edge, 0), 1)
                    index += 1
                    guard progress > 0 else { continue }
                    if progress >= 1 {
                        context.draw(glyph)
                    } else {
                        var copy = context
                        copy.opacity = progress
                        copy.addFilter(.blur(radius: (1 - progress) * 2.5))
                        copy.translateBy(x: 0, y: (1 - progress) * 3)
                        copy.draw(glyph)
                    }
                }
            }
        }
    }
}

// MARK: - Whom to call

/// The question the island asks before a call: every chat that is waiting, and the voice alone.
/// With no chat waiting it says how one gets there, instead of quietly calling nobody.
private struct ChatChooser: View {
    let call: CallManager
    let model: NotchModel

    var body: some View {
        let chats = call.reachableChats
        let setup = model.clients
        let connected = setup.anyConnected
        VStack(alignment: .leading, spacing: 0) {
            Text(!chats.isEmpty ? "Who do you want to call?"
                 : connected ? "No chat is waiting for your call"
                 : "Connect an assistant first")
                .font(.system(size: 13, weight: .semibold))
                .frame(height: 18)
                .padding(.bottom, 10)
                .padding(.leading, 4)

            if !chats.isEmpty {
                let rows = VStack(spacing: NotchModel.chooserRowSpacing) {
                    ForEach(chats) { chat in
                        ChooserRow(symbol: "bubble.left.and.text.bubble.right.fill",
                                   title: chat.name.isEmpty ? chat.client : chat.name,
                                   detail: chat.name.isEmpty ? "Waiting for your call" : chat.client) { call.choose(chat: chat.id) }
                    }
                }
                if chats.count > CallChoice.visibleChats {
                    ScrollView { rows }
                        .scrollIndicators(.hidden)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                } else {
                    rows
                }
            } else if connected {
                hint("In the chat you want to talk to, say “wait for my call”. It then shows up here, and what you say on the call reaches it.")
                    .frame(height: NotchModel.chooserHintHeight, alignment: .top)
            } else {
                // Nothing can follow a call yet: offer what would, right where the call was asked for.
                hint("Daydream talks to the assistant you code with. Connect one, then tell a chat to wait for your call.")
                    .frame(height: 40, alignment: .top)
                VStack(spacing: NotchModel.chooserRowSpacing) {
                    ForEach(model.assistantsToConnect(for: call)) { client in
                        ChooserRow(symbol: client.symbol, title: client.name, detail: "On this Mac", trailing: .label("Connect")) {
                            call.cancelChoosing()
                            Task { await setup.act(on: client) }
                        }
                    }
                    ChooserRow(symbol: "ellipsis.circle", title: "All assistants", detail: "Open Daydream's settings", trailing: .symbol("chevron.right"), quiet: true) {
                        call.cancelChoosing()
                        AppModel.shared.settingsPage = 3
                        AppModel.shared.showSettings()
                    }
                }
            }

            ChooserRow(symbol: "waveform",
                       title: "Just the voice",
                       detail: chats.isEmpty ? "Talk it through; nothing gets built." : "No chat follows along.",
                       quiet: true) { call.choose(chat: nil) }
                .padding(.top, NotchModel.chooserRowSpacing)
        }
        .onAppear { setup.refresh() }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

private struct ChooserRow: View {
    var symbol: String
    var title: String
    var detail: String
    /// What the row does, shown at its end: place a call, or something named.
    enum Trailing { case call, label(String), symbol(String) }
    var trailing = Trailing.call
    /// The fallback choice sits back a little from the chats.
    var quiet = false
    var action: () -> Void
    @State private var hovering = false

    private var accessibilityTitle: String {
        switch trailing {
        case .call: "Call \(title)"
        case .label(let verb): "\(verb) \(title)"
        case .symbol: title
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(quiet ? 0.7 : 1))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer(minLength: 6)
                switch trailing {
                case .call:
                    Image(systemName: "phone.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 22)
                        .background(Theme.accept.opacity(quiet ? 0.55 : 1), in: Capsule())
                case .label(let text):
                    Text(text)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(Theme.mine, in: Capsule())
                case .symbol(let name):
                    Image(systemName: name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 30, height: 22)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: NotchModel.tileHeight)
            .frame(maxWidth: .infinity)
            .background(Color.white.opacity(quiet ? 0.09 : 0.16), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .brightness(hovering ? 0.08 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(PressFeedback())
        .onHover { hovering = $0 }
        .pointerStyle(.link)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityHint(detail)
    }
}
