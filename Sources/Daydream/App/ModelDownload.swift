import CryptoKit
import DaydreamCore
import Foundation
import Synchronization

/// Fetches a speech model: in byte ranges side by side, each written straight into its place in
/// the file, and checked against the size and SHA-256 the catalog pins.
nonisolated enum ModelDownload {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Ranges fetched at once. The CDN serves each connection at a fraction of the line's speed.
    static let parts = 8

    /// Fetches `model` into `file`; `progress` is told the share done (0…1) as it grows.
    @concurrent static func fetch(_ model: SpeechModel, into file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try makeRoom(for: model, at: file)
        // The whole file at once, sparse, so every range can be written where it belongs.
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
            throw Failure(String(localized: "Daydream can't write to its folder in Application Support."))
        }
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(model.bytes))
        try handle.close()

        let done = Mutex((bytes: Int64(0), reported: 0.0))
        let added: @Sendable (Int64) -> Void = { count in
            // Told only every half percent: the main thread has better things to do.
            let share = done.withLock { done -> Double? in
                done.bytes += count
                let share = Double(done.bytes) / Double(model.bytes)
                guard share - done.reported >= 0.005 || done.bytes == model.bytes else { return nil }
                done.reported = share
                return share
            }
            if let share { progress(share) }
        }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for range in ByteRanges.split(total: model.bytes, parts: parts) {
                let part = try Part(range: range, file: file, added: added)
                group.addTask {
                    defer { part.close() }
                    // A connection that drops picks up where it stopped, a few times over.
                    var attempt = 0
                    while !part.isDone {
                        do {
                            try await part.fetch(model.url, with: session)
                        } catch {
                            attempt += 1
                            guard !Task.isCancelled, !(error is CancellationError), attempt < 4 else { throw error }
                            try await Task.sleep(for: .seconds(attempt))
                        }
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    /// The download needs its own size free, and some to spare.
    private static func makeRoom(for model: SpeechModel, at file: URL) throws {
        let folder = file.deletingLastPathComponent()
        let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let free, free < model.bytes + 500_000_000 {
            let needed = ByteCountFormatter.string(fromByteCount: model.bytes + 500_000_000, countStyle: .file)
            throw Failure(String(localized: "Not enough free space: the model needs \(needed)."))
        }
    }

    /// Whether `file` is exactly the model the catalog pins.
    @concurrent static func verify(_ file: URL, against model: SpeechModel) async throws -> Bool {
        let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64
        guard size == model.bytes else { return false }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return digest == model.sha256
    }
}

/// One byte range of a download, written into its place in the file as it arrives. It remembers
/// how far it got, so a dropped connection resumes there.
private final class Part: NSObject, URLSessionDataDelegate, Sendable {
    private let range: ClosedRange<Int64>
    private let added: @Sendable (Int64) -> Void
    private let state: Mutex<State>

    private struct State {
        var next: Int64
        let handle: FileHandle
        var finished: CheckedContinuation<Void, Error>?
        var failure: Error?
    }

    init(range: ClosedRange<Int64>, file: URL, added: @escaping @Sendable (Int64) -> Void) throws {
        self.range = range
        self.added = added
        state = Mutex(State(next: range.lowerBound, handle: try FileHandle(forWritingTo: file)))
    }

    var isDone: Bool { state.withLock { $0.next > range.upperBound } }

    func close() {
        state.withLock { try? $0.handle.close() }
    }

    /// Fetches what is still missing of the range, in one request.
    func fetch(_ url: URL, with session: URLSession) async throws {
        let first = state.withLock { $0.next }
        guard first <= range.upperBound else { return }
        var request = URLRequest(url: url)
        request.setValue("bytes=\(first)-\(range.upperBound)", forHTTPHeaderField: "Range")
        let task = session.dataTask(with: request)
        task.delegate = self
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.withLock {
                    $0.failure = nil
                    $0.finished = continuation
                }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Anything but the range asked for would land in the wrong place.
        guard status == 206 else {
            state.withLock { $0.failure = ModelDownload.Failure(String(localized: "The download server answered \(status).")) }
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let written = state.withLock { state -> Int64 in
            guard state.failure == nil else { return 0 }
            let room = range.upperBound + 1 - state.next
            let piece = Int64(data.count) <= room ? data : data.prefix(Int(max(0, room)))
            do {
                try state.handle.seek(toOffset: UInt64(state.next))
                try state.handle.write(contentsOf: piece)
                state.next += Int64(piece.count)
                return Int64(piece.count)
            } catch {
                state.failure = error
                dataTask.cancel()
                return 0
            }
        }
        if written > 0 { added(written) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, outcome): (CheckedContinuation<Void, Error>?, Error?) = state.withLock { state in
            let continuation = state.finished
            state.finished = nil
            let outcome = state.failure ?? error
                ?? (state.next <= range.upperBound ? ModelDownload.Failure(String(localized: "The download stopped early.")) : nil)
            return (continuation, outcome)
        }
        if let outcome { continuation?.resume(throwing: outcome) } else { continuation?.resume() }
    }
}
