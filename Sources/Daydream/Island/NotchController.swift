import AppKit
import DaydreamCore
import Observation
import SwiftUI

/// Geometry shared by the notch window and its SwiftUI content.
@MainActor @Observable
final class NotchModel {
    /// Which assistants are connected: decides what the island offers before a call.
    let clients: ClientSetup

    init(clients: ClientSetup) { self.clients = clients }

    var notchSize = CGSize(width: 190, height: 32)
    var hovered = false
    /// The call window is open (as opposed to the slim strip beside the notch).
    var expanded = false
    /// False while the island is tucked back into the notch before the window hides.
    var presented = false
    /// The first conversation with Daydream, while it is being held (see `Welcome`).
    var welcome: Welcome?

    /// A new version of Daydream that is ready to be installed, while the island says so.
    var updateOffer: UpdateOffer?

    struct UpdateOffer {
        var version: String
        var install: () -> Void
    }

    /// The offer, when the island has nothing else to show.
    func updateOffer(during call: CallManager) -> UpdateOffer? {
        call.phase == .idle && welcome == nil && call.notice == nil ? updateOffer : nil
    }

    /// The welcome, unless a call has taken the island over.
    func welcome(during call: CallManager) -> Welcome? { call.phase == .idle ? welcome : nil }

    static let welcomeWidth: CGFloat = 420

    /// A title, a few words, and the button; the assistants to connect add their rows.
    func welcomeHeight(_ welcome: Welcome) -> CGFloat {
        let rows = welcome.step == .assistant ? welcome.assistants.count : 0
        let list = rows == 0 ? 0 : CGFloat(rows) * Self.tileHeight + CGFloat(rows - 1) * Self.chooserRowSpacing + 10
        return 6 + IslandTitle.height(welcome.step == .hello ? .large : .regular) + 4 + 50 + list + 30 + Self.inset
    }

    static let canvas = CGSize(width: 560, height: 540)
    /// How wide each side of the island's top row has to be during a call. Closed, each side
    /// is exactly as wide as what it holds, so nothing floats away from the notch — which
    /// makes the island lopsided when there are more buttons than status. Open, the buttons
    /// live in the row of tiles and both sides are equal.
    func ears(for call: CallManager, expanded: Bool) -> (left: CGFloat, right: CGFloat) {
        // Placing or reconnecting a call: a pulsing phone on the left, the hang-up button on the
        // right, the same width on both sides so it sits centred on the notch.
        if call.phase == .dialing || call.phase == .connecting { return (38, 38) }
        // Dot, timer and level bars.
        let status: CGFloat = 74
        guard !expanded else { return (status, status) }
        let buttons = 2 + (call.cameraRunning ? 1 : 0) + (call.settings.shareScreen ? 1 : 0)
        return (status, CGFloat(buttons) * 28 + CGFloat(buttons - 1) * 4)
    }

    /// Space between the island's edge and the content of its top row.
    func stripPadding(expanded: Bool) -> CGFloat { NotchShape.shoulder + (expanded ? Self.inset : 8) }

    func callWidth(for call: CallManager, expanded: Bool) -> CGFloat {
        let ears = ears(for: call, expanded: expanded)
        return notchSize.width + 8 + ears.left + ears.right + 2 * stripPadding(expanded: expanded)
    }

    /// Whether the island's two sides are sized to their content in this phase.
    func hasFittedEars(_ call: CallManager) -> Bool {
        if welcome(during: call) != nil { return false }
        return call.phase == .active || call.phase == .dialing || call.phase == .connecting
    }

    /// How far the island sits to the right of the notch's centre, so that the gap in its top
    /// row stays exactly over the camera housing when its two sides differ in width.
    func offset(for call: CallManager) -> CGFloat {
        if welcome(during: call) != nil { return 0 }
        guard presented, hasFittedEars(call) else { return 0 }
        let ears = ears(for: call, expanded: expanded && call.phase == .active)
        return (ears.right - ears.left) / 2
    }

    /// Whether a panel drops below the camera housing (otherwise the island is only a strip beside it).
    func isExpanded(_ call: CallManager) -> Bool {
        if welcome(during: call) != nil { return true }
        if updateOffer(during: call) != nil { return true }
        return switch call.phase {
        case .active: expanded
        case .idle: call.notice != nil
        case .choosing: true
        case .ringing: true
        case .dialing, .connecting: false
        }
    }

    static let ringWidth: CGFloat = 380
    /// A question's words and answers sit a little further in than the island's inset.
    static let questionPadding: CGFloat = 4
    static let ringNoteSpacing: CGFloat = 4
    static let ringNoteLines = 2

    /// Who is calling, why (up to two lines), and the two answers as tiles.
    func ringHeight(reason: String) -> CGFloat {
        let width = Self.ringWidth - 2 * (NotchShape.shoulder + Self.inset + Self.questionPadding)
        let note = reason.isEmpty ? 0 : Self.ringNoteSpacing + Self.noteHeight(reason, width: width, lines: Self.ringNoteLines)
        return 6 + IslandTitle.height(.regular) + note + 12 + Self.tileHeight + Self.inset
    }

