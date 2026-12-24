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

    /// Interactive: the newest request first (fast scrolling asks for the visible thumbnail last; the ones
    /// scrolled past are cancelled and skipped). Analysis: first come, first served.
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
    /// `CancellationError` without running `body`; once started, `body` runs to the end and this returns
    /// only then, so callers that count running work (`AnalysisGate`) never under-count.
    static func run<T>(_ lane: Lane, _ body: @escaping @Sendable () throws -> T) async throws -> T {
        let flag = CancelFlag()
        let gate = slots(lane)
        return try await withTaskCancellationHandler {
            await gate.acquire()
            defer { gate.release() }
            if flag.isSet { throw CancellationError() }
            return try await withCheckedThrowingContinuation { continuation in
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

    static func perform<T>(_ lane: Lane, _ body: @escaping @Sendable () -> T) async -> T {
        let gate = slots(lane)
        await gate.acquire()
        defer { gate.release() }
        return await withCheckedContinuation { continuation in
            queue(lane).async {
                continuation.resume(returning: body())
            }
        }
    }

    /// A fixed number of running jobs; the rest wait as continuations (holding no thread).
    final class LaneSlots: @unchecked Sendable {
        private let lock = NSLock()
        private let limit: Int
        private let newestFirst: Bool
        private var running = 0
        private var highWater = 0
        private var waiters: [CheckedContinuation<Void, Never>] = []

        init(limit: Int, newestFirst: Bool) {
            self.limit = max(1, limit)
            self.newestFirst = newestFirst
        }

        var peak: Int { lock.lock(); defer { lock.unlock() }; return highWater }
        func resetPeak() { lock.lock(); highWater = running; lock.unlock() }

        func acquire() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if running < limit {
                    running += 1
                    highWater = max(highWater, running)
                    lock.unlock()
                    continuation.resume()
                } else {
                    waiters.append(continuation)
                    lock.unlock()
                }
            }
        }

        /// Hands the slot to the next waiter (it keeps counting as running), else frees it.
        func release() {
            lock.lock()
            guard !waiters.isEmpty else {
                running = max(0, running - 1)
                lock.unlock()
                return
            }
            let next = newestFirst ? waiters.removeLast() : waiters.removeFirst()
            lock.unlock()
            next.resume()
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
