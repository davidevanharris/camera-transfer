import XCTest
@testable import CameraTransfer

/// The Best Photos queue runner with a fake single-day pipeline: days run oldest first, each finished day's
/// picks are saved (so it shows its checkmark and opens at once), a stopped day comes back stopped after a
/// relaunch and runs again when queued, up-to-date days are not queued again, and a day that cannot be read
/// fails. Synthetic days only.
@MainActor
final class BestDaysRunnerTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private final class Pipeline {
        var signals = BestDayRunCheck.Signals()
        var started: [Date] = []
        var stops = 0
    }

    private func day(_ offset: Int) -> BestDayKey {
        BestDayKey(Calendar.current.date(byAdding: .day, value: -offset, to: Calendar.current.startOfDay(for: Date()))!)
    }

    private func makeRunner(_ pipeline: Pipeline) -> BestDaysRunner {
        let runner = BestDaysRunner(model: BestOfDayModel(), store: BestDayStore(directory: directory), persistent: true)
        runner.countPhotos = { _ in 12 }
        runner.pollNanoseconds = 5_000_000
        runner.startDayOverride = { pipeline.started.append($0) }
        runner.signalsOverride = { pipeline.signals }
        runner.picksOverride = { [CullContentID(rawValue: "P|a"), CullContentID(rawValue: "F|CARD.JPG|1|2"), CullContentID(rawValue: "V|v")] }
        runner.stopDayOverride = { pipeline.stops += 1 }
        return runner
    }

    private func waitUntil(_ seconds: TimeInterval = 10, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    func testDaysRunOldestFirstAndFinishedDaysAreSavedWithTheirPicks() async {
        let pipeline = Pipeline()
        pipeline.signals.settled = true
        let runner = makeRunner(pipeline)
        await runner.load()
        runner.enqueue([day(1), day(3)])
        await waitUntil { runner.records.count == 2 && !runner.isActive }
        XCTAssertEqual(pipeline.started.map { BestDayKey($0) }, [day(3), day(1)], "oldest first")
        XCTAssertTrue(runner.queue.isEmpty)
        XCTAssertEqual(runner.state(of: day(1)), .done(.upToDate), "the checkmark")
        XCTAssertEqual(runner.records[day(1)]?.picks.map(\.rawValue), ["P|a", "V|v"], "only Photos picks are kept")
        XCTAssertEqual(runner.records[day(1)]?.photoCount, 12)
        let store = BestDayStore(directory: directory)
        await waitUntil { store.load().records.count == 2 }
        XCTAssertEqual(Set(store.load().records.map(\.day)), [day(1), day(3)], "saved: open at once after a relaunch")

        // Up to date: queued again by the night, nothing runs.
        runner.enqueue([day(1)])
        XCTAssertFalse(runner.isActive)
        XCTAssertEqual(pipeline.started.count, 2)
    }

    func testStoppedDayComesBackStoppedAndRunsWhenQueuedAgain() async {
        let pipeline = Pipeline()
        pipeline.signals.sessionRunning = true
        let runner = makeRunner(pipeline)
        await runner.load()
        runner.enqueue([day(2)])
        await waitUntil { runner.queue.running == day(2) && !pipeline.started.isEmpty }
        runner.stop(reason: BestDaysWording.notFinishedOvernight)
        XCTAssertEqual(runner.queue.status(of: day(2)), .stopped(BestDaysWording.notFinishedOvernight))
        XCTAssertEqual(pipeline.stops, 1)
        XCTAssertFalse(runner.isActive)

        // The next launch reads it stopped; queued again (the next night), it runs and finishes.
        let store = BestDayStore(directory: directory)
        await waitUntil { store.load().queue.status(of: self.day(2)) == .stopped(BestDaysWording.notFinishedOvernight) }
        let next = Pipeline()
        next.signals.settled = true
        let relaunched = makeRunner(next)
        await relaunched.load()
        XCTAssertEqual(relaunched.state(of: day(2)), .stopped(BestDaysWording.notFinishedOvernight))
        relaunched.enqueue([day(2)])
        await waitUntil { relaunched.records[self.day(2)] != nil }
        XCTAssertEqual(relaunched.state(of: day(2)), .done(.upToDate))
    }

    func testDayThatCannotBeReadFails() async {
        let pipeline = Pipeline()
        pipeline.signals.lostSource = true
        let runner = makeRunner(pipeline)
        await runner.load()
        runner.enqueue([day(4)])
        await waitUntil { runner.queue.status(of: self.day(4)) == .failed(BestDaysWording.cannotRead) }
        XCTAssertEqual(runner.queue.status(of: day(4)), .failed(BestDaysWording.cannotRead))
        XCTAssertNil(runner.records[day(4)])
    }

    func testOvernightBestPhotosStopsTheQueueCleanlyWhenTheNightEnds() async {
        let pipeline = Pipeline()
        pipeline.signals.sessionRunning = true
        let runner = makeRunner(pipeline)
        await runner.load()
        runner.enqueue([day(1)])
        await waitUntil { runner.queue.running == day(1) }
        // What the adapter does when shouldStop() says the night is over.
        runner.stop(reason: BestDaysWording.notFinishedOvernight)
        XCTAssertEqual(runner.state(of: day(1)), .stopped(BestDaysWording.notFinishedOvernight))
        XCTAssertTrue(BestDayRowState.stopped(BestDaysWording.notFinishedOvernight).canSelect, "it can be ticked or resumed")
    }
}
