import Foundation

/// One app-wide limit on photos being decoded and analysed at once. Every analysis job (the Cull analysis of
/// each screen, the people check, the gaze refresh) takes a permit for the decode plus the analysis of one
/// photo and gives it back only when that work has really ended, so photos of a cancelled run that are still
/// being analysed keep counting while a new run starts. Before, each job had its own limit of up to 4, and
/// together they held 12 or more decoded photos and Vision buffers at once (out-of-memory crashes of
/// 2026-12-20). The number of permits is `AnalysisLoad.currentConcurrency()`, read again at every start, and
/// a photo also waits while memory is nearly used up.
final class AnalysisGate: @unchecked Sendable {
    static let shared = AnalysisGate()

    private let lock = NSLock()
    private var inUse = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var highWater = 0
    private let limit: @Sendable () -> Int

    init(limit: @escaping @Sendable () -> Int = { AnalysisLoad.currentConcurrency() }) {
        self.limit = limit
    }

    /// Photos being analysed right now.
    var active: Int { lock.lock(); defer { lock.unlock() }; return inUse }

    /// The most photos that were ever analysed at once (for tests and the stress test).
    var peakInUse: Int { lock.lock(); defer { lock.unlock() }; return highWater }

    func resetPeak() { lock.lock(); highWater = inUse; lock.unlock() }

    /// Runs `body` holding one permit. Waits for a permit first, then while memory is nearly used up.
    /// Throws `CancellationError` (without running `body`) when the task is cancelled before it starts.
    func run<T>(_ body: () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        await AnalysisLoad.waitForMemory()
        try Task.checkCancellation()
        return try await body()
    }

    func acquire() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            takeOrQueue(continuation)
        }
    }

    private func takeOrQueue(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        if waiters.isEmpty && inUse < max(1, limit()) {
            inUse += 1
            highWater = max(highWater, inUse)
            lock.unlock()
            continuation.resume()
        } else {
            waiters.append(continuation)
            lock.unlock()
        }
    }

    /// Gives a permit back and hands free permits to waiting photos, first come first served. When the
    /// limit went down (heat, low memory), nobody new starts until enough photos have finished.
    func release() {
        lock.lock()
        inUse = max(0, inUse - 1)
        var woken: [CheckedContinuation<Void, Never>] = []
        let permits = max(1, limit())
        while !waiters.isEmpty && inUse < permits {
            woken.append(waiters.removeFirst())
            inUse += 1
        }
        highWater = max(highWater, inUse)
        lock.unlock()
        for waiter in woken { waiter.resume() }
    }
}
