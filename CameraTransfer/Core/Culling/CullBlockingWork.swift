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

    static func perform<T>(_ lane: Lane, _ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue(lane).async {
                continuation.resume(returning: body())
            }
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