    /// The height `IslandNote` takes for these words at this width, up to so many lines.
    static func noteHeight(_ text: String, width: CGFloat, lines: Int) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12.5)
        let line = ceil(font.ascender - font.descender + font.leading)
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        let needed = max(1, Int((ceil(bounds.height) / line).rounded()))
        return CGFloat(min(lines, needed)) * line
    }

    static let tileHeight: CGFloat = 44
    /// The corner radius of what sits inside the open island at an even inset from its edge.
    static let innerRadius: CGFloat = 15
    static let chooserWidth: CGFloat = 372
    static let chooserRowSpacing: CGFloat = 6
    /// The words shown instead of a list when no chat is waiting.
    static let chooserHintHeight: CGFloat = 58

    /// How many assistants the island offers to connect when none is connected yet.
    static let chooserSetupRows = 3

    /// Assistants to offer for connecting, when someone tries to call before connecting any.
    func assistantsToConnect(for call: CallManager) -> [ClientSetup.Client] {
        let setup = clients
        guard call.reachableChats.isEmpty, !setup.anyConnected else { return [] }
        return Array(setup.toConnect.prefix(Self.chooserSetupRows))
    }

    /// The question "whom to call": a heading, a row per waiting chat — or a hint how a chat gets
    /// there, or, with no assistant connected at all, the ones that can be.
    func chooserHeight(for call: CallManager) -> CGFloat {
        let chats = min(call.reachableChats.count, CallChoice.visibleChats)
        let list: CGFloat
        if chats > 0 {
            list = CGFloat(chats) * Self.tileHeight + CGFloat(chats - 1) * Self.chooserRowSpacing
        } else if clients.anyConnected {
            list = Self.chooserHintHeight
        } else {
            // A shorter hint, the assistants, and the way to all of them.
            let rows = assistantsToConnect(for: call).count + 1
            list = 40 + CGFloat(rows) * (Self.tileHeight + Self.chooserRowSpacing) - Self.chooserRowSpacing
        }
        return 6 + IslandTitle.height(.small) + 10 + list + Self.inset
    }
    /// Space between the island's visible edge and its content, at the sides and the bottom.
    static let inset: CGFloat = 16

    /// The camera picture is shown whole, in its own proportions, as wide as the island allows.
    func previewHeight(for call: CallManager) -> CGFloat {
        let width = callWidth(for: call, expanded: true) - 2 * (NotchShape.shoulder + Self.inset)
        return min((width / max(call.cameraAspect, 0.5)).rounded(), 250)
    }

    func size(for call: CallManager) -> CGSize {
        guard presented else { return notchSize }
        if let welcome = welcome(during: call) {
            return CGSize(width: Self.welcomeWidth, height: notchSize.height + welcomeHeight(welcome))
        }
        if updateOffer(during: call) != nil {
            return CGSize(width: 380, height: notchSize.height + 6 + IslandTitle.height(.regular) + 12 + 30 + Self.inset)
        }
        let strip = notchSize.height
        switch call.phase {
        case .active:
            // Open: a row of controls, and the camera underneath when it is on.
            let panel: CGFloat = 6 + Self.tileHeight + (call.cameraRunning ? 8 + previewHeight(for: call) : 0) + 16
            return CGSize(width: callWidth(for: call, expanded: expanded), height: strip + (expanded ? panel : 0))
        case .idle:
            return call.notice == nil ? notchSize : CGSize(width: 340, height: strip + 52)
        case .choosing:
            return CGSize(width: Self.chooserWidth, height: strip + chooserHeight(for: call))
        case .ringing(let reason):
            return CGSize(width: Self.ringWidth, height: strip + ringHeight(reason: reason))
        case .dialing, .connecting:
            return CGSize(width: callWidth(for: call, expanded: false), height: strip)
        }
    }
}

/// A borderless panel pinned over the MacBook's notch. While a call is live the black island
/// grows out of the notch; when idle the window is gone and Daydream lives in the menu bar.
@MainActor
final class NotchController {
    private let call: CallManager
    private let model: NotchModel
    private let panel: NSPanel
    private var tracker: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var clickMonitor: Any?
    private var screenObserver: (any NSObjectProtocol)?
    private var wasActive = false
    /// The call window folds away once the pointer has been elsewhere this long.
    private var collapseAt = Date.distantFuture

