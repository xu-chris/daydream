import Foundation

/// The last few seconds of something sampled as it happens (camera frames, the cursor), so
/// that the sample from a given moment can still be found a little later.
public nonisolated struct TimedRing<Element> {
    public struct Sample {
        public var time: Double
        public var value: Element
    }

    public private(set) var samples: [Sample] = []
    /// How many seconds before the newest sample are kept.
    public let span: Double
    /// Samples closer together than this add nothing (see `wants(at:)`).
    public let spacing: Double

    public init(span: Double, spacing: Double = 0) {
        self.span = span
        self.spacing = spacing
    }

    public var isEmpty: Bool { samples.isEmpty }

    /// Whether a sample taken at `time` is worth keeping; asked before the work of making one.
    public func wants(at time: Double) -> Bool {
        guard let newest = samples.last else { return true }
        return time - newest.time >= spacing
    }

    public mutating func append(_ value: Element, at time: Double) {
        samples.append(Sample(time: time, value: value))
        samples.removeAll { $0.time < time - span }
    }

    /// The sample taken closest to `time`: the oldest one for a moment before the ring begins,
    /// the newest for one after it ends.
    public func nearest(to time: Double) -> Element? {
        samples.min { abs($0.time - time) < abs($1.time - time) }?.value
    }

    public mutating func removeAll() {
        samples.removeAll()
    }
}

extension TimedRing: Sendable where Element: Sendable {}
extension TimedRing.Sample: Sendable where Element: Sendable {}
