import Foundation
import Testing
@testable import DaydreamCore

@Suite struct VoiceMeterTests {
    private let rate = 48_000.0

    private func tone(_ frequency: Double, seconds: Double, level: Double = 0.3) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(level * sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    private func loudestBand(_ levels: SIMD4<Float>, in meter: VoiceMeter, at frame: Int) -> Int {
        // Compared raw, before each band is set against its own peak.
        let raw = meter.bands[frame / meter.window]
        return (0..<4).max { raw[$0] < raw[$1] }!
    }

    @Test func `a low tone moves the left bar and a high one the right`() {
        var low = VoiceMeter(sampleRate: rate)
        low.append(tone(220, seconds: 0.3))
        #expect(loudestBand(low.levels(atFrame: 9_600), in: low, at: 9_600) == 0)

        var high = VoiceMeter(sampleRate: rate)
        high.append(tone(3_200, seconds: 0.3))
        #expect(loudestBand(high.levels(atFrame: 9_600), in: high, at: 9_600) == 3)
    }

    @Test func `the bars stay between nothing and full`() {
        var meter = VoiceMeter(sampleRate: rate)
        meter.append(tone(550, seconds: 0.2, level: 0.05) + tone(550, seconds: 0.2, level: 0.9))
        for frame in stride(from: 0, to: meter.frames, by: 480) {
            let levels = meter.levels(atFrame: frame)
            for band in 0..<4 { #expect(levels[band] >= 0 && levels[band] <= 1) }
        }
        // The loud part reaches the top; the quiet part, far below it, stays low.
        #expect(meter.levels(atFrame: 14_400)[1] > 0.95)
        #expect(meter.levels(atFrame: 4_800)[1] < 0.5)
    }

    @Test func `silence the player sat through keeps the timeline the player's`() {
        var meter = VoiceMeter(sampleRate: rate)
        meter.append(tone(550, seconds: 0.2))
        meter.appendSilence(frames: 14_400)   // 0.3 s with nothing to play
        meter.append(tone(550, seconds: 0.2))
        #expect(meter.frames == 33_600)
        // In the middle of the gap the bars are down; after it, the voice is back.
        #expect(meter.levels(atFrame: 9_600 + 9_600)[1] == 0)
        #expect(meter.levels(atFrame: 24_000 + 4_800)[1] > 0.9)
    }

    @Test func `a bar falls over a tenth of a second rather than at once`() {
        var meter = VoiceMeter(sampleRate: rate)
        meter.append(tone(550, seconds: 0.2))
        meter.appendSilence(frames: 9_600)
        let end = 9_600
        let justAfter = meter.levels(atFrame: end + 960)[1]
        let later = meter.levels(atFrame: end + 3_840)[1]
        #expect(justAfter > 0.7)
        #expect(later < justAfter)
        #expect(meter.levels(atFrame: end + 7_200)[1] == 0)
    }

    @Test func `nothing shows before playback or after the end`() {
        var meter = VoiceMeter(sampleRate: rate)
        meter.append(tone(550, seconds: 0.1))
        #expect(meter.levels(atFrame: -100) == .zero)
        #expect(meter.levels(atFrame: 48_000) == .zero)
        #expect(meter.loudness(atFrame: 48_000) == 0)
    }
}
