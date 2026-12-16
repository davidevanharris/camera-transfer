import Foundation

/// Reads that can be slow or stuck (Photos asset resources on a first listing of a big library) are done in
/// small batches, a few at a time, each under a time limit. A batch that does not answer is skipped and handed
/// back so the caller can try it again later. Pure scheduling: no PhotoKit here, so it can be tested.
enum CullBoundedBatchRunner {
    /// Splits `positions` into consecutive batches of at most `size`.
    static func batches(of positions: [Int], size: Int) -> [[Int]] {
        let size = max(1, size)
        return stride(from: 0, to: positions.count, by: size).map { Array(positions[$0..<min($0 + size, positions.count)]) }
    }

    /// Runs `work` for each batch with at most `concurrency` batches in flight, each limited to `seconds`.
    /// `work` is blocking and runs on a dispatch thread (never on the Swift concurrency pool), so a batch
    /// stuck inside Photos holds one thread, not the pool. `finished` is called with each answered batch.
    /// Returns the batches that did not answer in time (their late result, if any, is the work's own business).
    static func run(batches: [[Int]],
                    concurrency: Int,
                    seconds: TimeInterval,
                    work: @escaping @Sendable ([Int]) -> Void,
                    finished: @escaping @Sendable ([Int]) -> Void) async throws -> [[Int]] {
        let limit = max(1, concurrency)
        var unanswered: [[Int]] = []
        try await withThrowingTaskGroup(of: (Bool, [Int]).self) { group in
            var next = 0
            var inFlight = 0
            while next < batches.count || inFlight > 0 {
                while next < batches.count && inFlight < limit {
                    let batch = batches[next]
                    next += 1
                    inFlight += 1
                    group.addTask {
                        let answered: Bool? = await PhotosWatchdog.run(seconds: seconds) {
                            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                                DispatchQueue.global(qos: .userInitiated).async {
                                    work(batch)
                                    continuation.resume(returning: true)
                                }
                            }
                        }
                        return (answered == true, batch)
                    }
                }
                guard let result = try await group.next() else { break }
                inFlight -= 1
                if result.0 { finished(result.1) } else { unanswered.append(result.1) }
                try Task.checkCancellation()
            }
        }
        return unanswered
    }
}

/// A thread-safe counter for progress reported from several batches.
final class CullReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int
    init(_ start: Int = 0) { value = start }
    func add(_ amount: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += amount
        return value
    }
}
