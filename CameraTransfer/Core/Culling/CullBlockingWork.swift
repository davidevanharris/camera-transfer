import Foundation

/// Runs slow synchronous work (image decoding, Vision and Core ML analysis) on Dispatch threads instead
/// of Swift's cooperative thread pool. That pool has about one thread per CPU core; when the analysis
/// blocked those threads, every other `await` in the app waited behind it: the photos and thumbnails
/// of the full-screen viewer (on a small iPhone simulator) never loaded while a burst was analysed.
/// Photos you look at use their own queue, ahead of analysis.
enum CullBlockingWork {
    enum Lane: Sendable {
        /// Small images on screen (thumbnails, focus checks).
        case interactive
        /// Large review images: one decode at a time, so fast swipes do not decode several 5000 px images
        /// (or demosaic several RAW files) at once.
        case display
        /// Background analysis and model warm-up.
        case analysis
    }

    // `.workItem`: each job drains its own autorelease pool (images and Vision objects), instead of the
    // pool of a busy worker thread growing until the thread goes idle.
    private static let interactiveQueue = DispatchQueue(label: "cull.decode.interactive", qos: .userInitiated,
                                                        attributes: .concurrent, autoreleaseFrequency: .workItem)
    private static let displayQueue = DispatchQueue(label: "cull.decode.display", qos: .userInitiated,
                                                    autoreleaseFrequency: .workItem)
    private static let analysisQueue = DispatchQueue(label: "cull.decode.analysis", qos: .utility,
                                                     attributes: .concurrent, autoreleaseFrequency: .workItem)

    /// The most jobs of each lane running at once, app-wide. A job over the limit waits as a suspended task
    /// (no thread) until one ends. Before, the interactive and analysis queues were concurrent with no limit:
    /// thumbnails of a slow card block in file reads or wait for the RAW demosaic, and Dispatch then started a
    /// new thread for each next job (crash reports with crashed-thread numbers up to 294).
    static let interactiveLimit = 4
    static let analysisLimit = 4

    /// Interactive: the newest request first (fast scrolling asks for the visible thumbnail last), but the oldest
    /// waiting request goes next after it has been passed over `maxPassOvers` times, so no request waits forever
    /// while scrolling goes on. Display and analysis: first come, first served.
    private static let interactiveSlots = LaneSlots(limit: interactiveLimit, newestFirst: true)
    private static let displaySlots = LaneSlots(limit: 1, newestFirst: false)
    private static let analysisSlots = LaneSlots(limit: analysisLimit, newestFirst: false)

    private static func slots(_ lane: Lane) -> LaneSlots {
        switch lane {
        case .interactive: return interactiveSlots
        case .display: return displaySlots
        case .analysis: return analysisSlots
        }
    }

    /// The most jobs of `lane` that ran at once since the last `resetPeak` (tests).
    static func peakRunning(_ lane: Lane) -> Int { slots(lane).peak }
    static func resetPeak(_ lane: Lane) { slots(lane).resetPeak() }
    /// Jobs of `lane` waiting for a slot now (tests).
    static func waitingCount(_ lane: Lane) -> Int { slots(lane).waitingCount }
    /// Jobs of `lane` holding a slot now (tests).
    static func runningCount(_ lane: Lane) -> Int { slots(lane).runningCount }

    static func lane(for purpose: CullImagePurpose) -> Lane {
        switch purpose {
        case .analysis: return .analysis
        case .display: return .display
        case .thumbnail: return .interactive
        }
    }

    private static func queue(_ lane: Lane) -> DispatchQueue {
        switch lane {
        case .interactive: return interactiveQueue
        case .display: return displayQueue
        case .analysis: return analysisQueue
        }
    }

