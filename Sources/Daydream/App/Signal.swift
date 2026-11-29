import Foundation

/// Lets code on the main actor wait for "something about the call changed" without polling.
///
/// Whoever changes state calls `notify()`; waiters re-check their condition. A waiter also
/// re-checks once a second on its own, so a change that forgot to notify costs a moment of
/// delay rather than a wait that never ends.
@MainActor
final class Signal {
    private var waiters: [UUID: AsyncStream<Void>.Continuation] = [:]

    func notify() {
        for waiter in waiters.values { waiter.yield() }
    }

    /// Waits until `condition` holds. Returns false on timeout or if the task was cancelled.
    func wait(timeout: TimeInterval, until condition: () -> Bool) async -> Bool {
        if condition() { return true }
        let deadline = Date.now.addingTimeInterval(timeout)

        let id = UUID()
        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        waiters[id] = continuation
        defer { waiters[id] = nil }

        // The safety net, and what ends the wait at the deadline.
        let heartbeat = Task {
            while !Task.isCancelled {
                let remaining = deadline.timeIntervalSinceNow
                try? await Task.sleep(for: .seconds(min(1, max(0.01, remaining))))
                continuation.yield()
            }
        }
        defer { heartbeat.cancel() }

        // Iteration ends by itself when the waiting task is cancelled.
        for await _ in changes {
            if condition() { return true }
            if Date.now >= deadline || Task.isCancelled { return false }
        }
        return false
    }
}