    init(call: CallManager, settings: Settings, clients: ClientSetup) {
        self.call = call
        model = NotchModel(clients: clients)

        panel = NotchPanel(
            contentRect: NSRect(origin: .zero, size: NotchModel.canvas),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        // Daydream is never the active app; the island must not vanish because of that.
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: NotchView(call: call, model: model, settings: settings))

        observe()
        // A display plugged in, unplugged or rescaled moves the notch: follow it.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.panel.isVisible else { return }
                self.place()
            }
        }
    }

    private func observe() {
        withObservationTracking {
            _ = call.phase
            _ = call.notice
            _ = model.welcome
            _ = model.updateOffer?.version
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.update()
                self?.observe()
            }
        }
    }

    /// While the island asks whom to call, a click anywhere else is "never mind".
    private func watchForClicksElsewhere(_ watching: Bool) {
        if watching, clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.call.cancelChoosing() }
            }
        } else if !watching, let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
        }
    }

    private func update() {
        watchForClicksElsewhere(call.phase == .choosing)
        let visible = call.phase != .idle || call.notice != nil || model.welcome != nil || model.updateOffer != nil
        // A call that just connected opens as a full call window, then tucks itself away.
        let active = call.phase == .active
        if active, !wasActive {
            model.expanded = true
            collapseAt = .now.addingTimeInterval(5)
        }
        wasActive = active
        if visible {
            hideTask?.cancel()
            hideTask = nil
            if panel.isVisible {
                model.presented = true
            } else {
                place()
                panel.orderFrontRegardless()
                // Let the window lay out once at the notch's own size before growing. Presenting
                // in the same pass animates from wherever the content happened to start (the
                // bottom of the window) instead of out of the notch.
                panel.contentView?.layoutSubtreeIfNeeded()
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(40))
                    guard let self, self.call.phase != .idle || self.call.notice != nil || self.model.welcome != nil || self.model.updateOffer != nil else { return }
                    self.model.presented = true
                }
            }
            startTracking()
        } else if panel.isVisible, hideTask == nil {
            model.presented = false
            model.hovered = false
            model.expanded = false
            tracker?.cancel()
            tracker = nil
            panel.ignoresMouseEvents = true
            hideTask = Task {
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled else { return }
                panel.orderOut(nil)
                hideTask = nil
            }
        }
    }

    /// Starts the first conversation with Daydream in the island.
    func startWelcome(at step: WelcomeStep, settings: Settings, clients: ClientSetup) {
        guard call.phase == .idle else { return }
        let welcome = Welcome(startingAt: step, call: call, settings: settings, clients: clients) { [weak self] in
            self?.model.welcome = nil
        }
        model.welcome = welcome
        // Its first words come once the island is there to say them.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if self.model.welcome === welcome { welcome.begin() }
        }
    }

    var isWelcoming: Bool { model.welcome != nil }

    /// Says in the island that a new version is ready (nil takes the line away again).
    func offerUpdate(_ version: String?, install: @escaping () -> Void) {
        model.updateOffer = version.map { NotchModel.UpdateOffer(version: $0, install: install) }
    }

    /// Opens the call window, or folds it back into the strip (from the menu bar item).
    func toggleExpanded() {
        guard call.phase == .active else { return }
        model.expanded.toggle()
        collapseAt = .now.addingTimeInterval(5)
    }

    private func place() {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.notchSize = CGSize(width: right.minX - left.maxX + 2, height: screen.safeAreaInsets.top)
        } else {
            // No notch (external display): a small island hanging from the top edge.
            model.notchSize = CGSize(width: 180, height: max(24, screen.frame.maxY - screen.visibleFrame.maxY))
        }
        // The housing isn't guaranteed to sit at the exact middle of the screen: centre on the
        // gap between the two menu bar areas beside it.
        var middle = screen.frame.midX
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            middle = (left.maxX + right.minX) / 2
        }
        let size = NotchModel.canvas
        panel.setFrame(
            NSRect(x: (middle - size.width / 2).rounded(), y: screen.frame.maxY - size.height, width: size.width, height: size.height),
            display: true
        )
    }

    /// The panel is larger than the island so it has room to grow. Clicks only land on the
    /// island itself; everywhere else they fall through to whatever is underneath.
    private func startTracking() {
        guard tracker == nil else { return }
        tracker = Task { [weak self] in
            while !Task.isCancelled {
                self?.trackMouse()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// The island as an image, drawn from the window's own contents (no screen recording):
    /// lets an agent see what it built. The camera picture is not included.
    func snapshot(open: Bool?) async -> Data? {
        if let open, call.phase == .active, model.expanded != open {
            // Opened (or closed) for the picture; it folds away again by itself as usual.
            model.expanded = open
            collapseAt = .now.addingTimeInterval(6)
            try? await Task.sleep(for: .milliseconds(700))
        }
        guard panel.isVisible, let view = panel.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // Only the top part matters; the canvas below the island is empty.
        let height = min(bitmap.pixelsHigh, Int(CGFloat(bitmap.pixelsHigh) * 0.74))
        guard let image = bitmap.cgImage?.cropping(to: CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: height)) else { return nil }
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        // On a mid-grey backdrop, so the black island and its shadow are visible.
        context?.setFillColor(CGColor(gray: 0.45, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flattened = context?.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: flattened).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    private func trackMouse() {
        let size = model.size(for: call)
        let frame = panel.frame
        let island = NSRect(x: frame.midX - size.width / 2 + model.offset(for: call), y: frame.maxY - size.height, width: size.width, height: size.height)
        let inside = island.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !inside
        if model.hovered != inside { model.hovered = inside }

        guard call.phase == .active, model.expanded else { return }
        if inside {
            collapseAt = .now.addingTimeInterval(1.2)
        } else if Date.now > collapseAt {
            model.expanded = false
        }
    }
}

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
