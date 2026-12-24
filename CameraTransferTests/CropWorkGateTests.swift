import XCTest
@testable import CameraTransfer

final class CropWorkGateTests: XCTestCase {
    private actor Meter {
        var now = 0
        var peak = 0
        var done = 0
        func enter() { now += 1; peak = max(peak, now) }
        func leave() { now -= 1; done += 1 }
    }

    /// Waits (briefly) until `condition` holds on the gate.
    private func waitUntil(_ gate: CropWorkGate, timeout: TimeInterval = 2, _ condition: @escaping (Int, Int) -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition(await gate.running, await gate.waiting) { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    func testNeverMoreThanTheLimitAtOnce() async {
        let gate = CropWorkGate(limit: 2)
        let meter = Meter()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    do { try await gate.acquire() } catch { return }
                    await meter.enter()
                    try? await Task.sleep(nanoseconds: 3_000_000)
                    await meter.leave()
                    await gate.release()
                }
            }
        }
        let peak = await meter.peak
        let done = await meter.done
        XCTAssertLessThanOrEqual(peak, 2)
        XCTAssertEqual(done, 20)
        let running = await gate.running
        XCTAssertEqual(running, 0)
    }

    func testACancelledWaiterNeverRunsAndTakesNoSlot() async throws {
        let gate = CropWorkGate(limit: 1)
        try await gate.acquire()
        let waiter = Task { () -> Bool in
            do { try await gate.acquire(); return true } catch { return false }
        }
        await waitUntil(gate) { _, waiting in waiting == 1 }
        let queued = await gate.waiting
        XCTAssertEqual(queued, 1)
        waiter.cancel()
        let got = await waiter.value
        XCTAssertFalse(got)
        let waitingAfter = await gate.waiting
        let runningAfter = await gate.running
        XCTAssertEqual(waitingAfter, 0)
        XCTAssertEqual(runningAfter, 1)
        await gate.release()
        let runningEnd = await gate.running
        XCTAssertEqual(runningEnd, 0)
    }

    func testAnAlreadyCancelledTaskIsTurnedAway() async {
        let gate = CropWorkGate(limit: 3)
        let task = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { try await gate.acquire(); return true } catch { return false }
        }
        let got = await task.value
        XCTAssertFalse(got)
        let running = await gate.running
        XCTAssertEqual(running, 0)
    }

    func testReleaseHandsTheSlotToTheNextWaiter() async throws {
        let gate = CropWorkGate(limit: 1)
        try await gate.acquire()
        let waiter = Task { () -> Bool in
            do { try await gate.acquire(); return true } catch { return false }
        }
        await waitUntil(gate) { _, waiting in waiting == 1 }
        await gate.release()
        let got = await waiter.value
        XCTAssertTrue(got)
        let running = await gate.running
        XCTAssertEqual(running, 1)
        await gate.release()
        let end = await gate.running
        XCTAssertEqual(end, 0)
    }

    func testLimitIsAtLeastOne() async {
        let limit = await CropWorkGate(limit: 0).limit
        XCTAssertEqual(limit, 1)
    }
}
