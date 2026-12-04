import SwiftUI

// The island's words and signs. Like its buttons, each kind exists once: a title looks the
// same wherever the island asks or tells something, a note the same wherever it explains.

/// What the island is saying or asking: "Hello.", "Who is on the other end?", "Daydream 0.4 is ready".
struct IslandTitle: View {
    enum Size {
        /// A greeting: the first thing the island ever says.
        case large
        /// A question or statement with something to decide beneath it.
        case regular
        /// The heading of a list.
        case small
    }

    var text: LocalizedStringKey
    var size = Size.regular

    var body: some View {
        Text(text)
            .font(font)
            .lineLimit(1)
            .frame(height: height, alignment: .leading)
    }

    private var font: Font {
        switch size {
        case .large: .system(size: 28, weight: .bold, design: .rounded)
        case .regular: .system(size: 18, weight: .bold, design: .rounded)
        case .small: .system(size: 13, weight: .semibold)
        }
    }

    /// The room it takes; `NotchModel` sizes the island by these.
    var height: CGFloat { Self.height(size) }

    static func height(_ size: Size) -> CGFloat {
        switch size {
        case .large: 34
        case .regular: 24
        case .small: 18
        }
    }
}

/// A sentence or two under a title: what this is about, in plain words.
struct IslandNote: View {
    var text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(.white.opacity(0.72))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The sign beside the notch that says what the island is about right now: a hand for the
/// welcome, a phone while choosing or calling, an arrow for an update.
struct EarSymbol: View {
    var symbol: String
    var color = Color.white.opacity(0.9)
    /// It breathes while something is under way (calling, connecting).
    var pulsing = false
    /// What it stands for, for the tooltip and VoiceOver; without one it is decoration.
    var label: LocalizedStringKey?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            .symbolEffect(.pulse, options: .repeating, isActive: pulsing && !reduceMotion)
            .frame(width: pulsing ? 38 : 28, height: 22)
            .help(label.map { Text($0) } ?? Text(verbatim: ""))
            .accessibilityLabel(label.map { Text($0) } ?? Text(verbatim: ""))
            .accessibilityHidden(label == nil)
    }
}

extension View {
    /// The soft shadow under what hangs below the island (the speech bubbles), so that it
    /// reads on any window behind it.
    func floatingBelowIsland() -> some View {
        shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }
}
