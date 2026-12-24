import Foundation

/// Lets at most `limit` jobs run at once; the rest wait in order. A waiter whose task is cancelled (a close-up
/// scrolled off screen) leaves the queue without ever running, so fast scrolling through a long burst never piles
/// up work. Callers pair every successful `acquire()` with exactly one `release()`.
actor CropWorkGate {
    let limit: Int
    private(set) var running = 0
    private var waiters: [(id: UInt64, continuation: CheckedContinuation<Void, Error>)] = []
    private var nextID: UInt64 = 0

    /// Waiting jobs (for tests).
    var waiting: Int { waiters.count }

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    /// Waits for a slot. Throws `CancellationError` (and takes no slot) when the task is or becomes cancelled
    /// while waiting.
    func acquire() async throws {
        try Task.checkCancellation()
        if running < limit {
            running += 1
            return
        }
        let id = nextID
        nextID &+= 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                // Runs on the actor before any cancel handler can reach it: a task cancelled just before this
                // point is turned away here, one cancelled later is removed by `cancelWaiter`.
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append((id, continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    /// Gives the slot to the next waiter, or frees it.
    func release() {
        if waiters.isEmpty {
            running = max(0, running - 1)
        } else {
            // The slot passes straight to the next waiter: `running` stays the same.
            waiters.removeFirst().continuation.resume()
        }
    }

    private func cancelWaiter(_ id: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}
