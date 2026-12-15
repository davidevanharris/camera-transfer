import Foundation

/// Runs slow synchronous work (image decoding, Vision and Core ML analysis) on Dispatch threads instead
/// of Swift's cooperative thread pool. That pool has about one thread per CPU core; when the analysis
/// blocked those threads, every other `await` in the app waited behind it: the photos and thumbnails
/// of the full-screen viewer (on a small iPhone simulator) never loaded while a burst was analysed.
/// Photos you look at use their own queue, ahead of analysis.
enum CullBlockingWork {
    enum Lane: Sendable {
        /// Photos on screen (review, full screen, thumbnails).
        case interactive
        /// Background analysis and model warm-up.
        case analysis
    }

    private static let interactiveQueue = DispatchQueue(label: "cull.decode.interactive", qos: .userInitiated, attributes: .concurrent)
    private static let analysisQueue = DispatchQueue(label: "cull.decode.analysis", qos: .utility, attributes: .concurrent)

    static func lane(for purpose: CullImagePurpose) -> Lane {
        purpose == .analysis ? .analysis : .interactive
    }

    static func run<T>(_ lane: Lane, _ body: @escaping @Sendable () throws -> T) async throws -> T {
        let queue = lane == .interactive ? interactiveQueue : analysisQueue
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try body() })
            }
        }
    }

    static func perform<T>(_ lane: Lane, _ body: @escaping @Sendable () -> T) async -> T {
        let queue = lane == .interactive ? interactiveQueue : analysisQueue
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: body())
            }
        }
    }
}
