import XCTest
@testable import CameraTransfer

/// The Best Photos queue (which the overnight analysis runs days through, on the main actor, in a background
/// launch) never fetches a day's photos on the main thread. As in MainThreadHangTests: the slow step waits at a
/// gate, and the test checks that the main actor ran other work while the gate was still closed. Code that did
/// the fetch on the main actor could only let the test go on once the gate opened (a safety opening after 30 s).
@MainActor
final class BestDaysMainThreadTests: XCTestCase {
    private final class Gate: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let entered = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var opened = false
        func wait() { entered.signal(); semaphore.wait() }
        func waitUntilEntered(seconds: Double = 30) -> Bool { entered.wait(timeout: .now() + seconds) == .success }
        func open() {
            lock.lock(); opened = true; lock.unlock()
            semaphore.signal()
        }
        var wasOpened: Bool { lock.lock(); defer { lock.unlock() }; return opened }
        func openLater(_ seconds: Double = 30) {
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in open() }
        }
    }

    func testTheDaysPhotosAreFetchedOffTheMainThread() async {
        let directory = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = Gate()
        let fetchedOnMain = LockedFlag()
        let runner = BestDaysRunner(model: BestOfDayModel(), store: BestDayStore(directory: directory), persistent: true)
        runner.countPhotos = { _ in 3 }
        runner.pollNanoseconds = 5_000_000
        runner.prepareDayOverride = { _, _ in
            if Thread.isMainThread { fetchedOnMain.set() }
            gate.wait()
            return nil
        }
        var started = 0
        runner.startDayOverride = { _ in started += 1 }
        var signals = BestDayRunCheck.Signals()
        signals.settled = true
        runner.signalsOverride = { signals }
        runner.picksOverride = { [] }
        await runner.load()
        let day = BestDayKey(Calendar.current.startOfDay(for: Date()))
        runner.enqueue([day])
        // Waits off the main actor for the fetch to begin, then the main actor runs this test on while it waits.
        let entered = await Task.detached { gate.waitUntilEntered() }.value
        XCTAssertTrue(entered, "the fetch started")
        gate.openLater()
        await Task.yield()
        XCTAssertEqual(started, 0, "the day starts only after its fetch")
        XCTAssertFalse(gate.wasOpened, "the main actor was held by the fetch")
        XCTAssertFalse(fetchedOnMain.value)
        gate.open()
        await runner.untilIdle()
        XCTAssertEqual(started, 1)
        XCTAssertNotNil(runner.records[day], "the day finished as before")
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.lock(); flag = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
