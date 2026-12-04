import Testing
@testable import DaydreamCore

@Suite("Timed ring")
struct TimedRingTests {
    private func ring(_ times: [Double], span: Double = 2) -> TimedRing<Double> {
        var ring = TimedRing<Double>(span: span)
        for time in times { ring.append(time, at: time) }
        return ring
    }

    @Test func `the sample closest to the moment`() {
        let ring = ring([10, 10.1, 10.2, 10.3])
        #expect(ring.nearest(to: 10.14) == 10.1)
        #expect(ring.nearest(to: 10.16) == 10.2)
    }

    @Test func `before the ring begins the oldest, after it ends the newest`() {
        let ring = ring([10, 10.1, 10.2])
        #expect(ring.nearest(to: 3) == 10)
        #expect(ring.nearest(to: 20) == 10.2)
    }

    @Test func `an empty ring has nothing`() {
        #expect(TimedRing<Double>(span: 2).nearest(to: 1) == nil)
    }

    @Test func `samples older than the span are forgotten`() {
        let ring = ring([10, 11, 12, 12.5], span: 2)
        #expect(ring.samples.map(\.time) == [11, 12, 12.5])
    }

    @Test func `samples closer than the spacing aren't wanted`() {
        var ring = TimedRing<Double>(span: 2, spacing: 0.1)
        #expect(ring.wants(at: 5))
        ring.append(5, at: 5)
        #expect(!ring.wants(at: 5.05))
        #expect(ring.wants(at: 5.15))
    }

    @Test func `removing everything empties it`() {
        var ring = ring([1, 2])
        ring.removeAll()
        #expect(ring.isEmpty)
        #expect(ring.nearest(to: 1) == nil)
    }
}
