import AppKit
import SwiftUI

/// A brief ripple around the cursor: feedback that "here" was heard and the spot was captured.
@MainActor
enum PointerRing {
    private static var windows: [NSWindow] = []

    static func show(at point: CGPoint) {
        let size: CGFloat = 120
        let panel = NSPanel(
            contentRect: NSRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: RingView())
        panel.orderFrontRegardless()
        windows.append(panel)

        Task {
            try? await Task.sleep(for: .milliseconds(650))
            panel.orderOut(nil)
            windows.removeAll { $0 === panel }
        }
    }
}

private struct RingView: View {
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ring(delay: 0)
            // One soft blink is the gentler cue; two would read as a flash.
            if !reduceMotion { ring(delay: 0.1) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { expanded = true }
    }

    private func ring(delay: Double) -> some View {
        Circle()
            .strokeBorder(.white, lineWidth: expanded ? 1.5 : 3.5)
            .frame(width: expanded && !reduceMotion ? 84 : (reduceMotion ? 44 : 14), height: expanded && !reduceMotion ? 84 : (reduceMotion ? 44 : 14))
            .opacity(expanded ? 0 : 0.95)
            .animation(.easeOut(duration: reduceMotion ? 0.25 : 0.4).delay(delay), value: expanded)
    }
}
