import XCTest
@testable import CameraTransfer

/// The blocking-work lanes run a fixed number of jobs at once; the rest wait without a thread. Before, the
/// interactive and analysis lanes were unbounded concurrent queues: 40 thumbnails stuck in slow card reads were
/// 40 running jobs on 40 Dispatch threads.
///
/// No assertion here depends on how fast the Mac is: every step waits (with a long time-out) for the state it
/// needs, read from the lanes' own counts, instead of sleeping a fixed time.
final class BlockingLaneLimitTests: XCTestCase {

    func testStuckThumbnailsDoNotAddThreads() async throws {
        let lane = CullBlockingWork.Lane.interactive
        try await waitUntil("the thumbnail lane is idle") {
            CullBlockingWork.runningCount(lane) == 0 && CullBlockingWork.waitingCount(lane) == 0
        }
        CullBlockingWork.resetPeak(lane)
        let limit = CullBlockingWork.interactiveLimit
        // New threads allowed while stuck: the stuck jobs, Swift's cooperative pool (one per core, possibly
        // started by this test) and a margin. More jobs than that, so unbounded lanes (one thread each) fail.
        let threadAllowance = limit + ProcessInfo.processInfo.activeProcessorCount + 8
        let jobs = max(40, threadAllowance * 2)
        let release = DispatchSemaphore(value: 0)
        defer { for _ in 0..<jobs { release.signal() } }  // never leave a thread stuck, even when a check fails
        let started = Counter()
        let order = OrderLog()
        let threadsBefore = ProcessSampler.threadCount()
        var tasks: [Task<Void, Never>] = []
        for index in 0..<jobs {
            tasks.append(Task {
                _ = try? await CullBlockingWork.run(lane) {
                    started.add(1)
                    order.append(index)
                    release.wait()  // a read that does not answer
                }
            })
            // Requests arrive one after another, as when scrolling: the next is sent once this one is in.
            if index < limit {
                try await waitUntil("job \(index) runs") { started.value == index + 1 }
            } else {
                try await waitUntil("job \(index) waits") { CullBlockingWork.waitingCount(lane) == index - limit + 1 }
            }
        }
        let threadsWhileStuck = ProcessSampler.threadCount()
        XCTAssertEqual(started.value, limit, "only the lane's limit runs; the rest wait")
        XCTAssertEqual(CullBlockingWork.runningCount(lane), limit)
        XCTAssertLessThan(threadsWhileStuck - threadsBefore, threadAllowance,
                          "\(jobs) waiting jobs hold no thread (before \(threadsBefore), stuck \(threadsWhileStuck))")

        // One read answers: the newest request (the thumbnail now on screen) goes next, not the oldest.
        release.signal()
        try await waitUntil("the next job starts") { started.value == limit + 1 }
        XCTAssertEqual(order.values.last, jobs - 1)

        for _ in 0..<jobs { release.signal() }
        for task in tasks { await task.value }
        XCTAssertEqual(started.value, jobs, "every request ran in the end")
        XCTAssertLessThanOrEqual(CullBlockingWork.peakRunning(lane), limit)
        XCTAssertEqual(CullBlockingWork.runningCount(lane), 0, "no slot is left held")
    }

    func testAnalysisLaneIsBoundedAndSkipsCancelledJobs() async throws {
        let lane = CullBlockingWork.Lane.analysis
        try await waitUntil("the analysis lane is idle") {
            CullBlockingWork.runningCount(lane) == 0 && CullBlockingWork.waitingCount(lane) == 0
        }
        CullBlockingWork.resetPeak(lane)
        let limit = CullBlockingWork.analysisLimit

        // More jobs than slots, all at once: never more than the limit run, and the limit does run together.
        let jobs = 24
        let gate = DispatchSemaphore(value: 0)
        defer { for _ in 0..<jobs { gate.signal() } }
        let running = Counter()
        let highest = Counter()
        let group = Task {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<jobs {
                    group.addTask {
                        _ = try? await CullBlockingWork.run(lane) {
                            highest.raise(to: running.add(1))
                            gate.wait()
                            running.add(-1)
                        }
                    }
                }
            }
        }
        // Held until the lane is full, so "several at once" does not depend on timing.
        try await waitUntil("the lane is full") {
            running.value == limit && CullBlockingWork.waitingCount(lane) == jobs - limit
        }
        for _ in 0..<jobs { gate.signal() }
        await group.value
        XCTAssertEqual(highest.value, limit, "the limit runs at once, never more")
        XCTAssertLessThanOrEqual(CullBlockingWork.peakRunning(lane), limit)

