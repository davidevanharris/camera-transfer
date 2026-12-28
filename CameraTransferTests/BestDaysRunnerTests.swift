import XCTest
@testable import CameraTransfer

/// The Best Photos queue runner with a fake single-day pipeline: days run oldest first, each finished day's
/// picks are saved (so it shows its checkmark and opens at once), a stopped day comes back stopped after a
/// relaunch and runs again when queued, up-to-date days are not queued again, and a day that cannot be read
/// fails. Synthetic days only. Every wait here is on the runner's own signals (its loop ending, its saves
/// landing, the fake pipeline being started), never on the clock, so a slow, busy machine cannot fail them.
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
        /// One element each time the runner starts a day.
        let starts: AsyncStream<Date>
        let startsContinuation: AsyncStream<Date>.Continuation
        init() { (starts, startsContinuation) = AsyncStream.makeStream(of: Date.self) }

        /// Returns once the runner has started a day (at once if it already has).
        func firstStart() async {
            for await _ in starts { return }
        }
    }

    private func day(_ offset: Int) -> BestDayKey {
        BestDayKey(Calendar.current.date(byAdding: .day, value: -offset, to: Calendar.current.startOfDay(for: Date()))!)
    }

    private func makeRunner(_ pipeline: Pipeline) -> BestDaysRunner {
        let runner = BestDaysRunner(model: BestOfDayModel(), store: BestDayStore(directory: directory), persistent: true)
        runner.countPhotos = { _ in 12 }
        runner.pollNanoseconds = 5_000_000
        runner.startDayOverride = { date in
            pipeline.started.append(date)
            pipeline.startsContinuation.yield(date)
        }
        runner.signalsOverride = { pipeline.signals }
        runner.picksOverride = { [CullContentID(rawValue: "P|a"), CullContentID(rawValue: "F|CARD.JPG|1|2"), CullContentID(rawValue: "V|v")] }
        runner.stopDayOverride = { pipeline.stops += 1 }
        return runner
    }

    func testDaysRunOldestFirstAndFinishedDaysAreSavedWithTheirPicks() async {
        let pipeline = Pipeline()
        pipeline.signals.settled = true
        let runner = makeRunner(pipeline)
        await runner.load()
        runner.enqueue([day(1), day(3)])
        await runner.untilIdle()
        XCTAssertEqual(runner.records.count, 2)
        XCTAssertFalse(runner.isActive)
        XCTAssertEqual(pipeline.started.map { BestDayKey($0) }, [day(3), day(1)], "oldest first")
        XCTAssertTrue(runner.queue.isEmpty)
        XCTAssertEqual(runner.state(of: day(1)), .done(.upToDate), "the checkmark")
        XCTAssertEqual(runner.records[day(1)]?.picks.map(\.rawValue), ["P|a", "V|v"], "only Photos picks are kept")
        XCTAssertEqual(runner.records[day(1)]?.photoCount, 12)
        // Idle means saved: read straight away, no waiting for the writer.
        let store = BestDayStore(directory: directory)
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
        await pipeline.firstStart()
        XCTAssertEqual(runner.queue.running, day(2))
        runner.stop(reason: BestDaysWording.notFinishedOvernight)
        XCTAssertEqual(runner.queue.status(of: day(2)), .stopped(BestDaysWording.notFinishedOvernight))
        XCTAssertEqual(pipeline.stops, 1)
        XCTAssertFalse(runner.isActive)

        // The next launch reads it stopped; queued again (the next night), it runs and finishes.
        await runner.savesFinished()
        let store = BestDayStore(directory: directory)
        XCTAssertEqual(store.load().queue.status(of: day(2)), .stopped(BestDaysWording.notFinishedOvernight))
        let next = Pipeline()
        next.signals.settled = true
        let relaunched = makeRunner(next)
        await relaunched.load()
        XCTAssertEqual(relaunched.state(of: day(2)), .stopped(BestDaysWording.notFinishedOvernight))
        relaunched.enqueue([day(2)])
        await relaunched.untilIdle()
        XCTAssertNotNil(relaunched.records[day(2)])
        XCTAssertEqual(relaunched.state(of: day(2)), .done(.upToDate))
    }

    func testDayThatCannotBeReadFails() async {
        let pipeline = Pipeline()
        pipeline.signals.lostSource = true
        let runner = makeRunner(pipeline)
        await runner.load()
        runner.enqueue([day(4)])
        await runner.untilIdle()
        XCTAssertEqual(runner.queue.status(of: day(4)), .failed(BestDaysWording.cannotRead))
        XCTAssertNil(runner.records[day(4)])
    }

    func testOvernightBestPhotosStopsTheQueueCleanlyWhenTheNightEnds() async {
        let pipeline = Pipeline()
        pipeline.signals.sessionRunning = true
        let runner = makeRunner(pipeline)
        await runner.load()
        runner.enqueue([day(1)])
        await pipeline.firstStart()
        XCTAssertEqual(runner.queue.running, day(1))
        // What the adapter does when shouldStop() says the night is over.
        runner.stop(reason: BestDaysWording.notFinishedOvernight)
        XCTAssertEqual(runner.state(of: day(1)), .stopped(BestDaysWording.notFinishedOvernight))
        XCTAssertTrue(BestDayRowState.stopped(BestDaysWording.notFinishedOvernight).canSelect, "it can be ticked or resumed")
    }

    /// night-library-05: a card or folder session left open in Best Photos shares the queue's model; the
    /// overnight queue must see it and leave it (it replaced it with a day).
    func testACardSessionLeftOpenIsNotADaySession() throws {
        let model = BestOfDayModel()
        XCTAssertFalse(model.holdsNonDaySession)
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        model.start(folder: folder, day: nil)
        defer { model.close() }
        XCTAssertTrue(model.holdsNonDaySession, "the overnight queue skips its days rather than replace this")
    }

    /// The race seen on a busy machine: the runner went idle (and the night reported done) while the finished
    /// day's save still sat in the writer queue. The writer is held back here; the runner must not go idle
    /// until the day is on disk, and a stop must be on disk once `savesFinished` returns.
    func testRunnerIsNotIdleUntilFinishedDaysAreOnDisk() async {
        let pipeline = Pipeline()
        pipeline.signals.settled = true
        let runner = makeRunner(pipeline)
        await runner.load()
        let hold = DispatchSemaphore(value: 0)
        BestDaysRunner.writer.async { hold.wait() }
        runner.enqueue([day(5)])
        await pipeline.firstStart()
        // Release the writer only after the runner has had every chance to finish without it.
        Task.detached {
            try? await Task.sleep(nanoseconds: 200_000_000)
            hold.signal()
        }
        await runner.untilIdle()
        XCTAssertFalse(runner.isActive)
        let saved = BestDayStore(directory: directory).load()
        XCTAssertEqual(saved.records.map(\.day), [day(5)], "on disk the moment the runner is idle")
        XCTAssertTrue(saved.queue.isEmpty)

        let stopping = Pipeline()
        stopping.signals.sessionRunning = true
        let second = makeRunner(stopping)
        await second.load()
        second.enqueue([day(6)])
        await stopping.firstStart()
        let held = DispatchSemaphore(value: 0)
        BestDaysRunner.writer.async { held.wait() }
        second.stop(reason: BestDaysWording.notFinishedOvernight)
        Task.detached {
            try? await Task.sleep(nanoseconds: 200_000_000)
            held.signal()
        }
        await second.savesFinished()
        XCTAssertEqual(BestDayStore(directory: directory).load().queue.status(of: day(6)),
                       .stopped(BestDaysWording.notFinishedOvernight))
    }
}
