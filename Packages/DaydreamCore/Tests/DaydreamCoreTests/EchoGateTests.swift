import Foundation
import Testing
@testable import DaydreamCore

@Suite("EchoGate")
struct EchoGateTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 20_000)
    func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    /// A gate that is speaking since `t0` (playback started at `t0`).
    func speakingGate() -> EchoGate {
        var gate = EchoGate()
        _ = gate.tick(now: t0, speaking: true, level: 0, playbackStartedAt: t0, speechEndedAt: .distantPast, allowInterrupt: true)
        return gate
    }

    func tick(_ gate: inout EchoGate, _ seconds: TimeInterval, speaking: Bool = true, level: Float,
              allowInterrupt: Bool = true, endedAt: Date = .distantPast) -> [EchoGate.Action] {
        gate.tick(now: at(seconds), speaking: speaking, level: level, playbackStartedAt: t0, speechEndedAt: endedAt, allowInterrupt: allowInterrupt)
    }

    @Test func `idle gate does nothing`() {
        var gate = EchoGate()
        #expect(gate.tick(now: t0, speaking: false, level: 1, playbackStartedAt: nil, speechEndedAt: .distantPast, allowInterrupt: true).isEmpty)
        #expect(!gate.userCutIn)
    }

    @Test func `the gate closes when speech starts`() {
        var gate = EchoGate()
        let actions = gate.tick(now: t0, speaking: true, level: 0, playbackStartedAt: nil, speechEndedAt: .distantPast, allowInterrupt: true)
        #expect(actions == [.closeGate])
        // Only on the edge.
        #expect(gate.tick(now: at(0.08), speaking: true, level: 0, playbackStartedAt: nil, speechEndedAt: .distantPast, allowInterrupt: true).isEmpty)
    }

    @Test func `loud input during the first 0.7 s is learned as echo`() {
        var gate = EchoGate()
        _ = gate.tick(now: t0, speaking: true, level: 0, playbackStartedAt: t0, speechEndedAt: .distantPast, allowInterrupt: true)
        for step in 1...8 {
            #expect(tick(&gate, Double(step) * 0.08, level: 0.5).isEmpty)  // up to 0.64 s
        }
        // echoLevel is now 0.5 (times decay), so 0.5 is not far above it.
        #expect(tick(&gate, 0.8, level: 0.5).isEmpty)
        #expect(tick(&gate, 0.88, level: 0.5).isEmpty)
        #expect(tick(&gate, 0.96, level: 0.5).isEmpty)
        #expect(!gate.userCutIn)
    }

    @Test func `three loud ticks above the threshold open the gate with replay`() {
        var gate = speakingGate()
        for step in 1...9 { _ = tick(&gate, Double(step) * 0.08, level: 0.001) }  // learn quiet echo until 0.72 s
        #expect(tick(&gate, 0.80, level: 0.01).isEmpty)
        #expect(tick(&gate, 0.88, level: 0.01).isEmpty)
        #expect(tick(&gate, 0.96, level: 0.01) == [.openGate(replayingRecent: true), .userCutIn])
        #expect(gate.userCutIn)
        // Once cut in, nothing more happens while the voice goes on.
        #expect(tick(&gate, 1.04, level: 0.01).isEmpty)
    }

    @Test func `the threshold is the larger of 2.2 times the echo level and 0.006`() {
        var gate = speakingGate()
        // Learn an echo level of 0.01 during the first 0.7 s: threshold becomes 0.022.
        for step in 1...8 { _ = tick(&gate, Double(step) * 0.08, level: 0.01) }
        for step in 9...20 { #expect(tick(&gate, Double(step) * 0.08, level: 0.02).isEmpty) }
        #expect(!gate.userCutIn)

        // A fresh gate that learned no echo: 0.006 is not above the floor, but it is learned as echo,
        // which raises the threshold to 0.0132.
        var learner = speakingGate()
        for step in 1...9 { _ = tick(&learner, Double(step) * 0.08, level: 0) }
        #expect(tick(&learner, 0.80, level: 0.006).isEmpty)
        for step in 11...20 { #expect(tick(&learner, Double(step) * 0.08, level: 0.013).isEmpty) }
        #expect(!learner.userCutIn)

        var quiet = speakingGate()
        for step in 1...9 { _ = tick(&quiet, Double(step) * 0.08, level: 0) }
        #expect(tick(&quiet, 0.80, level: 0.0061).isEmpty)
        #expect(tick(&quiet, 0.88, level: 0.0061).isEmpty)
        #expect(tick(&quiet, 0.96, level: 0.0061) == [.openGate(replayingRecent: true), .userCutIn])
    }

    @Test func `a quiet tick resets the loud counter`() {
        var gate = speakingGate()
        for step in 1...9 { _ = tick(&gate, Double(step) * 0.08, level: 0) }
        #expect(tick(&gate, 0.80, level: 0.05).isEmpty)
        #expect(tick(&gate, 0.88, level: 0.05).isEmpty)
        #expect(tick(&gate, 0.96, level: 0).isEmpty)
        #expect(tick(&gate, 1.04, level: 0.05).isEmpty)
        #expect(tick(&gate, 1.12, level: 0.05).isEmpty)
        #expect(tick(&gate, 1.20, level: 0.05) == [.openGate(replayingRecent: true), .userCutIn])
    }

    @Test func `no cut-in when interrupting is not allowed`() {
        var gate = speakingGate()
        for step in 1...9 { _ = tick(&gate, Double(step) * 0.08, level: 0) }
        for step in 10...30 { #expect(tick(&gate, Double(step) * 0.08, level: 0.5, allowInterrupt: false).isEmpty) }
        #expect(!gate.userCutIn)
        // Loud ticks were still counted: switching it on cuts in at the next loud tick.
        #expect(tick(&gate, 2.5, level: 0.5) == [.openGate(replayingRecent: true), .userCutIn])
    }

    @Test func `a missing playback start disables detection`() {
        var gate = EchoGate()
        for step in 0..<20 {
            #expect(gate.tick(now: at(Double(step) * 0.08 + 1), speaking: true, level: 0.5, playbackStartedAt: nil, speechEndedAt: .distantPast, allowInterrupt: true).filter { $0 != .closeGate }.isEmpty)
        }
        #expect(!gate.userCutIn)
    }

    @Test func `the gate reopens without replay 0.25 s after speech ended`() {
        var gate = speakingGate()
        _ = tick(&gate, 1, level: 0)
        let ended = at(2)
        #expect(tick(&gate, 2.0, speaking: false, level: 0, endedAt: ended).isEmpty)
        #expect(tick(&gate, 2.25, speaking: false, level: 0, endedAt: ended).isEmpty)
        #expect(tick(&gate, 2.26, speaking: false, level: 0, endedAt: ended) == [.openGate(replayingRecent: false)])
        #expect(tick(&gate, 2.34, speaking: false, level: 0, endedAt: ended).isEmpty)
    }

    @Test func `the gate reopens at once when speech ended long ago`() {
        var gate = speakingGate()
        #expect(tick(&gate, 5, speaking: false, level: 0, endedAt: at(1)) == [.openGate(replayingRecent: false)])
    }

    @Test func `after a cut-in no tail reopen is needed and the flag resets with the next speech`() {
        var gate = speakingGate()
        for step in 1...9 { _ = tick(&gate, Double(step) * 0.08, level: 0) }
        for step in 10...12 { _ = tick(&gate, Double(step) * 0.08, level: 0.5) }
        #expect(gate.userCutIn)
        #expect(tick(&gate, 2, speaking: false, level: 0, endedAt: at(1.9)).isEmpty)
        #expect(tick(&gate, 3, speaking: false, level: 0, endedAt: at(1.9)).isEmpty)
        #expect(gate.userCutIn)
        let restart = gate.tick(now: at(10), speaking: true, level: 0, playbackStartedAt: at(10), speechEndedAt: at(1.9), allowInterrupt: true)
        #expect(restart == [.closeGate])
        #expect(!gate.userCutIn)
    }

    @Test func `restarting speech during the tail closes the gate without opening it`() {
        var gate = speakingGate()
        _ = tick(&gate, 1, level: 0)
        #expect(tick(&gate, 1.1, speaking: false, level: 0, endedAt: at(1.05)).isEmpty)
        let actions = gate.tick(now: at(1.2), speaking: true, level: 0, playbackStartedAt: at(1.2), speechEndedAt: at(1.05), allowInterrupt: true)
        #expect(actions == [.closeGate])
        // The pending tail was cancelled: no late openGate.
        #expect(gate.tick(now: at(1.5), speaking: true, level: 0, playbackStartedAt: at(1.2), speechEndedAt: at(1.05), allowInterrupt: true).isEmpty)
    }

    @Test func `the echo level forgets old peaks slowly`() {
        var gate = speakingGate()
        // A burst of 0.1 during learning, then silence for a long time: the threshold decays to the 0.006 floor.
        for step in 1...8 { _ = tick(&gate, Double(step) * 0.08, level: 0.1) }
        for step in 9...400 { _ = tick(&gate, Double(step) * 0.08, level: 0) }
        // 0.1 * 0.985^n drops below 0.006 / 2.2 after about 240 ticks; 0.007 now counts as loud.
        _ = tick(&gate, 33, level: 0.007)
        _ = tick(&gate, 33.08, level: 0.007)
        #expect(tick(&gate, 33.16, level: 0.007) == [.openGate(replayingRecent: true), .userCutIn])
    }
}
