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
    /// Whether a photo must not start now (`AnalysisLoad.shouldPause`: in the background with memory short).
    private let pauseNow: @Sendable () -> Bool
    /// Waits while memory is nearly used up before a photo starts (`AnalysisLoad.waitForMemory`).
    private let waitForMemory: @Sendable () async -> Void

    init(limit: @escaping @Sendable () -> Int = { AnalysisLoad.currentConcurrency() },
         pauseNow: @escaping @Sendable () -> Bool = {
             AnalysisLoad.shouldPause(background: BackgroundCompute.isBackground, availableMB: AnalysisLoad.availableMemoryMB())
         },
         waitForMemory: @escaping @Sendable () async -> Void = { await AnalysisLoad.waitForMemory() }) {
        self.limit = limit
        self.pauseNow = pauseNow
        self.waitForMemory = waitForMemory
    }

    /// Photos being analysed right now.
    var active: Int { lock.lock(); defer { lock.unlock() }; return inUse }

    /// The most photos that were ever analysed at once (for tests and the stress test).
    var peakInUse: Int { lock.lock(); defer { lock.unlock() }; return highWater }

    func resetPeak() { lock.lock(); highWater = inUse; lock.unlock() }

    /// Runs `body` holding one permit. Waits for a permit first, then while memory is nearly used up.
    /// Throws `CancellationError` (without running `body`) when the task is cancelled before it starts, and
    /// `AnalysisPaused` (without running `body`) when the app is in the background and memory is still short after
    /// that wait: the photo is left for a later run instead of starting allocations that could end the app.
    func run<T>(_ body: () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        await waitForMemory()
        try Task.checkCancellation()
        if pauseNow() { throw AnalysisPaused() }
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

/// A photo was not analysed because the app is in the background and memory is short. Not a failure of the
/// photo: a later run analyses it, and the run that met it stops (everything finished so far is saved).
struct AnalysisPaused: Error, Equatable, Sendable {}