        // A job cancelled while it waits for a slot never runs, leaves the line at once (no slot needed), and
        // the lane is whole afterwards.
        let block = DispatchSemaphore(value: 0)
        defer { for _ in 0..<limit { block.signal() } }
        let holding = Counter()
        let holders = (0..<limit).map { _ in
            Task { _ = try? await CullBlockingWork.run(lane) { holding.add(1); block.wait() } }
        }
        try await waitUntil("the holders run") { holding.value == limit }
        let ran = Counter()
        let waiting = Task { try await CullBlockingWork.run(lane) { ran.add(1) } }
        try await waitUntil("the job waits") { CullBlockingWork.waitingCount(lane) == 1 }
        waiting.cancel()
        let result = await waiting.result  // returns while every slot is still held
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(CullBlockingWork.waitingCount(lane), 0)
        XCTAssertEqual(CullBlockingWork.runningCount(lane), limit, "the cancelled job took no slot")
        for _ in holders { block.signal() }
        for holder in holders { await holder.value }
        XCTAssertEqual(ran.value, 0)
        let after = try await CullBlockingWork.run(lane) { 7 }
        XCTAssertEqual(after, 7)
        XCTAssertEqual(CullBlockingWork.runningCount(lane), 0, "no slot is left held")
    }

    // MARK: The slots on their own

    /// Newest first, but no request waits forever: after `maxPassOvers` newer requests went ahead of it, the
    /// oldest goes next. Before, a request could wait as long as newer ones kept arriving.
    func testNewestFirstDoesNotStarveTheOldestRequest() async throws {
        let slots = CullBlockingWork.LaneSlots(limit: 1, newestFirst: true, maxPassOvers: 2)
        try await slots.acquire()  // the slot is busy
        let order = OrderLog()
        var tasks: [Task<Void, Error>] = []
        func arrive(_ label: Int) async throws {
            let before = slots.waitingCount
            tasks.append(Task { try await slots.acquire(); order.append(label) })
            try await waitUntil("request \(label) waits") { slots.waitingCount == before + 1 }
        }
        func handOn(expecting count: Int) async throws {
            slots.release()
            try await waitUntil("\(count) granted") { order.values.count == count }
        }
        for label in 0..<4 { try await arrive(label) }  // 0 is the oldest
        try await handOn(expecting: 1)                  // newest: 3 (0 passed over once)
        try await arrive(4)
        try await handOn(expecting: 2)                  // newest: 4 (0 passed over twice)
        try await arrive(5)
        try await handOn(expecting: 3)                  // 0's turn, though 5 is newer
        XCTAssertEqual(order.values, [3, 4, 0])
        // The rest, newest first again.
        for count in 4...6 { try await handOn(expecting: count) }
        XCTAssertEqual(order.values, [3, 4, 0, 5, 2, 1])
        slots.release()
        for task in tasks { try await task.value }
        XCTAssertEqual(slots.runningCount, 0)
        XCTAssertEqual(slots.waitingCount, 0)
    }

    func testFirstComeFirstServedKeepsOrder() async throws {
        let slots = CullBlockingWork.LaneSlots(limit: 1, newestFirst: false)
        try await slots.acquire()
        let order = OrderLog()
        var tasks: [Task<Void, Error>] = []
        for label in 0..<5 {
            tasks.append(Task { try await slots.acquire(); order.append(label) })
            try await waitUntil("request \(label) waits") { slots.waitingCount == label + 1 }
        }
        for count in 1...5 {
            slots.release()
            try await waitUntil("\(count) granted") { order.values.count == count }
        }
        XCTAssertEqual(order.values, [0, 1, 2, 3, 4])
        slots.release()
        for task in tasks { try await task.value }
        XCTAssertEqual(slots.runningCount, 0)
    }

    /// A cancelled waiter leaves at once and takes no slot; a task cancelled before it asks takes none either,
    /// even with a slot free. Before, a cancelled waiter stayed in line until a slot came free, then took it.
    func testCancelledWaitersNeverHoldASlot() async throws {
        let slots = CullBlockingWork.LaneSlots(limit: 1, newestFirst: true)
        try await slots.acquire()
        let waiter = Task { try await slots.acquire() }
        try await waitUntil("the request waits") { slots.waitingCount == 1 }
        waiter.cancel()
        let result = await waiter.result  // no release happened: it returned by leaving the line
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(slots.waitingCount, 0)
        XCTAssertEqual(slots.runningCount, 1)
        slots.release()
        XCTAssertEqual(slots.runningCount, 0, "the slot was not handed to the cancelled request")

        let early = Task {
            while !Task.isCancelled { await Task.yield() }
            try await slots.acquire()
        }
        early.cancel()
        let earlyResult = await early.result
        XCTAssertThrowsError(try earlyResult.get())
        XCTAssertEqual(slots.runningCount, 0)

        // Many requests cancelled at random points while the slot changes hands: every slot comes back.
        let many = (0..<200).map { _ in Task { try await slots.acquire(); slots.release() } }
        for (index, task) in many.enumerated() where index.isMultiple(of: 3) { task.cancel() }
        for task in many { _ = await task.result }
        XCTAssertEqual(slots.runningCount, 0)
        XCTAssertEqual(slots.waitingCount, 0)
        try await slots.acquire()
        slots.release()
    }

    /// `perform` runs its work even when its task is cancelled, and gives the slot back.
    func testPerformRunsWhenCancelled() async throws {
        let lane = CullBlockingWork.Lane.display
        try await waitUntil("the display lane is idle") { CullBlockingWork.runningCount(lane) == 0 }
        let task = Task { () -> Int in
            while !Task.isCancelled { await Task.yield() }
            return await CullBlockingWork.perform(lane) { 5 }
        }
        task.cancel()
        let value = await task.value
        XCTAssertEqual(value, 5)
        XCTAssertEqual(CullBlockingWork.runningCount(lane), 0)
    }
}

private struct TimedOut: Error {}

/// Waits (polling every 2 ms) until `condition` holds; fails after `timeout` seconds. The time-out is long on
/// purpose: it only matters when something is really stuck.
private func waitUntil(_ what: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line,
                       _ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline {
            XCTFail("Timed out waiting: \(what)", file: file, line: line)
            throw TimedOut()
        }
        try await Task.sleep(nanoseconds: 2_000_000)
    }
}

private final class OrderLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [Int] = []
    func append(_ value: Int) { lock.lock(); list.append(value); lock.unlock() }
    var values: [Int] { lock.lock(); defer { lock.unlock() }; return list }
}
