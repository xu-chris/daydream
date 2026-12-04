import Testing
@testable import DaydreamCore

/// Floating point sums are off in the last digit; a millisecond is far below what matters here.
private func roughly(_ a: Double?, _ b: Double) -> Bool {
    guard let a else { return false }
    return abs(a - b) < 0.001
}

private func roughly(_ a: Range<Double>?, _ b: Range<Double>) -> Bool {
    roughly(a?.lowerBound, b.lowerBound) && roughly(a?.upperBound, b.upperBound)
}

@Suite("When the pointing word was said")
struct PointingWordTimeTests {
    @Test func `a run of its own gives the word that run's time`() {
        let runs = [TimedRun("Look ", audio: 0.0..<0.3), TimedRun("here", audio: 0.4..<0.7)]
        #expect(roughly(Deixis.lastPointingWord(in: runs), 0.4..<0.7))
    }

    @Test func `spaces at either end of a run take no time`() {
        let runs = [TimedRun("Look", audio: 0.0..<0.3), TimedRun(" here ", audio: 0.4..<0.7)]
        #expect(roughly(Deixis.lastPointingWord(in: runs), 0.4..<0.7))
    }

    @Test func `the last of several pointing words`() {
        let runs = [
            TimedRun("Put it ", audio: 0.0..<0.4), TimedRun("here ", audio: 0.5..<0.8),
            TimedRun("and ", audio: 0.8..<1.0), TimedRun("there.", audio: 1.1..<1.5),
        ]
        #expect(roughly(Deixis.lastPointingWord(in: runs)?.lowerBound, 1.1))
    }

    @Test func `a run holding several words shares its time out by length`() {
        let runs = [TimedRun("look here", audio: 1.0..<1.9)]
        #expect(roughly(Deixis.lastPointingWord(in: runs), 1.5..<1.9))
    }

    @Test func `a word cut across two runs starts in the first and ends in the second`() {
        let runs = [TimedRun("look ", audio: 0.0..<0.3), TimedRun("he", audio: 0.4..<0.5), TimedRun("re", audio: 0.5..<0.7)]
        #expect(roughly(Deixis.lastPointingWord(in: runs), 0.4..<0.7))
    }

    @Test func `german and capitalised pointing words count`() {
        let runs = [TimedRun("Schau ", audio: 0.0..<0.3), TimedRun("Da", audio: 0.3..<0.5), TimedRun("!", audio: 0.5..<0.5)]
        #expect(roughly(Deixis.lastPointingWord(in: runs), 0.3..<0.5))
    }

    @Test(arguments: [
        [TimedRun]([]),
        [TimedRun("nothing to see", audio: 0..<1)],
        [TimedRun("hereby I declare", audio: 0..<1)],
    ])
    func `no pointing word, no time`(runs: [TimedRun]) {
        #expect(Deixis.lastPointingWord(in: runs) == nil)
    }

    @Test func `no time when the word's run has none`() {
        let runs = [TimedRun("look ", audio: 0.0..<0.3), TimedRun("here")]
        #expect(Deixis.lastPointingWord(in: runs) == nil)
    }
}

@Suite("Audio timeline")
struct AudioTimelineTests {
    /// Feeds `count` buffers of 0.1 s, recorded one after the other from `start`.
    private func feed(_ timeline: inout AudioTimeline, _ count: Int, from start: Double, drift: Double = 0) {
        for index in 0..<count {
            timeline.append(duration: 0.1, recordedAt: start + Double(index) * (0.1 + drift))
        }
    }

    @Test func `unbroken audio maps straight back from the start of the stream`() {
        var timeline = AudioTimeline()
        feed(&timeline, 20, from: 100)
        #expect(roughly(timeline.recordedAt(audio: 0), 100))
        #expect(roughly(timeline.recordedAt(audio: 1.55), 101.55))
        #expect(timeline.stretches.count == 1)
        #expect(roughly(timeline.handedOver, 2))
    }

    @Test func `the few samples a resampler holds back don't break a stretch`() {
        var timeline = AudioTimeline()
        feed(&timeline, 20, from: 100, drift: 0.0003)
        #expect(timeline.stretches.count == 1)
    }

    @Test func `muted audio is skipped, so later words keep their real time`() {
        var timeline = AudioTimeline()
        feed(&timeline, 5, from: 100)
        // Muted for two seconds: nothing handed over.
        feed(&timeline, 5, from: 102.5)
        #expect(roughly(timeline.recordedAt(audio: 0.2), 100.2))
        #expect(roughly(timeline.recordedAt(audio: 0.7), 102.7))
    }

    @Test func `replayed preroll maps back to when it was first recorded`() {
        var timeline = AudioTimeline()
        // The gate is closed: silence stands in for each buffer as it is recorded.
        feed(&timeline, 10, from: 100)
        // It opens and hands over the last 0.6 s it held back, on top of that silence …
        feed(&timeline, 6, from: 100.4)
        // … and live audio carries on.
        feed(&timeline, 5, from: 101)
        #expect(roughly(timeline.recordedAt(audio: 0.5), 100.5))
        #expect(roughly(timeline.recordedAt(audio: 1.2), 100.6))
        #expect(roughly(timeline.recordedAt(audio: 1.7), 101.1))
        // The replay and what follows it are recorded without a break: one stretch.
        #expect(timeline.stretches.count == 2)
    }

    @Test func `a time past what was handed over is the end of it`() {
        var timeline = AudioTimeline()
        feed(&timeline, 10, from: 100)
        #expect(roughly(timeline.recordedAt(audio: 5), 101))
    }

    @Test func `nothing handed over, nothing to look up`() {
        #expect(AudioTimeline().recordedAt(audio: 0) == nil)
        var timeline = AudioTimeline()
        feed(&timeline, 1, from: 100)
        #expect(timeline.recordedAt(audio: -1) == nil)
    }

    @Test func `old stretches are forgotten, the newest is kept`() {
        var timeline = AudioTimeline(memory: 1.5)
        feed(&timeline, 10, from: 100)
        feed(&timeline, 10, from: 110)
        feed(&timeline, 10, from: 120)
        #expect(timeline.recordedAt(audio: 0.5) == nil)
        #expect(roughly(timeline.recordedAt(audio: 1.5), 110.5))
        #expect(roughly(timeline.recordedAt(audio: 2.5), 120.5))
        #expect(timeline.stretches.count == 2)

        // The newest stretch stays whole, however long it has grown.
        var long = AudioTimeline(memory: 0.5)
        feed(&long, 10, from: 100)
        #expect(roughly(long.recordedAt(audio: 0.2), 100.2))
    }

    @Test func `empty buffers change nothing`() {
        var timeline = AudioTimeline()
        timeline.append(duration: 0, recordedAt: 50)
        #expect(timeline.stretches.isEmpty)
        #expect(timeline.handedOver == 0)
    }
}
