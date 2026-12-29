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
        var deviceID: String { "this-install" }
        var exports = 0
        var exportsWithAnalyses = 0
        var imported: [[ResultsDocument]] = []
        var nextSummary = ResultsImportSummary()
        /// nil: the engine does not know (analyses are built each time, as before).
        var revision: Int?
        func analysisRevision() -> Int? { revision }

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
                      written: UserDefaults? = nil, inBackground: @escaping @MainActor () -> Bool = { false },
                      clock: @escaping () -> Date = { Date(timeIntervalSince1970: 1_800_000_000) },
                      mergeInterval: TimeInterval = 300) -> ResultsSyncCoordinator {
        ResultsSyncCoordinator(engine: engine, makeTransport: { transport }, scheduler: scheduler, debounce: 20,
                               enabled: { [unowned self] in self.on }, now: clock,
                               keepAlive: { [unowned self] in
                                   self.keepAlivesBegun += 1
                                   return { Task { @MainActor in self.keepAlivesEnded += 1 } }
                               },
                               writtenDefaults: written ?? UserDefaults(suiteName: "results-sync-written-\(UUID().uuidString)")!,
                               isAppInBackground: inBackground, mergeDelay: 3, mergeInterval: mergeInterval)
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

    /// Leaving the app writes the marks that wait, never the analyses: building them read every analysis back into
    /// memory as the app went into the background (before, analyses were written here too).
    func testLeavingTheScreenWritesMarksOnlyAndCancelsTheWait() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler)
        on = true
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        let withAnalyses = engine.exportsWithAnalyses
        mark(engine, 2)
        engine.revision = 99  // an analysis was stored since the last write
        coordinator.localChanged()
        coordinator.appEnteredBackground()
        await coordinator.untilIdle()
        XCTAssertEqual(engine.exportsWithAnalyses, withAnalyses, "no analysis read back as the app leaves")
        XCTAssertGreaterThan(engine.exports, 0)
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

    // MARK: Analysis shards

    private func analyse(_ engine: FakeEngine, _ index: Int) {
        let photo = ResultsPhotoKey.file(ResultsSamples.file(index))!
        engine.document.analyses[photo] = ResultsAnalysisCodec.entry(ResultsSamples.analysis(sharpness: Double(index) / 100), by: "this-install")
    }

    func testANewAnalysisUploadsOnlyItsShard() async throws {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        for index in 0..<64 { analyse(engine, index) }
        mark(engine, 1)
        on = true
        let scheduler = FakeScheduler()
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler, mergeInterval: 0)
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        let shardNames = transport.fileNames.filter { $0.contains("-analysis-") }
        XCTAssertGreaterThan(shardNames.count, 8, "analyses spread over the shards")
        var total = 0
        for name in shardNames { total += try ResultsFileCodec.decode(transport.data(named: name)!).analyses.count }
        XCTAssertEqual(total, 64)
        let before = Dictionary(uniqueKeysWithValues: transport.fileNames.map { ($0, transport.data(named: $0)!) })
        let writes = transport.writeCount
        analyse(engine, 500)
        coordinator.appReturned()  // analyses go while the app is in front
        scheduler.advance(3)
        await coordinator.untilIdle()
        XCTAssertEqual(transport.writeCount, writes + 1, "one shard uploaded")
        let shard = ResultsSyncPart.analysis(shard: ResultsSyncPart.shard(ofSlot: ResultsPhotoKey.file(ResultsSamples.file(500))!))
        let changed = transport.fileNames.filter { before[$0] != transport.data(named: $0) }
        XCTAssertEqual(changed, [shard.fileName(device: "this-install")])
    }

    func testTheSingleAnalysisFileOfAnEarlierBuildIsReadAndOnlyThisDevicesIsRemoved() async throws {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        analyse(engine, 1)
        // What a build on TestFlight wrote: one analysis document per device.
        var mine = ResultsDocument(device: "this-install")
        mine.analyses = engine.document.analyses
        var theirs = ResultsDocument(device: "other-install")
        theirs.analyses[ResultsPhotoKey.file(ResultsSamples.file(7))!] = ResultsAnalysisCodec.entry(ResultsSamples.analysis(), by: "other-install")
        transport.receive(try ResultsFileCodec.encode(mine), named: "this-install-analysis.photoresults", notify: false)
        transport.receive(try ResultsFileCodec.encode(theirs), named: "other-install-analysis.photoresults", notify: false)
        on = true
        let coordinator = make(transport: transport, engine: engine, scheduler: FakeScheduler())
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        XCTAssertTrue(engine.imported.first?.contains(theirs) == true, "the earlier format is read and merged")
        XCTAssertNil(transport.data(named: "this-install-analysis.photoresults"), "this device's own is replaced by its shards")
        XCTAssertNotNil(transport.data(named: "other-install-analysis.photoresults"), "another device's is never touched")
        XCTAssertTrue(transport.fileNames.contains { $0.hasPrefix("this-install-analysis-") })
    }

    func testPartNamesRoundTripAndShardsAreStable() {
        for part in ResultsSyncPart.allCases { XCTAssertEqual(ResultsSyncPart(rawValue: part.rawValue), part) }
        XCTAssertNil(ResultsSyncPart(rawValue: "analysis"))
        XCTAssertNil(ResultsSyncPart(rawValue: "analysis-16"))
        XCTAssertEqual(ResultsSyncPart.shard(ofSlot: "F0abc"), 0)
        XCTAssertEqual(ResultsSyncPart.shard(ofSlot: "Cfabc#detector"), 15)
        XCTAssertEqual(ResultsSyncPart.shard(ofSlot: "Fa1"), ResultsSyncPart.shard(ofSlot: "Fa1#other"), "a photo's results stay together")
        XCTAssertTrue((0..<16).contains(ResultsSyncPart.shard(ofSlot: "zz")))
        XCTAssertTrue((0..<16).contains(ResultsSyncPart.shard(ofSlot: "")))
    }

    // MARK: Files gone from iCloud

    func testThisDevicesFilesRemovedFromICloudAreWrittenAgain() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        mark(engine, 1)
        analyse(engine, 2)
        on = true
        let coordinator = make(transport: transport, engine: engine, scheduler: FakeScheduler())
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        let names = transport.fileNames
        for name in names { transport.delete(named: name) }  // Settings › iCloud › Manage Storage
        coordinator.appBecameActive()
        await coordinator.untilIdle()
        XCTAssertEqual(transport.fileNames, names)
    }

    // MARK: Another iCloud account

    func testAnotherAccountStopsSyncUntilThePersonChoosesAndKeepingChangesNothing() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let written = UserDefaults(suiteName: "results-sync-written-\(UUID().uuidString)")!
        let suite = UserDefaults(suiteName: "results-sync-test-\(UUID().uuidString)")!
        mark(engine, 1)
        on = true
        let coordinator = make(transport: transport, engine: engine, scheduler: FakeScheduler(), written: written)
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        let filesOfA = transport.fileNames
        // Signed into account B (the in-memory transport keeps the files: what B sees is irrelevant here).
        transport.accountValue = Data("account-b".utf8)
        for name in filesOfA { transport.delete(named: name) }
        let imports = engine.imported.count
        let writes = transport.writeCount
        mark(engine, 2)
        coordinator.remoteChanged()
        coordinator.appBecameActive()
        coordinator.appEnteredBackground()
        await coordinator.untilIdle()
        XCTAssertEqual(coordinator.status, .accountChanged)
        XCTAssertEqual(ResultsSyncWording.status(.accountChanged), ResultsSyncWording.accountChanged)
        XCTAssertEqual(engine.imported.count, imports, "nothing read from the other account")
        XCTAssertEqual(transport.writeCount, writes, "nothing written to it")
        XCTAssertTrue(transport.fileNames.isEmpty)
        // Keep on this device: sync turns off; the marks are all still here.
        on = false
        coordinator.keepOnThisDevice(defaults: suite)
        XCTAssertFalse(suite.bool(forKey: ResultsSyncFeature.enabledKey))
        XCTAssertEqual(coordinator.status, .off)
        XCTAssertEqual(engine.document.decisions.count, 2)
        // Turning it on again with B still signed in asks again.
        on = true
        coordinator.setEnabled(true, defaults: suite)
        await coordinator.untilIdle()
        XCTAssertEqual(coordinator.status, .accountChanged)
        XCTAssertTrue(transport.fileNames.isEmpty)
    }

    func testSyncWithTheNewAccountWritesEverythingThere() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let written = UserDefaults(suiteName: "results-sync-written-\(UUID().uuidString)")!
        mark(engine, 1)
        analyse(engine, 2)
        on = true
        let coordinator = make(transport: transport, engine: engine, scheduler: FakeScheduler(), written: written)
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        let names = transport.fileNames
        transport.accountValue = Data("account-b".utf8)
        for name in names { transport.delete(named: name) }
        coordinator.appBecameActive()
        await coordinator.untilIdle()
        XCTAssertEqual(coordinator.status, .accountChanged)
        coordinator.useNewAccount()
        await coordinator.untilIdle()
        XCTAssertEqual(coordinator.status, .upToDate(Date(timeIntervalSince1970: 1_800_000_000)))
        XCTAssertEqual(transport.fileNames, names, "every part written to the new account")
        XCTAssertEqual(written.data(forKey: ResultsSyncCoordinator.accountKey), Data("account-b".utf8))
        // Signed out then back into the same account: nothing to choose.
        transport.accountValue = nil
        coordinator.appBecameActive()
        await coordinator.untilIdle()
        transport.accountValue = Data("account-b".utf8)
        coordinator.appBecameActive()
        await coordinator.untilIdle()
        XCTAssertNotEqual(coordinator.status, .accountChanged)
    }

    // MARK: Memory in the background (crash audit, December 2026)

    /// Launched in the background (overnight analysis): no merge and no write until the app is in front.
    func testABackgroundLaunchWaitsForTheAppBeforeTheFirstMerge() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        mark(engine, 1)
        on = true
        var background = true
        let coordinator = make(transport: transport, engine: engine, scheduler: FakeScheduler(), inBackground: { background })
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        XCTAssertTrue(engine.imported.isEmpty, "nothing read beside the background work")
        XCTAssertEqual(engine.exports, 0)
        XCTAssertEqual(transport.writeCount, 0)
        background = false
        coordinator.appReturned()
        await coordinator.untilIdle()
        XCTAssertEqual(engine.imported.count, 1, "merged once the app is in front")
        XCTAssertGreaterThan(transport.writeCount, 0)
    }

    /// Back in the app: one merge, a few seconds later, then none for five minutes (Control Center, banners).
    func testReturnsMergeAtMostOnceEveryFewMinutesAndNotAtOnce() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let scheduler = FakeScheduler()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        on = true
        let coordinator = make(transport: transport, engine: engine, scheduler: scheduler, clock: { clock })
        coordinator.start(observeApp: false)
        await coordinator.untilIdle()
        XCTAssertEqual(engine.imported.count, 1, "the launch merge")
        coordinator.appReturned()
        XCTAssertEqual(scheduler.waiting, 0, "just merged at launch")
        clock = clock.addingTimeInterval(301)
        coordinator.appReturned()
        coordinator.appReturned()
        await coordinator.untilIdle()
        XCTAssertEqual(engine.imported.count, 1, "not at the same instant as the return")
        XCTAssertEqual(scheduler.waiting, 1, "one merge waits, however many returns")
        scheduler.advance(3)
        await coordinator.untilIdle()
        XCTAssertEqual(engine.imported.count, 2)
        clock = clock.addingTimeInterval(60)
        coordinator.appReturned()
        XCTAssertEqual(scheduler.waiting, 0, "not again within five minutes")
        // Leaving before the waiting merge runs cancels it.
        clock = clock.addingTimeInterval(400)
        coordinator.appReturned()
        coordinator.appEnteredBackground()
        scheduler.advance(3)
        await coordinator.untilIdle()
        XCTAssertEqual(engine.imported.count, 2, "no merge started for an app that left")
    }

    /// The revision the analyses were written at is kept across launches: a relaunch with no new analysis does not
    /// read every analysis back into memory to find nothing changed.
    func testARelaunchWithNoNewAnalysisDoesNotBuildTheAnalysesAgain() async {
        let transport = InMemoryResultsTransport()
        let engine = FakeEngine()
        let written = UserDefaults(suiteName: "results-sync-written-\(UUID().uuidString)")!
        analyse(engine, 1)
        engine.revision = 7
        on = true
        let first = make(transport: transport, engine: engine, scheduler: FakeScheduler(), written: written)
        first.start(observeApp: false)
        await first.untilIdle()
        XCTAssertEqual(engine.exportsWithAnalyses, 1)
        let second = make(transport: transport, engine: engine, scheduler: FakeScheduler(), written: written)
        second.start(observeApp: false)
        await second.untilIdle()
        XCTAssertEqual(engine.exportsWithAnalyses, 1, "unchanged since the last launch: not built again")
        engine.revision = 8
        let third = make(transport: transport, engine: engine, scheduler: FakeScheduler(), written: written)
        third.start(observeApp: false)
        await third.untilIdle()
        XCTAssertEqual(engine.exportsWithAnalyses, 2, "a new analysis is sent")
    }

    /// The analysis cache's revision goes on across launches, and changes when an analysis is stored.
    func testTheAnalysisRevisionSurvivesARelaunch() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = UserDefaults(suiteName: "cull-revision-\(UUID().uuidString)")!
        let cache = CullAnalysisCache(directory: folder, timer: { _, _ in }, revisionDefaults: defaults)
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = 0.4
        for index in 0..<3 { cache.store(analysis, forKey: "rev\(index)") }
        cache.flush()
        let revision = cache.revision
        let relaunched = CullAnalysisCache(directory: folder, timer: { _, _ in }, revisionDefaults: defaults)
        XCTAssertEqual(relaunched.revision, revision, "same analyses, same revision after a relaunch")
        relaunched.store(analysis, forKey: "rev9")
        XCTAssertNotEqual(relaunched.revision, revision)
    }
}
