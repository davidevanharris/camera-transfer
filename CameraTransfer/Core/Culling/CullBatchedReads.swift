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
    /// Returns the batches that did not answer in time (their late result, if any, is the work's own business),
    /// and those not started because every thread slot is held by a stuck batch.
    ///
    /// Threads are bounded by `slots`, shared by every run: a slot is taken before a batch is dispatched and
    /// given back only when its work really returns, not when its time runs out. So a stalled Photos never holds
    /// more than `slots.count` threads, however many listings run or retry. A batch whose earlier work is still
    /// stuck is never sent again. When every slot stays held for `seconds`, the rest is handed back unread.
    ///
    /// `key` names what a batch reads, for that check across runs. Positions alone are not enough: two
    /// listings that overlap number their own photos from 0, so the same positions can be other photos. The
    /// Photos listing passes the asset identifiers; the default (the positions) is for a single caller.
    static func run(batches: [[Int]],
                    concurrency: Int,
                    seconds: TimeInterval,
                    slots: CullWorkerSlots = .photosReads,
                    key: @escaping @Sendable ([Int]) -> String = { $0.map(String.init).joined(separator: ",") },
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
                    let batchKey = key(batch)
                    if slots.isRunning(batchKey) {
                        // Its earlier work is still stuck inside the read: not sent a second time.
                        unanswered.append(batch)
                        next += 1
                        continue
                    }
                    guard slots.take(batchKey) else { break }
                    next += 1
                    inFlight += 1
                    group.addTask {
                        let answered: Bool? = await PhotosWatchdog.run(seconds: seconds) {
                            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                                DispatchQueue.global(qos: .userInitiated).async {
                                    work(batch)
                                    slots.give(batchKey)
                                    continuation.resume(returning: true)
                                }
                            }
                        }
                        return (answered == true, batch)
                    }
                }
                if inFlight == 0 {
                    // Every slot is held by stuck work: wait a while for one, then hand the rest back unread.
                    guard next < batches.count else { break }
                    if try await slots.waitForFree(seconds: seconds) { continue }
                    unanswered.append(contentsOf: batches[next...])
                    break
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

/// A fixed number of dispatch threads for reads that can get stuck (see `CullBoundedBatchRunner.run`).
final class CullWorkerSlots: @unchecked Sendable {
    /// Photos asset-resource reads, app-wide.
    static let photosReads = CullWorkerSlots(count: 3)

    let count: Int
    private let lock = NSLock()
    /// Work running now (perhaps stuck), by batch key (`CullBoundedBatchRunner.run`'s `key`).
    private var running: [String: Int] = [:]
    private var busy = 0

    init(count: Int) { self.count = max(1, count) }

    /// Takes a slot for the batch named `batch`; false when all are held.
    func take(_ batch: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard busy < count else { return false }
        busy += 1
        running[batch, default: 0] += 1
        return true
    }

    /// The work of `batch` returned.
    func give(_ batch: String) {
        lock.lock()
        defer { lock.unlock() }
        busy = max(0, busy - 1)
        if let held = running[batch], held > 1 { running[batch] = held - 1 } else { running[batch] = nil }
    }

    /// Whether work for `batch` is running now (perhaps stuck).
    func isRunning(_ batch: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running[batch] != nil
    }

    /// Slots held now.
    var inUse: Int {
        lock.lock()
        defer { lock.unlock() }
        return busy
    }

    /// Waits up to `seconds` for a free slot; true when one is free.
    func waitForFree(seconds: TimeInterval) async throws -> Bool {
        let deadline = Date().addingTimeInterval(max(0, seconds))
        while inUse >= count {
            if Date() >= deadline { return false }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        return true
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

/// Batch keys for `CullBoundedBatchRunner.run`.
enum CullBatchKey {
    /// A Photos batch named by the asset identifiers at its positions (out-of-range positions are skipped).
    static func photos(_ batch: [Int], identifiers: [String]) -> String {
        batch.compactMap { identifiers.indices.contains($0) ? identifiers[$0] : nil }.joined(separator: "\n")
    }
}
