import Testing
@testable import DaydreamCore

@Suite struct ChimeSynthTests {
    private func peak(_ values: [Float]) -> Float { values.map { abs($0) }.max() ?? 0 }

    @Test(arguments: ChimeSynth.Sound.allCases)
    func `every sound is audible, never clips and ends in silence`(sound: ChimeSynth.Sound) {
        let stereo = ChimeSynth.stereo(for: sound)
        #expect(stereo.left.count == stereo.right.count)
        for channel in [stereo.left, stereo.right] {
            #expect(peak(channel) > 0.01)
            #expect(peak(channel) < 0.3)
            #expect(channel.allSatisfy { $0.isFinite })
            #expect(abs(channel.last ?? 1) < 0.001)
            #expect(abs(channel.first ?? 1) < 0.001)
        }
    }

    @Test(arguments: ChimeSynth.Sound.allCases)
    func `the two channels differ but survive being summed to one speaker`(sound: ChimeSynth.Sound) {
        let stereo = ChimeSynth.stereo(for: sound)
        #expect(stereo.left != stereo.right)
        // Mono compatibility: summing must not cancel the sound.
        let mono = ChimeSynth.samples(for: sound)
        #expect(peak(mono) > 0.6 * max(peak(stereo.left), peak(stereo.right)))
    }

    @Test func `the ring fits inside its three second loop`() {
        #expect(Double(ChimeSynth.stereo(for: .incomingRing).left.count) / 44_100 < 2.8)
        #expect(Double(ChimeSynth.stereo(for: .outgoingRing).left.count) / 44_100 < 2.8)
    }

    @Test func `status sounds are shorter and quieter than call sounds`() {
        let connected = ChimeSynth.stereo(for: .connected), sent = ChimeSynth.stereo(for: .sent), captured = ChimeSynth.stereo(for: .captured)
        #expect(peak(sent.left) < peak(connected.left))
        #expect(peak(captured.left) < peak(sent.left))
        #expect(sent.left.count < connected.left.count)
        #expect(captured.left.count < sent.left.count)
    }

    @Test func `a sound is the same every time`() {
        #expect(ChimeSynth.stereo(for: .connected).left == ChimeSynth.stereo(for: .connected).left)
    }
}
