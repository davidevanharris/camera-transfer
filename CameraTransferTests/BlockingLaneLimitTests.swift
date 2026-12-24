import XCTest
@testable import CameraTransfer

/// The blocking-work lanes run a fixed number of jobs at once; the rest wait without a thread. Before, the
/// interactive and analysis lanes were unbounded concurrent queues: 40 thumbnails stuck in slow card reads were
/// 40 running jobs on 40 Dispatch threads.
final class BlockingLaneLimitTests: XCTestCase {

    func testStuckThumbnailsDoNotAddThreads() async throws {
        let lane = CullBlockingWork.Lane.interactive
        CullBlockingWork.resetPeak(lane)
        let release = DispatchSemaphore(value: 0)
        let started = Counter()
        let order = OrderLog()
        let threadsBefore = ProcessSampler.threadCount()
        let jobs = 40
        var tasks: [Task<Void, Never>] = []
        for index in 0..<jobs {
            tasks.append(Task {
                _ = try? await CullBlockingWork.run(lane) {
                    started.add(1)
                    order.append(index)
                    release.wait()  // a read that does not answer
                }
            })
            try await Task.sleep(nanoseconds: 3_000_000)  // requests arrive one after another, as when scrolling
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        let threadsWhileStuck = ProcessSampler.threadCount()
        XCTAssertEqual(started.value, CullBlockingWork.interactiveLimit, "only the lane's limit runs; the rest wait")
        XCTAssertLessThan(threadsWhileStuck - threadsBefore, 12, "waiting jobs hold no thread (before \(threadsBefore), stuck \(threadsWhileStuck))")

        // One read answers: the newest request (the thumbnail now on screen) goes next, not the oldest.
        release.signal()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(order.values.last, jobs - 1)

        for _ in 0..<jobs { release.signal() }
        for task in tasks { await task.value }
        XCTAssertEqual(started.value, jobs)
        XCTAssertLessThanOrEqual(CullBlockingWork.peakRunning(lane), CullBlockingWork.interactiveLimit)
    }

    func testAnalysisLaneIsBoundedAndSkipsCancelledJobs() async throws {
        let lane = CullBlockingWork.Lane.analysis
        CullBlockingWork.resetPeak(lane)
        let running = Counter()
        let highest = Counter()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<24 {
                group.addTask {
                    _ = try? await CullBlockingWork.run(lane) {
                        highest.raise(to: running.add(1))
                        Thread.sleep(forTimeInterval: 0.01)
                        running.add(-1)
                    }
                }
            }
        }
        XCTAssertLessThanOrEqual(highest.value, CullBlockingWork.analysisLimit)
        XCTAssertGreaterThan(highest.value, 1, "still several at once")

        // A job cancelled while it waits for a slot never runs, and gives the slot on.
        let block = DispatchSemaphore(value: 0)
        let holders = (0..<CullBlockingWork.analysisLimit).map { _ in Task { _ = try? await CullBlockingWork.run(lane) { block.wait() } } }
        try await Task.sleep(nanoseconds: 50_000_000)
        let ran = Counter()
        let waiting = Task { try await CullBlockingWork.run(lane) { ran.add(1) } }
        try await Task.sleep(nanoseconds: 20_000_000)
        waiting.cancel()
        for _ in holders { block.signal() }
        for holder in holders { await holder.value }
        let result = await waiting.result
        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(ran.value, 0)
        // The lane is free again.
        let after = try await CullBlockingWork.run(lane) { 7 }
        XCTAssertEqual(after, 7)
    }
}

private final class OrderLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [Int] = []
    func append(_ value: Int) { lock.lock(); list.append(value); lock.unlock() }
    var values: [Int] { lock.lock(); defer { lock.unlock() }; return list }
}
