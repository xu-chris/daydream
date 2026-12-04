@preconcurrency import AVFoundation
import DaydreamCore
import SwiftUI

/// What is being said, hanging below the island: your words, the answer, and what the assistant
/// is busy with. A view of its own so that a streamed word redraws these bubbles and nothing else.
struct Captions: View {
    let call: CallManager
    /// The space between two bubbles, and between the island and the first: one rhythm all the way down.
    static let gap: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Messages rise into place from below, the way a chat's do, and carry on upward when
    /// they go. With Reduce Motion, they fade instead of travelling.
    private var riseIn: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .move(edge: .bottom)),
            removal: .opacity.combined(with: .move(edge: .top))
        )
    }

    /// The conversation as message bubbles: theirs on the left, yours on the right.
    var body: some View {
        // In the order things happen: what you said, then the answer — or, until there is
        // one, a sign that it is on its way. While you talk, the previous answer steps aside.
        let showsAnswer = !call.claudeCaption.isEmpty && !call.userTalking && !call.thinking
        return VStack(spacing: Self.gap) {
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
            .floatingBelowIsland()
            .frame(maxWidth: .infinity, alignment: .center)
            .transition(riseIn)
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
        .floatingBelowIsland()
        .frame(maxWidth: .infinity, alignment: .center)
        .transition(riseIn)
        .animation(.easeOut(duration: 0.15), value: workLabel)
        .accessibilityLabel(Text("\(call.peerName): \(Text(workLabel))"))
    }

    private var workLabel: LocalizedStringKey {
        call.agentActivityLabel.isEmpty ? (call.agentActivity ?? .working).label : .verbatim(call.agentActivityLabel)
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
            .floatingBelowIsland()
            // Centred under the island, so they stay put instead of drifting to one side.
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 20)
            .transition(riseIn)
            // The bubble grows into its new size as words arrive, instead of jumping to it.
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 1), value: text)
            .accessibilityLabel(mine ? Text("You: \(text)") : Text("\(call.peerName): \(text)"))
    }
}

/// A message bubble with the small tail of a chat app: yours points right, theirs left.
/// One continuous outline, as in Messages: the side runs down into the tail's tip, and the
/// underside curves back into the bottom edge.
struct BubbleShape: Shape {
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
struct SoftReveal: TextRenderer, Animatable {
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

extension CallManager.AgentActivity {
    /// What the chat is doing, in a few words, when it hasn't put it in its own.
    var label: LocalizedStringKey {
        switch self {
        case .thinking: "Thinking it through…"
        case .searching: "Searching…"
        case .reading: "Reading…"
        case .building: "Building…"
        case .working: "Working on it…"
        }
    }
}
