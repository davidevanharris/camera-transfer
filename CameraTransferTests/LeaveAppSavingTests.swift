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

}
