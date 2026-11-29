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

    static func show(app: AppModel) {
        if window == nil {
            let controller = NSHostingController(rootView: SettingsView(app: app))
            // The split view's title and toolbar belong in the window's title bar.
            controller.sceneBridgingOptions = [.toolbars]
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            // The section's name is shown by the view itself, in the toolbar; the window's own title
            // (kept for Mission Control and VoiceOver) would only repeat it.
            window.titleVisibility = .hidden
            window.title = "Daydream Settings"
            window.identifier = NSUserInterfaceItemIdentifier("DaydreamSettings")
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
