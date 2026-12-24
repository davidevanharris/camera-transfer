import XCTest
import UIKit
@testable import CameraTransfer

/// Decisions saved before iOS may suspend or end the app, the overnight task on the CPU-only path, and Ricoh
/// Bluetooth waiters that never hang.
final class LeaveAppSavingTests: XCTestCase {
    // MARK: Finding 9

    /// What iOS would do once the background-task assertion ends: the app may be suspended and then ended
    /// without warning. So at that moment the decision must already be in the file.
    private final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        func add(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return values }
    }

    @MainActor
    func testADecisionMadeJustBeforeLeavingIsOnDiskWhenTheBackgroundTimeEnds() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = ReviewHistoryStore(directory: folder.appendingPathComponent("history"), legacyDecisionsURL: nil)
        let store = CullDecisionStore(directory: folder, reviewHistory: history)
        let probe = Probe()
        let done = expectation(description: "saved")
        let id = CullContentID.file(filename: "IMG_0001.JPG", captureDate: Date(timeIntervalSince1970: 1_700_000_000), size: 1234)
        store.set(.reject, for: [id])
        store.flushBeforeSuspending(keepAlive: {
            probe.add("begin")
            return {
                // The simulated kill: only what is on disk now survives.
                let survived = CullDecisionStore(directory: folder).decision(for: id)
                probe.add("end:\(survived)")
            }
        }, done: { done.fulfill() })
        XCTAssertEqual(probe.all, ["begin"], "the assertion is taken before returning, the write is not done here")
        wait(for: [done], timeout: 10)
        XCTAssertEqual(probe.all, ["begin", "end:\(CullDecision.reject)"])
        XCTAssertTrue(history.records().contains { $0.verdict == .rejected }, "the review history is written too")
    }

    @MainActor
    func testTheRealBackgroundTaskIsEndedOnce() throws {
        let end = CullDecisionStore.applicationKeepAlive()
        end()
        end()  // a second end (iOS's expiry racing the write) does nothing
    }

    /// iOS's expiry handler ends the task before it returns (else iOS ends the app); the write finishing
    /// afterwards, on the write queue, ends nothing a second time. And the other order.
    @MainActor
    func testTheBackgroundTaskIsEndedExactlyOnceWhicheverComesFirst() {
        let ended = Probe()
        let expiryFirst = CullDecisionStore.KeepAliveTask(endTask: { ended.add("\($0.rawValue)") })
        expiryFirst.start(UIBackgroundTaskIdentifier(rawValue: 7))
        expiryFirst.end()  // the expiry handler, on the main thread
        XCTAssertEqual(ended.all, ["7"], "ended before the expiry handler returns")
        let writeDone = expectation(description: "write queue")
        DispatchQueue.global().async {
            expiryFirst.end()  // the write finishing later
            writeDone.fulfill()
        }
        wait(for: [writeDone], timeout: 30)

        let writeFirst = CullDecisionStore.KeepAliveTask(endTask: { ended.add("\($0.rawValue)") })
        writeFirst.start(UIBackgroundTaskIdentifier(rawValue: 8))
        let ending = expectation(description: "ended from the write queue")
        DispatchQueue.global().async {
            writeFirst.end()
            DispatchQueue.main.async { ending.fulfill() }  // after the hop to the main queue it made
        }
        wait(for: [ending], timeout: 30)
        writeFirst.end()  // a late expiry
        XCTAssertEqual(ended.all, ["7", "8"])
    }

    // MARK: Finding 7

    @MainActor
    func testTheOvernightTaskRunsOnTheCPUOnlyPath() {
        let before = BackgroundCompute.isBackground
        defer { BackgroundCompute.set(background: before) }
        BackgroundCompute.set(background: false)
        NightAnalysis.prepareComputeForNightTask(applicationState: .background)
        XCTAssertTrue(BackgroundCompute.cpuOnly, "a background launch for the task uses the CPU only")
        BackgroundCompute.set(background: false)
        NightAnalysis.prepareComputeForNightTask(applicationState: .active)
        XCTAssertFalse(BackgroundCompute.cpuOnly, "in front, the GPU stays allowed")
    }

    // MARK: Finding 10

    @MainActor
    private final class Slot {
        var waiter: CheckedContinuation<Void, Error>?
        func store(_ continuation: CheckedContinuation<Void, Error>) {
            RicohWaiterSlot.store(continuation, in: &waiter) { $0.resume(throwing: RicohBLEError.timeout("test")) }
        }
    }

    @MainActor
    func testARicohWaiterThatIsReplacedIsFailedNotLeftHanging() async throws {
        let slot = Slot()
        let first = Task { @MainActor in
            try await withCheckedThrowingContinuation { slot.store($0) }
        }
        // Wait until the first waiter is stored, then store a second one (an overlapping discovery).
        for _ in 0..<200 where slot.waiter == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertNotNil(slot.waiter)
        let second = Task { @MainActor in
            try await withCheckedThrowingContinuation { slot.store($0) }
        }
        do {
            try await first.value
            XCTFail("the displaced waiter is failed")
        } catch {}
        for _ in 0..<200 where slot.waiter == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        slot.waiter?.resume()
        slot.waiter = nil
        try await second.value

        var waiters: [String: Int] = ["read": 1]
        var failed: [Int] = []
        RicohWaiterSlot.store(2, for: "read", in: &waiters) { failed.append($0) }
        XCTAssertEqual(failed, [1])
        XCTAssertEqual(waiters["read"], 2)
    }
}
