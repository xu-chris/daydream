import DaydreamCore
import Foundation
import Observation
import os

/// The speech models the user downloaded, in Application Support/Daydream/Models. Nothing is
/// downloaded unless the user asks for it in settings, and a model is only used once it matched
/// its checksum.
@MainActor @Observable
final class SpeechModelStore {
    static let shared = SpeechModelStore()

    enum State: Equatable {
        case absent
        /// The share fetched so far, 0…1.
        case downloading(Double)
        /// Being checked against its SHA-256.
        case verifying
        case ready
        case failed(String)
    }

    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var downloads: [String: Task<Void, Never>] = [:]

    static let folder = AppFolder.url.appendingPathComponent("Models", isDirectory: true)

    private init() {
        // Checked when it was downloaded; here only that it is still there, whole.
        for model in SpeechModel.all {
            let size = (try? FileManager.default.attributesOfItem(atPath: Self.file(of: model).path))?[.size] as? Int64
            states[model.id] = size == model.bytes ? .ready : .absent
        }
        // What an interrupted download left behind.
        for model in SpeechModel.all { try? FileManager.default.removeItem(at: Self.partial(of: model)) }
    }

    func state(of model: SpeechModel) -> State {
        states[model.id] ?? .absent
    }

    /// The model file for `recognition`, if it needs one and it is here.
    func file(for recognition: Recognition) -> URL? {
        guard let model = recognition.model, state(of: model) == .ready else { return nil }
        return Self.file(of: model)
    }

    func download(_ model: SpeechModel) {
        switch state(of: model) {
        case .downloading, .verifying, .ready: return
        case .absent, .failed: break
        }
        states[model.id] = .downloading(0)
        Diagnostics.note("model download started: \(model.id)")
        downloads[model.id] = Task {
            let partial = Self.partial(of: model)
            do {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try await ModelDownload.fetch(model, into: partial) { share in
                    Task { @MainActor in
                        if case .downloading = self.states[model.id] { self.states[model.id] = .downloading(share) }
                    }
                }
                states[model.id] = .verifying
                guard try await ModelDownload.verify(partial, against: model) else {
                    throw ModelDownload.Failure(String(localized: "The download didn't match its checksum. Try again."))
                }
                try? FileManager.default.removeItem(at: Self.file(of: model))
                try FileManager.default.moveItem(at: partial, to: Self.file(of: model))
                states[model.id] = .ready
                Diagnostics.note("model ready: \(model.id)")
            } catch {
                try? FileManager.default.removeItem(at: partial)
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    states[model.id] = .absent
                    Diagnostics.note("model download cancelled: \(model.id)")
                } else {
                    states[model.id] = .failed(error.localizedDescription)
                    Diagnostics.note("model download failed: \(model.id): \(error.localizedDescription)")
                }
            }
            downloads[model.id] = nil
        }
    }

    func cancel(_ model: SpeechModel) {
        downloads[model.id]?.cancel()
    }

    /// Removes the model from disk. A call that is using it keeps it open until it ends.
    func delete(_ model: SpeechModel) {
        cancel(model)
        try? FileManager.default.removeItem(at: Self.file(of: model))
        states[model.id] = .absent
        Diagnostics.note("model deleted: \(model.id)")
    }

    private static func file(of model: SpeechModel) -> URL {
        folder.appendingPathComponent(model.fileName)
    }

    private static func partial(of model: SpeechModel) -> URL {
        folder.appendingPathComponent(model.fileName + ".download")
    }
}
