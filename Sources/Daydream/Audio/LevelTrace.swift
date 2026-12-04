@preconcurrency import AVFoundation

/// A measuring tool for the level bars, off unless turned on with
/// `defaults write app.daydream.mac tune.levelTrace -bool YES` (read at launch).
///
/// It writes `levels.csv` next to the log: what the bars showed, frame by frame, beside how loud
/// the sound handed to the output really was at the same moment — taken from a tap on the
/// output's mixer, as levels only: no sound is kept. Plus the moments playback ran dry. Each line
/// is `kind,host seconds,values…`; `Scripts/level-trace.py` lines the two up and reports how well
/// the bars follow the voice.
nonisolated enum LevelTrace {
    static let isOn = UserDefaults.standard.bool(forKey: "tune.levelTrace")

    /// Records an event at this moment.
    static func record(_ kind: String, _ values: [Double] = []) {
        guard isOn else { return }
        record(kind, at: AVAudioTime.seconds(forHostTime: mach_absolute_time()), values)
    }

    static func record(_ kind: String, at seconds: Double, _ values: [Double]) {
        guard isOn else { return }
        let line = ([kind, String(format: "%.4f", seconds)] + values.map { String(format: "%.5g", $0) })
            .joined(separator: ",") + "\n"
        writer.write(line)
    }

    /// Measures what `mixer` sends to the speakers, in 5 ms steps, for as long as the tap stays.
    static func watch(_ mixer: AVAudioMixerNode) {
        guard isOn else { return }
        mixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, when in
            guard let samples = buffer.floatChannelData?[0], when.isHostTimeValid else { return }
            // The buffer's own rate: the device's, which the mixer only learns once it runs.
            let rate = buffer.format.sampleRate
            let step = max(1, Int(rate * 0.005))
            let start = AVAudioTime.seconds(forHostTime: when.hostTime)
            let count = Int(buffer.frameLength)
            var first = 0
            while first < count {
                let last = min(count, first + step)
                var sum: Float = 0
                for i in first..<last { sum += samples[i] * samples[i] }
                let rms = (sum / Float(last - first)).squareRoot()
                record("out", at: start + Double(first) / rate, [Double(rms)])
                first = last
            }
        }
    }

    private static let writer = Writer()

    /// Appends lines to the file, on a queue of its own.
    private final class Writer: @unchecked Sendable {
        // `handle` is only touched on `queue`.
        private let queue = DispatchQueue(label: "daydream.leveltrace")
        private var handle: FileHandle?

        func write(_ line: String) {
            queue.async { [self] in
                if handle == nil {
                    let url = AppFolder.url.appendingPathComponent("levels.csv")
                    // A fresh file each launch: a measurement is of one run.
                    try? Data().write(to: url)
                    handle = try? FileHandle(forWritingTo: url)
                }
                try? handle?.write(contentsOf: Data(line.utf8))
            }
        }
    }
}
