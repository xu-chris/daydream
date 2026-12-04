import Foundation
import Synchronization

/// The models on the GPU, freed before the process exits.
///
/// ggml's Metal device checks, as the process exits, that nothing is left on the GPU, and aborts
/// if something is. Both engines keep their model loaded for the life of the app, so quitting
/// would crash every time. An exit hook frees whatever is still loaded first: it is registered
/// after each model has loaded, so it runs before the device's own teardown (exit runs its hooks
/// newest first), whichever engine set up its device last.
enum LoadedModels {
    private static let open = Mutex<[UInt: @Sendable () -> Void]>([:])

    /// Notes a loaded model; `release` frees it.
    static func add(_ id: UInt, release: @escaping @Sendable () -> Void) {
        open.withLock { $0[id] = release }
        atexit { LoadedModels.releaseAll() }
    }

    /// Frees the model now, unless the exit hook already has.
    static func release(_ id: UInt) {
        open.withLock { $0.removeValue(forKey: id) }?()
    }

    private static func releaseAll() {
        let all = open.withLock { open in
            defer { open = [:] }
            return open
        }
        for release in all.values { release() }
    }
}
