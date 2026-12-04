import AppKit
import SwiftUI

/// "Daydream is ready", said once by a small bubble that points at where Daydream lives.
///
/// A menu bar app shows no window when it starts, so opening it looks as if nothing happened —
/// most of all when it is opened a second time. The bubble hangs under the menu bar icon for a
/// few seconds; if the icon didn't fit into the menu bar, it points at the start of the icons
/// that did, which is where macOS keeps the ones that didn't.
@MainActor
final class ReadyBubble {
    private var panel: NSPanel?
    /// The bubble on screen right now, for a picture of it while building it.
    private(set) static weak var visible: NSPanel?
    private var dismissal: Task<Void, Never>?

    /// - Parameter button: the status item's button, to point at.
    func show(below button: NSStatusBarButton?) {
        close()
        guard let anchor = Self.anchor(for: button), let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? NSScreen.main else { return }

        // Under the anchor, centred on it — but never off the edge of the screen; the arrow
        // then moves along the bubble's top instead.
        let wanted = anchor.midX - BubbleView.width / 2
        let x = min(max(wanted, screen.frame.minX + 8), screen.frame.maxX - BubbleView.width - 8)
        // The window is larger than the bubble by the room its shadow needs; the arrow's tip
        // still ends just under the anchor.
        let room = BubbleView.shadowRoom
        let frame = NSRect(x: x - room.leading, y: anchor.minY - 2 - BubbleView.height - room.bottom,
                           width: BubbleView.width + room.leading + room.trailing,
                           height: BubbleView.height + room.top + room.bottom)

        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: BubbleView(arrowX: anchor.midX - x) { [weak self] in self?.close() })
        panel.orderFrontRegardless()
        self.panel = panel
        Self.visible = panel
        Diagnostics.note("ready bubble shown, pointing at x \(Int(anchor.midX)) (\(button?.window?.occlusionState.contains(.visible) == true ? "the icon" : "the icon is tucked away, so the start of the icon row"))")

        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.close() }
        }
    }

    func close() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel = nil
    }

    /// What to point at, in screen coordinates: the icon's place in the menu bar.
    ///
    /// When the icon doesn't fit, macOS keeps its window where the row of icons begins — under
    /// the » that holds the ones that didn't fit — and merely doesn't draw it. So the same frame
    /// points at the icon when it is shown, and at the » when it is not.
    private static func anchor(for button: NSStatusBarButton?) -> NSRect? {
        guard let window = button?.window, window.frame.width > 0,
              NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) else { return nil }
        return window.frame
    }
}

private struct BubbleView: View {
    static let width: CGFloat = 216
    private static let arrowHeight: CGFloat = 11
    private static let capsuleHeight: CGFloat = 40
    /// The arrow overlaps the capsule by a hair, so no seam shows where the two meet.
    static let height = arrowHeight + capsuleHeight - 0.5
    /// Room around the bubble for its shadow, which the window's edge would otherwise cut off.
    /// Little at the top, where the arrow hangs from the menu bar.
    static let shadowRoom = EdgeInsets(top: 6, leading: 16, bottom: 20, trailing: 16)
    /// The arrow stays clear of the bubble's rounded ends.
    private var arrow: CGFloat { min(max(arrowX, 34), Self.width - 34) }

    /// Where along the bubble's top edge the arrow points up, from its left edge.
    let arrowX: CGFloat
    let dismiss: () -> Void
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            // Wider than the point it makes: the soft feet take up the first few points each side.
            Arrow()
                .fill(.black)
                .frame(width: 34, height: Self.arrowHeight)
                .padding(.bottom, -0.5)
                .offset(x: arrow - Self.width / 2)
            Text("Daydream is ready to use")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(height: Self.capsuleHeight)
                .background(.black, in: Capsule())
        }
        .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
        // It grows out of what it points at.
        .scaleEffect(shown || reduceMotion ? 1 : 0.9, anchor: UnitPoint(x: arrow / Self.width, y: 0))
        .opacity(shown ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 1), value: shown)
        .onAppear { shown = true }
        .contentShape(Rectangle())
        .onTapGesture(perform: dismiss)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        // Outside the part that can be tapped: only the bubble dismisses it.
        .padding(Self.shadowRoom)
    }
}

/// The bubble's pointer: one soft bump, with no corner anywhere. Its sides leave the bubble's
/// top edge level and meet in a rounded tip, the way a popover's arrow does.
private struct Arrow: Shape {
    func path(in rect: CGRect) -> Path {
        // About three times as wide as it is high, half of it soft shoulder: the proportions of
        // the system's popover arrow.
        let foot = rect.width * 0.3, tip = rect.width * 0.15
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                      control1: CGPoint(x: rect.minX + foot, y: rect.maxY),
                      control2: CGPoint(x: rect.midX - tip, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.maxY),
                      control1: CGPoint(x: rect.midX + tip, y: rect.minY),
                      control2: CGPoint(x: rect.maxX - foot, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
