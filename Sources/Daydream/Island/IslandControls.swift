@preconcurrency import AVFoundation
import DaydreamCore
import SwiftUI

// MARK: - The one button

/// Every control in the island is this button, so every control behaves the same: the pointer
/// turns into a hand over it, it lightens under the pointer, and it gives way the moment it is
/// pressed. A new control is built by giving this one a shape and a label — never by writing
/// hover and pointer handling again.
struct IslandButton<Outline: Shape, Label: View>: View {
    private let outline: Outline
    private let help: LocalizedStringKey?
    private let action: () -> Void
    private let label: Label

    /// - Parameters:
    ///   - outline: the control's shape: what lights up, and what can be clicked.
    ///   - help: what it does, for the tooltip and for VoiceOver.
    init(_ outline: Outline, help: LocalizedStringKey? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.outline = outline
        self.help = help
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(action: action) {
            label.islandHover(outline)
        }
        .buttonStyle(PressFeedback())
        .help(help.map { Text($0) } ?? Text(verbatim: ""))
    }
}

extension View {
    /// What makes something in the island read as clickable: a hand for a pointer and a light
    /// wash over its shape while the pointer is on it. `IslandButton` applies it; use it directly
    /// only for a control that can't be a button (a menu).
    func islandHover(_ outline: some Shape) -> some View {
        modifier(IslandHover(outline: outline))
    }
}

private struct IslandHover<Outline: Shape>: ViewModifier {
    let outline: Outline
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay { outline.fill(.white.opacity(hovering ? 0.14 : 0)).allowsHitTesting(false) }
            .contentShape(outline)
            .background { PointerArea(hovering: $hovering) }
            .pointerStyle(.link)
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// Knows when the pointer is over a control, and shows the hand.
///
/// SwiftUI's own hover only reports while the app is active — and Daydream, living in the menu
/// bar and the notch, almost never is. An AppKit tracking area can be told to work always.
private struct PointerArea: NSViewRepresentable {
    @Binding var hovering: Bool

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onChange = { hovering = $0 }
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.onChange = { hovering = $0 }
    }

    final class TrackingView: NSView {
        var onChange: ((Bool) -> Void)?
        private var inside = false

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        // It only watches; clicks belong to the button in front of it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func mouseEntered(with event: NSEvent) { set(true) }
        override func mouseExited(with event: NSEvent) { set(false) }
        override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }

        // A control that disappears under the pointer (the island closing) must not leave the hand behind.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { set(false) }
        }

        private func set(_ now: Bool) {
            guard now != inside else { return }
            inside = now
            if now { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            onChange?(now)
        }
    }
}

/// Lets Daydream set the pointer although it is never the active app.
///
/// macOS takes the pointer's shape from the frontmost app only; a tracking area in the island still
/// reports the pointer, but the hand it sets is thrown away. The window server has a switch for
/// this, which is not public API (menu bar and notch apps rely on it): a Mac App Store build would
/// have to leave it out, and the island would then show the arrow.
enum BackgroundPointer {
    static func allow() {
        let connection = defaultConnection()
        if setConnectionProperty(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue) != 0 {
            Diagnostics.note("pointer: the window server refused background cursors")
        }
    }

    @_silgen_name("_CGSDefaultConnection")
    private static func defaultConnection() -> Int32

    @_silgen_name("CGSSetConnectionProperty")
    private static func setConnectionProperty(_ connection: Int32, _ target: Int32, _ key: CFString, _ value: CFTypeRef) -> Int32
}

// MARK: - The island's controls, each built on the one button

/// A softly squared control: the whole tile is the target.
struct TileButton: View {
    var symbol: String
    var label: LocalizedStringKey
    /// Lighter grey when the feature is on, darker when off.
    var on = true
    /// A fixed colour for the controls that end or take a call: red to leave or decline, green to accept.
    var tint: Color?
    /// The label written beside the symbol, for answers that need their words ("Decline", "Accept").
    var showsLabel = false
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        IslandButton(RoundedRectangle(cornerRadius: NotchModel.innerRadius, style: .continuous), help: label, action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace.magic(fallback: .downUp.wholeSymbol)))
                    // The same small nod for every tile, so each toggle visibly registers.
                    .symbolEffect(.bounce.down.wholeSymbol, options: .speed(1.5), value: reduceMotion ? false : on)
                    .font(.system(size: 15, weight: .semibold))
                if showsLabel {
                    Text(label).font(.system(size: 13.5, weight: .semibold))
                }
            }
            .foregroundStyle(.white.opacity(tint != nil || on ? 1 : 0.55))
            .frame(maxWidth: .infinity)
            .frame(height: NotchModel.tileHeight)
            .background(tint ?? Color.white.opacity(on ? 0.2 : 0.09), in: RoundedRectangle(cornerRadius: NotchModel.innerRadius, style: .continuous))
            // Muted or not must read as a change of state, not a flicker.
            .animation(.easeOut(duration: 0.15), value: on)
            .animation(.spring(response: 0.3, dampingFraction: 1), value: symbol)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(on && tint == nil ? .isSelected : [])
    }
}

/// A word in a capsule: the answers to a question the island asks (accept, decline, install).
struct PillButton: View {
    enum Size { case small, regular }

    var title: LocalizedStringKey
    var fill: Color
    var size = Size.small
    var action: () -> Void

    var body: some View {
        IslandButton(Capsule(), action: action) {
            Text(title)
                .font(.system(size: size == .small ? 11 : 12.5, weight: .semibold))
                .padding(.horizontal, size == .small ? 10 : 14)
                .frame(height: size == .small ? 22 : 30)
                .fixedSize()
                .background(fill, in: Capsule())
        }
    }
}

/// Bare glyph control that fits in the strip beside the notch.
struct StripButton: View {
    var symbol: String
    var color: Color
    /// A solid colour for the one control that ends the call; otherwise a faint grey.
    var fill: Color?
    /// The call-ending control is a capsule and a little wider; the rest are small squares.
    var wide = false
    var help: LocalizedStringKey
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        IslandButton(RoundedRectangle(cornerRadius: wide ? 11 : 8, style: .continuous), help: help, action: action) {
            Image(systemName: symbol)
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace.magic(fallback: .downUp.wholeSymbol)))
                .font(.system(size: wide ? 11 : 12, weight: wide ? .bold : .semibold))
                .foregroundStyle(color)
                .animation(.spring(response: 0.3, dampingFraction: 1), value: symbol)
                .frame(width: wide ? 38 : 28, height: 22)
                // A faint backing shows it can be clicked.
                .background(fill ?? .white.opacity(0.12), in: RoundedRectangle(cornerRadius: wide ? 11 : 8, style: .continuous))
        }
        .accessibilityLabel(help)
    }
}

/// Controls answer the moment they are pressed, not when the click completes.
struct PressFeedback: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
