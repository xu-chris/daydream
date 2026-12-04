import AppKit
import Observation
import SwiftUI

/// Daydream's place in the menu bar.
///
/// One click asks whom to call (or, on a call, opens the island); the other click opens the menu.
/// Which is which is the user's choice — by default the plain click calls and the secondary click
/// (right button, or Control-click) opens the menu.
@MainActor
final class StatusItemController: NSObject {
    private let app: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let bubble = ReadyBubble()

    init(app: AppModel) {
        self.app = app
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        // On press, not on release: the island should start to open the moment the button goes down.
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.toolTip = "Daydream"
        showIcon()
    }

    private func showIcon() {
        let phase = withObservationTracking {
            app.call.phase
        } onChange: { [weak self] in
            Task { @MainActor in self?.showIcon() }
        }
        // Lit from the click on: choosing whom to call already belongs to the call.
        item.button?.image = MenuBarIcon.image(onCall: phase != .idle)
    }

    /// Says that Daydream is running, and where: at launch, and when it is opened again.
    func announce() {
        // Not over the welcome, which says the same and more.
        guard app.call.phase == .idle, !app.isWelcoming else { return }
        bubble.show(below: item.button)
    }

    @objc private func clicked() {
        bubble.close()
        let event = NSApp.currentEvent
        let secondary = event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true
        // Pressed without a mouse (VoiceOver, keyboard): the menu, which holds everything,
        // including the way to call. Otherwise the menu could never be reached that way.
        let byMouse = event?.type == .leftMouseDown || event?.type == .rightMouseDown
        if !byMouse || secondary != app.settings.menuOnPlainClick {
            showMenu()
        } else {
            call()
        }
    }

    /// The plain click: before a call, the question of whom to call; during one, the island.
    private func call() {
        switch app.call.phase {
        case .idle: app.call.askWhomToCall()
        case .choosing: app.call.cancelChoosing()
        case .active: app.toggleIsland()
        case .dialing, .ringing, .connecting: showMenu()
        }
    }

    private func showMenu() {
        // A status item with a menu always opens it; giving it one only for this click keeps
        // the other click free.
        item.menu = NSHostingMenu(rootView: MenuContent(app: app))
        item.button?.performClick(nil)
        item.menu = nil
    }
}

/// Daydream's settings, in a window of its own (the app has no SwiftUI scenes to hang one on).
@MainActor
enum SettingsWindow {
    private(set) static var window: NSWindow?

    /// Opens the window in the middle of the screen; one that is already open only comes to the
    /// front, where the user left it.
    static func show(app: AppModel) {
        let window = self.window ?? make(app: app)
        self.window = window
        if window.isMiniaturized {
            window.deminiaturize(nil)
        } else if !window.isVisible {
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // Opened from the island or the menu bar, Daydream may not be the active app, and macOS
        // may decline to make it one; the window comes to the front all the same.
        window.orderFrontRegardless()
    }

    private static func make(app: AppModel) -> NSWindow {
        let controller = NSHostingController(rootView: SettingsView(app: app))
        let window = NSWindow(contentViewController: controller)
        // No toolbar: each pane names itself at its top, and the content runs up under a title
        // bar that draws nothing but the window's buttons, over the sidebar.
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        // The window's own title is kept for Mission Control and VoiceOver; shown, it would
        // only repeat the pane's.
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.title = String(localized: "Daydream Settings")
        window.identifier = NSUserInterfaceItemIdentifier("DaydreamSettings")
        window.isReleasedWhenClosed = false
        // SwiftUI sizes the window only once it draws; centred before that, the window's left
        // edge would land in the middle of the screen.
        window.setContentSize(controller.view.fittingSize)
        return window
    }
}
