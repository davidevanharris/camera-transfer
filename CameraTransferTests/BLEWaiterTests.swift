import XCTest
@testable import CameraTransfer

/// Bluetooth waiters: each waiter owns its timeout, and a late cancel only takes its own read.
@MainActor
final class BLEWaiterTests: XCTestCase {
    private struct Timeout: Error {}

    /// An earlier caller's timer fails only that caller; a later caller still waiting gets power-on.
    func testTimeoutFailsOnlyItsOwnWaiter() async throws {
        let waiters = BLEPoweredOnWaiters()
        let first = waiters.makeToken()
        let second = waiters.makeToken()
        let firstTask = Task { @MainActor in
            try await withCheckedThrowingContinuation { waiters.add($0, token: first) }
        }
        let secondTask = Task { @MainActor in
            try await withCheckedThrowingContinuation { waiters.add($0, token: second) }
        }
        while waiters.count < 2 { await Task.yield() }

        XCTAssertTrue(waiters.timeOut(first, with: Timeout()))
        do {
            try await firstTask.value
            XCTFail("the first waiter timed out")
        } catch {
            XCTAssertTrue(error is Timeout)
        }
        XCTAssertEqual(waiters.count, 1, "the second waiter is still waiting")

        waiters.resumeAll()
        try await secondTask.value
        XCTAssertEqual(waiters.count, 0)
        XCTAssertFalse(waiters.timeOut(second, with: Timeout()), "a resumed waiter is never resumed again")
    }

    func testFailAllResumesEveryWaiterOnce() async {
        let waiters = BLEPoweredOnWaiters()
        let token = waiters.makeToken()
        let task = Task { @MainActor in
            try await withCheckedThrowingContinuation { waiters.add($0, token: token) }
        }
        while waiters.count < 1 { await Task.yield() }
        waiters.failAll(Timeout())
        do {
            try await task.value
            XCTFail("failed")
        } catch {
            XCTAssertTrue(error is Timeout)
        }
        XCTAssertFalse(waiters.timeOut(token, with: Timeout()))
    }

    /// A late cancel of an old read leaves a newer read of the same characteristic alone.
    func testTakeOnlyRemovesTheMatchingToken() {
        var slots: [String: Int] = ["battery": 2]
        XCTAssertNil(RicohWaiterSlot.take("battery", from: &slots, if: { $0 == 1 }))
        XCTAssertEqual(slots["battery"], 2)
        XCTAssertEqual(RicohWaiterSlot.take("battery", from: &slots, if: { $0 == 2 }), 2)
        XCTAssertNil(slots["battery"])
    }
}
