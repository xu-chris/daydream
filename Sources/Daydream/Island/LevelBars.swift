@preconcurrency import AVFoundation
import DaydreamCore
import SwiftUI

struct LevelBars: View {
    enum Mode: Equatable {
        /// The user's microphone, 0…1.
        case microphone(Float)
        /// The voice is composing its answer: a wave runs through the bars.
        case thinking
        /// The agent is busy in the background; each kind of work moves differently.
        case working(CallManager.AgentActivity)
        /// The other side is speaking: the bars show its voice as it plays, low to high.
        case speaking
    }

    var mode: Mode
    /// While it speaks: the voice's four bands at this moment (see `VoiceMeter`), read on every
    /// frame — the bars follow the sound itself, not a value handed on now and then.
    var voice: () -> SIMD4<Float> = { .zero }
    private let weights: [CGFloat] = [0.55, 1, 0.75, 0.4]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let speaking = mode == .speaking
        // The voice is real sound, like the microphone, so it moves even with Reduce Motion on.
        let animated: Bool = switch mode {
        case .microphone: false
        case .speaking: true
        default: !reduceMotion
        }
        TimelineView(.animation(minimumInterval: speaking ? 1 / 60 : 1 / 30, paused: !animated)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let bands = speaking ? voice() : .zero
            HStack(spacing: 2.5) {
                ForEach(weights.indices, id: \.self) { index in
                    // The voice's bands, the middle ones carrying the most, as a waveform display does.
                    let height = speaking ? 3 + 12 * weights[index] * CGFloat(bands[index]) : height(of: index, at: time)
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
        case .speaking:
            return 3   // drawn from `voice` in `body`
        }
    }
}

/// The little light beside the timer: steady on air, breathing while a reply is on its way.
struct StatusDot: View {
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

/// Everything about the state of the call, beside the notch: on air, how long, and whether the
/// other side is busy (the bars move while it thinks or speaks). A view of its own because it
/// follows the microphone's level many times a second — the rest of the island need not.
struct CallStatus: View {
    let call: CallManager

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(color: call.muted ? .white.opacity(0.35) : Theme.hangUp, pulsing: call.thinking || call.agentWorking)
            timer
            LevelBars(mode: call.claudeSpeaking ? .speaking
                // The moment you make a sound the bars are yours again, whatever was running.
                : call.userTalking || call.userAudible ? .microphone(call.muted ? 0 : call.micLevel)
                : call.thinking ? .thinking
                : call.agentActivity.map { .working($0) } ?? .microphone(call.muted ? 0 : call.micLevel),
                voice: { call.voiceBands() })
        }
        .help(call.muted ? "Muted" : activityLabel)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("On a call with \(call.peerName): \(activityLabel)")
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
    private var timer: some View {
        if let start = call.startedAt {
            // Minutes only ("61:05"): the space beside the notch is measured for five characters.
            Text(timerInterval: start...Date.distantFuture, countsDown: false, showsHours: false)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize()
        }
    }
}
