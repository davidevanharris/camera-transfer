import XCTest
@testable import CameraTransfer

// Library Tools: the bounded-parallel helpers (pure; no Photos, no Vision).

final class LibraryToolsParallelTests: XCTestCase {
    func testWorkersStayBetweenOneAndThree() {
        XCTAssertEqual(LTParallel.workers(items: 48, thermal: .nominal, lowPower: false, cores: 6), 3)
        XCTAssertEqual(LTParallel.workers(items: 48, thermal: .nominal, lowPower: true, cores: 6), 2)
        XCTAssertEqual(LTParallel.workers(items: 48, thermal: .fair, lowPower: false, cores: 6), 2)
        XCTAssertEqual(LTParallel.workers(items: 48, thermal: .serious, lowPower: false, cores: 6), 1)
        XCTAssertEqual(LTParallel.workers(items: 48, thermal: .critical, lowPower: true, cores: 6), 1)
    }

    func testWorkersNeverExceedItemsOrCores() {
        XCTAssertEqual(LTParallel.workers(items: 2, thermal: .nominal, lowPower: false, cores: 6), 2)
        XCTAssertEqual(LTParallel.workers(items: 1, thermal: .nominal, lowPower: false, cores: 6), 1)
        XCTAssertEqual(LTParallel.workers(items: 0, thermal: .nominal, lowPower: false, cores: 6), 1)
        XCTAssertEqual(LTParallel.workers(items: 48, thermal: .nominal, lowPower: false, cores: 2), 2)
        XCTAssertEqual(LTParallel.workers(items: 48, thermal: .nominal, lowPower: false, cores: 1), 1)
    }

    func testEveryPositionRunsExactlyOnce() {
        let hits = LTSlots<Int>(count: 200)
        let calls = LTCounter()
        LTParallel.forEach(count: 200, width: 3, isCancelled: { false }) { position in
            _ = calls.next()
            hits.set(position, (hits.value(position) ?? 0) + 1)
        }
        XCTAssertEqual(calls.next(), 200)
        for position in 0..<200 { XCTAssertEqual(hits.value(position), 1, "position \(position)") }
    }

    func testNoMoreThanWidthAtTheSameTime() {
        let lock = NSLock()
        var running = 0
        var peak = 0
        LTParallel.forEach(count: 60, width: 3, isCancelled: { false }) { _ in
            lock.lock(); running += 1; peak = max(peak, running); lock.unlock()
            Thread.sleep(forTimeInterval: 0.002)
            lock.lock(); running -= 1; lock.unlock()
        }
        XCTAssertLessThanOrEqual(peak, 3)
        XCTAssertEqual(running, 0)
    }

    func testCancelStopsStartingNewPositions() {
        let started = LTCounter()
        let cancelled = LTSlots<Bool>(count: 1)
        LTParallel.forEach(count: 1000, width: 1, isCancelled: { cancelled.value(0) ?? false }) { position in
            _ = started.next()
            if position == 4 { cancelled.set(0, true) }
        }
        XCTAssertEqual(started.next(), 5)
    }

    func testEmptyAndSingleWorkerRun() {
        LTParallel.forEach(count: 0, width: 3, isCancelled: { false }) { _ in XCTFail("nothing to run") }
        let order = LTSlots<Int>(count: 5)
        let counter = LTCounter()
        LTParallel.forEach(count: 5, width: 1, isCancelled: { false }) { position in order.set(position, counter.next()) }
        XCTAssertEqual((0..<5).map { order.value($0) }, [0, 1, 2, 3, 4])
    }
}