    /// Runs `body` on the lane's queue. A task cancelled before its turn comes (a photo swiped past) throws
    /// `CancellationError` without running `body`, at once and without taking a slot; once started, `body`
    /// runs to the end and this returns only then, so callers that count running work (`AnalysisGate`) never
    /// under-count. The slot is held only while `body` runs: `body` must not wait for another job of the same
    /// lane (none does; each waits for nothing but its own work).
    static func run<T>(_ lane: Lane, _ body: @escaping @Sendable () throws -> T) async throws -> T {
        let gate = slots(lane)
        try await gate.acquire()
        defer { gate.release() }
        let flag = CancelFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue(lane).async {
                    if flag.isSet {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    continuation.resume(with: Result { try body() })
                }
            }
        } onCancel: {
            flag.set()
        }
    }

    /// Runs `body` on the lane's queue and always runs it, cancelled or not.
    static func perform<T>(_ lane: Lane, _ body: @escaping @Sendable () -> T) async -> T {
        let gate = slots(lane)
        await gate.acquireUninterruptibly()
        defer { gate.release() }
        return await withCheckedContinuation { continuation in
            queue(lane).async {
                continuation.resume(returning: body())
            }
        }
    }

    /// A fixed number of running jobs; the rest wait as continuations (holding no thread). A waiter whose task is
    /// cancelled leaves the line at once (it never takes a slot), so a cancelled run cannot keep a slot or keep a
    /// caller waiting behind live work.
    final class LaneSlots: @unchecked Sendable {
        private struct Waiter {
            let id: UInt64
            let grant: @Sendable () -> Void
            let cancel: @Sendable () -> Void
        }

        private let lock = NSLock()
        private let limit: Int
        private let newestFirst: Bool
        /// Newest-first only: how many times in a row the oldest waiter may be passed over before it goes next.
        let maxPassOvers: Int
        private var running = 0
        private var highWater = 0
        /// In order of arrival.
        private var waiters: [Waiter] = []
        private var passOvers = 0
        private var nextID: UInt64 = 0
        /// Ids handed out whose acquire has neither been granted nor cancelled yet.
        private var unresolved: Set<UInt64> = []
        /// Ids cancelled before their continuation was registered.
        private var cancelledEarly: Set<UInt64> = []

        init(limit: Int, newestFirst: Bool, maxPassOvers: Int = 8) {
            self.limit = max(1, limit)
            self.newestFirst = newestFirst
            self.maxPassOvers = max(0, maxPassOvers)
        }

        var peak: Int { lock.lock(); defer { lock.unlock() }; return highWater }
        func resetPeak() { lock.lock(); highWater = running; lock.unlock() }
        var waitingCount: Int { lock.lock(); defer { lock.unlock() }; return waiters.count }
        var runningCount: Int { lock.lock(); defer { lock.unlock() }; return running }

        private func newID() -> UInt64 {
            lock.lock(); defer { lock.unlock() }
            nextID &+= 1
            unresolved.insert(nextID)
            return nextID
        }

        /// Takes a slot at once when one is free (true), else queues `waiter` (false). Lock held by the caller.
        private func takeOrQueue(_ waiter: Waiter) -> Bool {
            unresolved.remove(waiter.id)
            if running < limit {
                running += 1
                highWater = max(highWater, running)
                return true
            }
            unresolved.insert(waiter.id)
            waiters.append(waiter)
            return false
        }

        /// Waits for a slot; throws `CancellationError` (without taking one) when the task is cancelled first.
        func acquire() async throws {
            let id = newID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    lock.lock()
                    if cancelledEarly.remove(id) != nil {
                        lock.unlock()
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    let waiter = Waiter(id: id, grant: { continuation.resume() },
                                        cancel: { continuation.resume(throwing: CancellationError()) })
                    let took = takeOrQueue(waiter)
                    lock.unlock()
                    if took { continuation.resume() }
                }
            } onCancel: {
                lock.lock()
                if let index = waiters.firstIndex(where: { $0.id == id }) {
                    let waiter = waiters.remove(at: index)
                    if index == 0 { passOvers = 0 }
                    unresolved.remove(id)
                    lock.unlock()
                    waiter.cancel()
                } else if unresolved.remove(id) != nil {
                    // Not registered yet: it is refused when it registers.
                    cancelledEarly.insert(id)
                    lock.unlock()
                } else {
                    // Already holds its slot: it is released by the caller as usual.
                    lock.unlock()
                }
            }
        }

        /// Waits for a slot, whether or not the task is cancelled.
        func acquireUninterruptibly() async {
            let id = newID()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                let waiter = Waiter(id: id, grant: { continuation.resume() }, cancel: { continuation.resume() })
                let took = takeOrQueue(waiter)
                lock.unlock()
                if took { continuation.resume() }
            }
        }

        /// Hands the slot to the next waiter (it keeps counting as running), else frees it.
        func release() {
            lock.lock()
            guard !waiters.isEmpty else {
                running = max(0, running - 1)
                passOvers = 0
                lock.unlock()
                return
            }
            let next: Waiter
            if newestFirst, waiters.count > 1, passOvers < maxPassOvers {
                next = waiters.removeLast()
                passOvers += 1
            } else {
                next = waiters.removeFirst()
                passOvers = 0
            }
            unresolved.remove(next.id)
            lock.unlock()
            next.grant()
        }
    }

    /// Set when the waiting task is cancelled; read on the queue before the work starts.
    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }
}
