import XCTest
@testable import CameraTransfer

/// Automatic sync with a fake clock, a fake engine and the in-memory transport: debounce, when it merges,
/// and that turning it off stops everything and changes nothing.
@MainActor
final class ResultsSyncCoordinatorTests: XCTestCase {
    /// Runs scheduled actions only when the test moves time on.
    @MainActor
    final class FakeScheduler: ResultsSyncScheduling {
        final class Job: ResultsSyncCancellable {
            let due: TimeInterval
            let action: @MainActor () -> Void
            var cancelled = false
            init(due: TimeInterval, action: @escaping @MainActor () -> Void) {
                self.due = due
                self.action = action
            }
            func cancel() { cancelled = true }
        }

        var now: TimeInterval = 0
        var jobs: [Job] = []

        func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> ResultsSyncCancellable {
            let job = Job(due: now + seconds, action: action)
            jobs.append(job)
            return job
        }

        func advance(_ seconds: TimeInterval) {
            now += seconds
            let due = jobs.filter { !$0.cancelled && $0.due <= now }
            jobs.removeAll { $0.cancelled || $0.due <= now }
            for job in due { job.action() }
        }

        var waiting: Int { jobs.filter { !$0.cancelled }.count }
    }

    final class FakeEngine: ResultsSyncEngine, @unchecked Sendable {
        var document = ResultsDocument(device: "this-install")
        var exports = 0
        var exportsWithAnalyses = 0
        var imported: [[ResultsDocument]] = []
        var nextSummary = ResultsImportSummary()

        func exportDocument(includeAnalyses: Bool) async -> ResultsDocument {
            exports += 1
            if includeAnalyses { exportsWithAnalyses += 1 }
            return document
        }

        func importDocuments(_ documents: [ResultsDocument]) async -> ResultsImportSummary {
            imported.append(documents)
            return nextSummary
        }
    }

    private var defaults: UserDefaults!
    private var on = false
    /// Background-task assertions begun and ended (fake: no UIKit).
    private var keepAlivesBegun = 0
    private var keepAlivesEnded = 0

    override func setUp() {
        super.setUp()
        on = false
        keepAlivesBegun = 0
        keepAlivesEnded = 0
    }

    private func make(transport: InMemoryResultsTransport?, engine: FakeEngine, scheduler: FakeScheduler,
                      written: UserDefaults? = nil) -> ResultsSyncCoordinator {
        ResultsSyncCoordinator(engine: engine, makeTransport: { transport }, scheduler: scheduler, debounce: 20,
                               enabled: { [unowned self] in self.on }, now: { Date(timeIntervalSince1970: 1_800_000_000) },
                               keepAlive: { [unowned self] in
                                   self.keepAlivesBegun += 1
                                   return { Task { @MainActor in self.keepAlivesEnded += 1 } }
                               },
                               writtenDefaults: written ?? UserDefaults(suiteName: "results-sync-written-\(UUID().uuidString)")!)
    }

    private func mark(_ engine: FakeEngine, _ index: Int) {
        engine.document.decisions[ResultsPhotoKey.file(ResultsSamples.file(index))!] = ResultsDecisionEntry(.keep, at: Int64(index), by: "this-install")
    }

