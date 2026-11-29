@preconcurrency import AVFoundation
import DaydreamCore
import SwiftUI

/// A softly squared control: the whole tile is the target.
struct TileButton: View {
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
struct PillButton: View {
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
struct StripButton: View {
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
