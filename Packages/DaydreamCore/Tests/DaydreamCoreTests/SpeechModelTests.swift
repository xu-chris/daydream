import Testing
@testable import DaydreamCore

@Suite("Which recogniser hears the user")
struct RecognitionTests {
    @Test func `apple's is the default and what anything unknown falls back to`() {
        #expect(Recognition(storedValue: nil) == .apple)
        #expect(Recognition(storedValue: "parakeet") == .apple)
        #expect(Recognition(storedValue: "nemotron") == .nemotron)
        #expect(Recognition(storedValue: "whisper") == .whisper)
    }

    @Test func `only the downloaded ones need a model`() {
        #expect(Recognition.apple.model == nil)
        #expect(Recognition.nemotron.model == .nemotron)
        #expect(Recognition.whisper.model == .whisper)
    }

    @Test func `each model is pinned to one revision and one file`() {
        for model in SpeechModel.all {
            #expect(model.url.absoluteString.hasPrefix("https://huggingface.co/"))
            #expect(model.url.lastPathComponent == model.fileName)
            #expect(model.url.absoluteString.contains("/resolve/main/") == false)
            #expect(model.sha256.count == 64 && model.sha256.allSatisfy(\.isHexDigit))
            #expect(model.bytes > 100_000_000)
        }
        #expect(Set(SpeechModel.all.map(\.id)).count == SpeechModel.all.count)
    }
}

@Suite("A download in parts")
struct ByteRangesTests {
    @Test func `the parts cover every byte once, in order`() {
        let total: Int64 = 751_094_240
        let ranges = ByteRanges.split(total: total, parts: 8)
        #expect(ranges.count == 8)
        #expect(ranges.first?.lowerBound == 0)
        #expect(ranges.last?.upperBound == total - 1)
        for (a, b) in zip(ranges, ranges.dropFirst()) { #expect(a.upperBound + 1 == b.lowerBound) }
        #expect(ranges.reduce(0) { $0 + Int64($1.count) } == total)
    }

    @Test func `a small file is not cut into tiny parts`() {
        #expect(ByteRanges.split(total: 20 << 20, parts: 8).count == 2)
        #expect(ByteRanges.split(total: 1000, parts: 8) == [0 ... 999])
    }

    @Test func `nothing to fetch gives no parts`() {
        #expect(ByteRanges.split(total: 0, parts: 8).isEmpty)
    }
}

@Suite("Whisper's window")
struct WhisperWindowTests {
    @Test func `a short turn gets the smallest window that measured as accurate`() {
        #expect(WhisperWindow.audioContext(seconds: 0.5) == 512)
        #expect(WhisperWindow.audioContext(seconds: 9) == 512)
    }

    @Test func `a longer turn gets a second of room on top of its length`() {
        #expect(WhisperWindow.audioContext(seconds: 12) == 650)
        #expect(WhisperWindow.audioContext(seconds: 20.01) == 1051)
    }

    @Test func `from about 29 seconds on Whisper takes its whole window`() {
        #expect(WhisperWindow.audioContext(seconds: 28.9) == 1495)
        #expect(WhisperWindow.audioContext(seconds: 29) == 0)
        #expect(WhisperWindow.audioContext(seconds: 95) == 0)
    }
}

@Suite("The audio of a finished turn")
struct TurnAudioTests {
    /// One second at a sample rate of 10, which keeps the numbers readable.
    private func audio() -> TurnAudio { TurnAudio(sampleRate: 10, memory: 60) }

    private func sound(_ count: Int, _ value: Float = 0.5) -> [Float] { Array(repeating: value, count: count) }
    private func silence(_ count: Int) -> [Float] { Array(repeating: 0, count: count) }

    @Test func `the echo gate's silence is cut from both ends, down to the padding`() {
        var turn = audio()
        turn.append(silence(30) + sound(20) + silence(30))
        let taken = turn.take(from: nil, padding: 0.3)
        #expect(taken.count == 3 + 20 + 3)
        #expect(taken.first == 0 && taken[3] == 0.5)
    }

    @Test func `it starts where the first word was said, less the padding`() {
        var turn = audio()
        turn.append(sound(100, 0.1) + sound(20, 0.9))
        let taken = turn.take(from: 10, padding: 0.5)
        #expect(taken.count == 25)
        #expect(taken.prefix(5).allSatisfy { $0 == 0.1 })
    }

    @Test func `the next turn never reaches back into the one before`() {
        var turn = audio()
        turn.append(sound(20, 0.1))
        _ = turn.take(from: nil)
        turn.append(sound(10, 0.9))
        #expect(turn.take(from: 0) == sound(10, 0.9))
    }

    @Test func `a turn of nothing but silence is empty`() {
        var turn = audio()
        turn.append(silence(40))
        #expect(turn.take(from: nil).isEmpty)
        #expect(turn.take(from: nil).isEmpty)
    }

    @Test func `old audio is forgotten, and positions keep counting`() {
        var turn = TurnAudio(sampleRate: 10, memory: 10)
        turn.append(sound(200, 0.1))
        #expect(turn.end == 200)
        #expect(turn.samples.count <= 10 * 10 + 5 * 10)
        turn.append(sound(10, 0.9))
        #expect(turn.take(from: 20) == sound(3, 0.1) + sound(10, 0.9))
    }
}
