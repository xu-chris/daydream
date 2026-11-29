import Foundation
import Testing
@testable import DaydreamCore

@Suite("TurnTaker")
struct TurnTakerTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 10_000)
    func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    @Test func `defaults`() {
        let taker = TurnTaker()
        #expect(taker.endOfTurnSilence == 0.7)
        #expect(taker.unfinishedSilence == 1.7)
        #expect(!taker.isMidTurn)
        #expect(taker.currentText.isEmpty)
    }

    // MARK: Accumulation

    @Test func `volatile text replaces earlier volatile text`() {
        var taker = TurnTaker()
        #expect(taker.heard("Hello", isFinal: false, now: t0) == [.userSpoke])
        #expect(taker.heard("Hello world", isFinal: false, now: at(0.1)) == [.userSpoke])
        #expect(taker.currentText == "Hello world")
        #expect(taker.isMidTurn)
    }

    @Test func `final text accumulates and inserts a space only when needed`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello", isFinal: true, now: t0)
        _ = taker.heard("world", isFinal: true, now: at(0.1))
        #expect(taker.currentText == "Hello world")

        var spaced = TurnTaker()
        _ = spaced.heard("Hello ", isFinal: true, now: t0)
        _ = spaced.heard("world", isFinal: true, now: at(0.1))
        #expect(spaced.currentText == "Hello world")

        var leading = TurnTaker()
        _ = leading.heard("Hello", isFinal: true, now: t0)
        _ = leading.heard(" world", isFinal: true, now: at(0.1))
        #expect(leading.currentText == "Hello world")
    }

    @Test func `volatile text follows the finalized text`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello", isFinal: true, now: t0)
        _ = taker.heard(" big world", isFinal: false, now: at(0.1))
        #expect(taker.currentText == "Hello big world")
        _ = taker.heard("Hello big world.", isFinal: true, now: at(0.2))
        // The final text is appended to the earlier final text; the volatile is cleared.
        #expect(taker.currentText == "Hello Hello big world.")
    }

    @Test func `punctuation settling in is not the user talking`() {
        var taker = TurnTaker()
        #expect(taker.heard("Hello world", isFinal: false, now: t0) == [.userSpoke])
        #expect(taker.heard("Hello world.", isFinal: false, now: at(0.2)).isEmpty)
        #expect(taker.heard("Hello, world!", isFinal: true, now: at(0.3)).isEmpty)
    }

    @Test func `text without words is ignored for events but accumulates`() {
        var taker = TurnTaker()
        #expect(taker.heard("...", isFinal: false, now: t0).isEmpty)
        #expect(!taker.isMidTurn)
        #expect(taker.currentText == "...")
        #expect(taker.tick(now: at(10)).isEmpty)
    }

    // MARK: Pointing words

    @Test func `pointing words produce increasing occurrences`() {
        var taker = TurnTaker()
        #expect(taker.heard("look here", isFinal: false, now: t0) == [.userSpoke, .pointingWord(occurrence: 1)])
        #expect(taker.heard("look here and there", isFinal: false, now: at(0.1)) == [.userSpoke, .pointingWord(occurrence: 2)])
        #expect(taker.heard("look here and there too", isFinal: false, now: at(0.2)) == [.userSpoke])
        #expect(taker.heard("look here and there too, hier", isFinal: false, now: at(0.3)) == [.userSpoke, .pointingWord(occurrence: 3)])
    }

    @Test func `a jump over several pointing words reports only the latest occurrence`() {
        var taker = TurnTaker()
        #expect(taker.heard("here and there", isFinal: false, now: t0) == [.userSpoke, .pointingWord(occurrence: 2)])
    }

    @Test func `a pointing word that was re-transcribed away is not captured again`() {
        var taker = TurnTaker()
        _ = taker.heard("look here", isFinal: false, now: t0)
        #expect(taker.heard("look", isFinal: false, now: at(0.1)) == [.userSpoke])
        #expect(taker.heard("look here", isFinal: false, now: at(0.2)) == [.userSpoke])
    }

    // MARK: Echo

    @Test func `discarding echo clears volatile text only`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello", isFinal: true, now: t0)
        _ = taker.heard("echo words", isFinal: false, now: at(0.1))
        taker.discardEcho(isFinal: false)
        #expect(taker.currentText == "Hello")
        taker.discardEcho(isFinal: true)
        #expect(taker.currentText == "Hello")
    }

    // MARK: Finalize request

    @Test func `finalize is requested once after the microphone has been quiet for 0.35 s`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: t0)
        _ = taker.heard("Hello world", isFinal: false, now: t0)
        #expect(taker.tick(now: at(0.30)).isEmpty)
        #expect(taker.tick(now: at(0.40)) == [.requestFinalize])
        #expect(taker.tick(now: at(0.50)).isEmpty)
        #expect(taker.tick(now: at(0.60)).isEmpty)
    }

    @Test func `finalize waits for 0.6 s since the last words when the microphone is not credible`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello world", isFinal: false, now: t0)
        #expect(taker.tick(now: at(0.59)).isEmpty)
        #expect(taker.tick(now: at(0.61)) == [.requestFinalize])
    }

    @Test func `new words allow another finalize request`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello world", isFinal: false, now: t0)
        #expect(taker.tick(now: at(0.7)) == [.requestFinalize])
        _ = taker.heard("Hello world again", isFinal: false, now: at(0.8))
        #expect(taker.tick(now: at(1.0)).isEmpty)
        #expect(taker.tick(now: at(1.5)) == [.requestFinalize])
    }

    @Test func `whitespace-only volatile text is not pending`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello world.", isFinal: true, now: t0)
        _ = taker.heard("   ", isFinal: false, now: at(0.1))
        // Not pending, so no finalize request; the finished sentence completes after 0.7 s of word silence.
        #expect(taker.tick(now: at(0.5)).isEmpty)
        #expect(taker.tick(now: at(0.9)) == [.turnCompleted(text: "Hello world.", forced: false)])
    }

    // MARK: Completion

    @Test func `a finished sentence completes after 0.7 s of microphone silence`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: t0)
        _ = taker.heard("Hello world.", isFinal: true, now: t0)
        #expect(taker.tick(now: at(0.69)).isEmpty)
        #expect(taker.tick(now: at(0.71)) == [.turnCompleted(text: "Hello world.", forced: false)])
        #expect(!taker.isMidTurn)
        #expect(taker.currentText.isEmpty)
        #expect(taker.tick(now: at(3)).isEmpty)
    }

    @Test func `continued voice on the microphone postpones completion`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: t0)
        _ = taker.heard("Hello world.", isFinal: true, now: t0)
        taker.observeMicrophone(rms: 0.05, now: at(0.5))
        #expect(taker.tick(now: at(0.71)).isEmpty)
        #expect(taker.tick(now: at(1.19)).isEmpty)
        #expect(taker.tick(now: at(1.21)) == [.turnCompleted(text: "Hello world.", forced: false)])
    }

    @Test func `an unfinished sentence completes after 1.7 s`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: t0)
        _ = taker.heard("Hello world", isFinal: true, now: t0)
        #expect(taker.tick(now: at(0.8)).isEmpty)
        #expect(taker.tick(now: at(1.69)).isEmpty)
        #expect(taker.tick(now: at(1.71)) == [.turnCompleted(text: "Hello world", forced: false)])
    }

    @Test func `a sentence ending on a connector counts as unfinished`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: t0)
        _ = taker.heard("I think so and.", isFinal: true, now: t0)
        #expect(taker.tick(now: at(0.8)).isEmpty)
        #expect(taker.tick(now: at(1.71)) == [.turnCompleted(text: "I think so and.", forced: false)])
    }

    @Test func `silence thresholds are configurable`() {
        var taker = TurnTaker()
        taker.endOfTurnSilence = 0.2
        _ = taker.heard("Hello world.", isFinal: true, now: t0)
        #expect(taker.tick(now: at(0.21)) == [.turnCompleted(text: "Hello world.", forced: false)])
    }

    @Test func `completion waits while text is pending`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello world.", isFinal: false, now: t0)
        #expect(taker.tick(now: at(0.8)) == [.requestFinalize])
        #expect(taker.tick(now: at(2.0)).isEmpty)
        // The recogniser commits. The words are unchanged, so lastChange stays at t0 and the
        // turn completes on the very next tick.
        _ = taker.heard("Hello world.", isFinal: true, now: at(2.1))
        #expect(taker.tick(now: at(2.2)) == [.turnCompleted(text: "Hello world.", forced: false)])
    }

    // MARK: Microphone credibility

    @Test func `the microphone is not trusted when it claims sound long after the words stopped`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: t0)
        _ = taker.heard("Hello world", isFinal: true, now: t0)
        taker.observeMicrophone(rms: 0.05, now: at(2.4))
        // Credible (0.05 s since voice): not finished.
        #expect(taker.tick(now: at(2.45)).isEmpty)
        // 2.6 s since the words: no longer credible, time since words (2.6 s) decides.
        #expect(taker.tick(now: at(2.6)) == [.turnCompleted(text: "Hello world", forced: false)])
    }

    @Test func `voice from long before the turn does not make the microphone credible`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: at(-10))
        _ = taker.heard("Hello world", isFinal: false, now: t0)
        // Not credible, so the 0.6 s threshold applies instead of 0.35 s.
        #expect(taker.tick(now: at(0.5)).isEmpty)
        #expect(taker.tick(now: at(0.65)) == [.requestFinalize])
    }

    @Test func `voice up to three seconds before the first word still counts`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: at(-2))
        _ = taker.heard("Hello world", isFinal: false, now: t0)
        // Credible: quiet = 2.4 s since voice, so finalize is requested.
        #expect(taker.tick(now: at(0.4)) == [.requestFinalize])
    }

    // MARK: Forced completion

    @Test func `the forced path fires after 5 s without a commit, then ignores text until a final result`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: t0)
        _ = taker.heard("Hello world", isFinal: false, now: t0)
        #expect(taker.tick(now: at(1)) == [.requestFinalize])
        #expect(taker.tick(now: at(4.9)).isEmpty)
        #expect(taker.tick(now: at(5.01)) == [.turnCompleted(text: "Hello world", forced: true)])
        #expect(!taker.isMidTurn)

        #expect(taker.heard("late echo", isFinal: false, now: at(5.1)).isEmpty)
        #expect(taker.currentText.isEmpty)
        #expect(taker.heard("late echo", isFinal: true, now: at(5.2)).isEmpty)
        #expect(taker.currentText.isEmpty)
        // The final result ended the ignoring.
        #expect(taker.heard("New words", isFinal: false, now: at(6)) == [.userSpoke])
        #expect(taker.currentText == "New words")
    }

    @Test func `the forced path can emit the finalize request and the completion in one tick`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello world", isFinal: false, now: t0)
        #expect(taker.tick(now: at(5.5)) == [.requestFinalize, .turnCompleted(text: "Hello world", forced: true)])
    }

    @Test func `discarding echo while ignoring until final ends the ignoring on a final result`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello world", isFinal: false, now: t0)
        _ = taker.tick(now: at(5.5))
        taker.discardEcho(isFinal: false)
        #expect(taker.heard("Still ignored", isFinal: false, now: at(6)).isEmpty)
        taker.discardEcho(isFinal: true)
        #expect(taker.heard("Heard", isFinal: false, now: at(7)) == [.userSpoke])
    }

    // MARK: Reset

    @Test func `reset starts a fresh turn but keeps microphone statistics`() {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: 0.05, now: t0)
        _ = taker.heard("look here", isFinal: true, now: t0)
        taker.reset()
        #expect(!taker.isMidTurn)
        #expect(taker.currentText.isEmpty)
        #expect(taker.lastVoiceAt == t0)
        #expect(taker.heard("look here", isFinal: false, now: at(1)) == [.userSpoke, .pointingWord(occurrence: 1)])
    }

    @Test func `reset clears ignoring until final`() {
        var taker = TurnTaker()
        _ = taker.heard("Hello world", isFinal: false, now: t0)
        _ = taker.tick(now: at(5.5))
        taker.reset()
        #expect(taker.heard("Hello", isFinal: false, now: at(6)) == [.userSpoke])
    }

    // MARK: Microphone

    @Test func `the noise floor follows quiet levels down and drifts up slowly`() {
        var taker = TurnTaker()
        #expect(taker.noiseFloor == 0.002)
        taker.observeMicrophone(rms: 0.001, now: t0)
        #expect(taker.noiseFloor == 0.001)
        taker.observeMicrophone(rms: 0, now: at(0.1))
        #expect(taker.noiseFloor == 0.0003)
        taker.observeMicrophone(rms: 0.001, now: at(0.2))
        #expect(abs(taker.noiseFloor - 0.0003 * 1.01) < 1e-7)
    }

    @Test func `the noise floor is capped`() {
        var taker = TurnTaker()
        // A room that slowly gets louder, always staying under the voice threshold.
        for step in 0..<2000 { taker.observeMicrophone(rms: taker.noiseFloor * 2.5, now: at(Double(step) * 0.08)) }
        #expect(taker.noiseFloor == 0.02)
        #expect(taker.lastVoiceAt == .distantPast)
    }

    @Test(arguments: [
        (Float(0.002), Float(0.005), false),  // floor 0.002: threshold 0.006
        (0.002, 0.007, true),
        (0.0003, 0.005, true),                // quiet room: absolute minimum 0.004
        (0.0003, 0.003, false),
    ])
    func `voice activity needs three times the floor and a minimum level`(floorSetup: Float, rms: Float, isVoice: Bool) {
        var taker = TurnTaker()
        taker.observeMicrophone(rms: floorSetup, now: at(-1))
        let before = taker.lastVoiceAt
        taker.observeMicrophone(rms: rms, now: t0)
        #expect((taker.lastVoiceAt == t0) == isVoice)
        if !isVoice { #expect(taker.lastVoiceAt == before) }
    }

    @Test func `noting voice sets the voice timestamp`() {
        var taker = TurnTaker()
        taker.noteVoice(now: at(3))
        #expect(taker.lastVoiceAt == at(3))
    }

    @Test func `sustained loud speech keeps registering as voice`() {
        // The floor used to rise 1 % per tick even during speech, so after ~17 s of continuous
        // talking the voice itself was taken for room noise and the turn could end mid-sentence.
        var taker = TurnTaker()
        var last = t0
        for step in 0..<400 {
            last = at(Double(step) * 0.08)
            taker.observeMicrophone(rms: 0.05, now: last)
        }
        #expect(taker.lastVoiceAt == last)
        #expect(taker.noiseFloor == 0.002)
    }

    @Test func `room noise below the voice threshold still raises the floor`() {
        var taker = TurnTaker()
        for step in 0..<400 { taker.observeMicrophone(rms: 0.003, now: at(Double(step) * 0.08)) }
        #expect(taker.noiseFloor > 0.002)
        #expect(taker.lastVoiceAt == .distantPast)
    }
}