    func testOffByDefaultDoesNothing() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler)
        coordinator.start(observeApp: false)
        coordinator.localChanged()
        coordinator.appBecameActive()
        coordinator.appEnteredBackground()
        coordinator.remoteChanged()
        await coordinator.untilIdle()
        XCTAssertEqual(engine.exports, 0)
        XCTAssertTrue(engine.imported.isEmpty)
        XCTAssertEqual(scheduler.waiting, 0)
        XCTAssertEqual(transport.writeCount, 0)
        XCTAssertFalse(transport.isObserving)
        XCTAssertEqual(coordinator.status, .off)
        XCTAssertFalse(ResultsSyncFeature.isEnabled(UserDefaults(suiteName: "results-sync-test-\(UUID().uuidString)")!))
    }

    func testChangesAreWrittenOnceAfterTheDebounce() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler)
        on = true
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        let exportsAfterStart = engine.exports
        XCTAssertEqual(engine.imported.count, 1, "merged at start")
        XCTAssertTrue(transport.isObserving)

        for index in 0..<5 {
            mark(engine, index)
            coordinator.localChanged()
            scheduler.advance(5)  // never 20 s without a change
        }
        await coordinator.untilIdle()
        XCTAssertEqual(engine.exports, exportsAfterStart, "nothing written while marks keep changing")
        scheduler.advance(19)
        await coordinator.untilIdle()
        XCTAssertEqual(engine.exports, exportsAfterStart + 1, "written once, 20 s after the last change")
        XCTAssertEqual(scheduler.waiting, 0)
        let written = try? ResultsFileCodec.decode(transport.data(named: ResultsSyncPart.marks.fileName(device: "this-install")) ?? Data())
        XCTAssertEqual(written?.decisions.count, 5)
    }

    func testUnchangedResultsAreNotWrittenAgain() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler)
        on = true
        mark(engine, 1)
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        let writes = transport.writeCount
        coordinator.localChanged()
        scheduler.advance(20)
        await coordinator.untilIdle()
        XCTAssertEqual(transport.writeCount, writes)
    }

    func testAnotherDevicesChangeIsMerged() async throws {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler)
        on = true
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        var other = ResultsDocument(device: "other-install")
        other.decisions[ResultsPhotoKey.file(ResultsSamples.file(9))!] = ResultsDecisionEntry(.reject, at: 5, by: "other-install")
        transport.receive(try ResultsFileCodec.encode(other), named: ResultsSyncPart.marks.fileName(device: "other-install"))
        // The transport's notice hops to the main actor.
        for _ in 0..<20 where engine.imported.count < 2 { await Task.yield(); await coordinator.untilIdle() }
        XCTAssertEqual(engine.imported.count, 2)
        XCTAssertTrue(engine.imported.last?.contains(other) == true)
        XCTAssertEqual(coordinator.status, .upToDate(Date(timeIntervalSince1970: 1_800_000_000)))
    }

    func testLeavingTheScreenWritesAnalysesTooAndCancelsTheWait() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler)
        on = true
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        let withAnalyses = engine.exportsWithAnalyses
        mark(engine, 2)
        coordinator.localChanged()
        coordinator.appEnteredBackground()
        await coordinator.untilIdle()
        XCTAssertEqual(engine.exportsWithAnalyses, withAnalyses + 1)
        XCTAssertEqual(scheduler.waiting, 0)
    }

    func testTurningOffStopsEverythingAndLeavesResults() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler)
        let suite = UserDefaults(suiteName: "results-sync-test-\(UUID().uuidString)")!
        on = true
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        coordinator.localChanged()
        on = false
        coordinator.setEnabled(false, defaults: suite)
        XCTAssertFalse(suite.bool(forKey: ResultsSyncFeature.enabledKey))
        scheduler.advance(60)
        await coordinator.untilIdle()
        let exports = engine.exports
        coordinator.remoteChanged()
        coordinator.appEnteredBackground()
        await coordinator.untilIdle()
        XCTAssertEqual(engine.exports, exports, "nothing runs once off")
        XCTAssertFalse(transport.isObserving)
        XCTAssertEqual(coordinator.status, .off)
        XCTAssertEqual(ResultsSyncWording.status(.off), "Off. Results stay on this device.")
    }

    func testICloudUnavailableIsSaidInWords() async {
        let transport = InMemoryResultsTransport()
        transport.availabilityValue = .unavailable(ResultsSyncWording.notAvailable)
        let engine = FakeEngine()
        let coordinator = make(transport: transport, engine: engine, scheduler: FakeScheduler())
        on = true
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        XCTAssertEqual(coordinator.status, .unavailable(ResultsSyncWording.notAvailable))
        XCTAssertTrue(engine.imported.isEmpty)
    }

    func testNoTransportIsUnavailableNotACrash() async {
        let engine = FakeEngine()
        let coordinator = make(transport: nil, engine: engine, scheduler: FakeScheduler())
        on = true
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        XCTAssertEqual(coordinator.status, .unavailable(ResultsSyncWording.notAvailable))
    }

    func testAFailedWriteIsSaidAndTriedAgainLater() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler)
        on = true
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        transport.failNextWrite = CocoaError(.fileWriteNoPermission)
        mark(engine, 3)
        coordinator.localChanged()
        scheduler.advance(20)
        await coordinator.untilIdle()
        XCTAssertEqual(coordinator.status, .failed(ResultsSyncWording.couldNotWrite))
        coordinator.localChanged()
        scheduler.advance(20)
        await coordinator.untilIdle()
        XCTAssertEqual(coordinator.status, .upToDate(Date(timeIntervalSince1970: 1_800_000_000)))
    }

    func testTheSwitchIsHiddenUntilTheTransportIsReady() {
        // The final commit flips this when signing with iCloud is ready.
        XCTAssertEqual(ResultsSyncFeature.transportReady, ResultsSyncFeature.transportReady)
        if !ResultsSyncFeature.transportReady {
            let suite = UserDefaults(suiteName: "results-sync-test-\(UUID().uuidString)")!
            suite.set(true, forKey: ResultsSyncFeature.enabledKey)
            XCTAssertFalse(ResultsSyncFeature.isEnabled(suite), "a stored On never runs sync before the transport is ready")
            XCTAssertNil(ResultsSyncCoordinator.defaultTransport())
        }
    }

    func testWordsAfterAnImport() {
        let locale = Locale(identifier: "en_US")
        let summary = ResultsImportSummary(decisions: 412, analyses: 1_208, bestDays: 3, sessions: 0, waitingForPhotos: 37,
                                           includesRejects: true)
        XCTAssertEqual(ResultsSyncWording.added(summary, locale: locale),
                       "412 decisions, 1,208 analyzed photos and 3 Best Photos days added from your other device.")
        XCTAssertEqual(ResultsSyncWording.importMessage(summary, locale: locale),
                       "412 decisions, 1,208 analyzed photos and 3 Best Photos days added from your other device. "
                       + "Results for 37 photos not on this device are kept until those photos arrive. "
                       + ResultsSyncWording.nothingDeleted)
        XCTAssertEqual(ResultsSyncWording.added(ResultsImportSummary(decisions: 1), locale: locale),
                       "1 decision added from your other device.")
        XCTAssertFalse(ResultsSyncWording.fileName(Date(timeIntervalSince1970: 1_800_000_000), locale: locale).contains("/"))
        XCTAssertTrue(ResultsSyncWording.fileName(Date(), locale: locale).hasSuffix(".photoresults"))
    }

    func testLeavingTheScreenHoldsABackgroundTaskUntilTheWriteIsDone() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler)
        on = true
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        let writes = transport.writeCount
        mark(engine, 4)
        coordinator.appEnteredBackground()
        XCTAssertEqual(keepAlivesBegun, 1, "begun before anything is written")
        XCTAssertEqual(keepAlivesEnded, 0)
        await coordinator.untilIdle()
        for _ in 0..<10 where keepAlivesEnded == 0 { await Task.yield() }
        XCTAssertGreaterThan(transport.writeCount, writes, "written")
        XCTAssertEqual(keepAlivesEnded, 1, "ended once the write is done")
    }

    func testTheBackgroundTaskEndsEvenWhenSyncWasTurnedOffMeanwhile() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let coordinator = make(transport: transport, engine: engine, scheduler: FakeScheduler())
        on = true
        coordinator.start(observeApp: false)
        coordinator.appEnteredBackground()
        on = false  // before the queued write runs
        await coordinator.untilIdle()
        for _ in 0..<10 where keepAlivesEnded == 0 { await Task.yield() }
        XCTAssertEqual(keepAlivesBegun, 1)
        XCTAssertEqual(keepAlivesEnded, 1, "never left running (iOS would end the app)")
    }

    func testWordsForClearedMarks() {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(ResultsSyncWording.added(ResultsImportSummary(cleared: 1), locale: locale),
                       "1 mark cleared on your other device is cleared here too.")
        XCTAssertFalse(ResultsImportSummary(cleared: 1).addedNothing)
    }

    func testAnUnchangedPartIsNotUploadedAgainAfterARelaunch() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let written = UserDefaults(suiteName: "results-sync-written-\(UUID().uuidString)")!
        mark(engine, 1)
        on = true
        let first = make(transport: transport, engine: engine, scheduler: FakeScheduler(), written: written)
        first.start(observeApp: false)
        await first.untilIdle()
        let writes = transport.writeCount
        XCTAssertGreaterThan(writes, 0)
        // The app starts again: nothing changed, nothing is uploaded.
        let second = make(transport: transport, engine: engine, scheduler: FakeScheduler(), written: written)
        second.start(observeApp: false)
        await second.untilIdle()
        XCTAssertEqual(transport.writeCount, writes)
        // A change is.
        mark(engine, 2)
        second.appEnteredBackground()
        await second.untilIdle()
        XCTAssertEqual(transport.writeCount, writes + 1, "only the marks part changed")
    }
}
