import XCTest
import UIKit
@testable import CameraTransfer

/// Findings of review 1228 (overnight analysis, Library Analysis, Library Tools, Cull stores). Synthetic data only;
/// files the test may not read (mode 000) stand in for a locked device.
final class Review1228FixesTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        if let items = FileManager.default.enumerator(atPath: directory.path) {
            for case let name as String in items { chmod(directory.appendingPathComponent(name).path, 0o755) }
        }
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func lock(_ url: URL) { XCTAssertEqual(chmod(url.path, 0o000), 0) }
    private func unlock(_ url: URL) { XCTAssertEqual(chmod(url.path, 0o644), 0) }

    // MARK: cull-night-01: a paused batch does not count as finished

    func testABatchThatEndedWithPhotosLeftIsAPause() {
        XCTAssertTrue(NightAnalysisWorker.batchPaused(finished: 5, asked: 16, cancelled: false))
        XCTAssertFalse(NightAnalysisWorker.batchPaused(finished: 16, asked: 16, cancelled: false))
        XCTAssertFalse(NightAnalysisWorker.batchPaused(finished: 3, asked: 16, cancelled: true), "a cancel is reported as expiry")
    }

    // MARK: cull-night-02: buffered results are written before the task is completed

    private final class Task1: NightTaskHandle, @unchecked Sendable {
        let lock = NSLock()
        var expirationHandler: (() -> Void)?
        var completions: [Bool] = []
        func setTaskCompleted(success: Bool) { lock.withLock { completions.append(success) } }
        var count: Int { lock.withLock { completions.count } }
    }

    private final class Scheduler: NightTaskScheduling, @unchecked Sendable {
        func submit(identifier: String, earliestBegin: Date) throws {}
        func cancel(identifier: String) {}
    }

    private struct WaitsForStop: NightWorking {
        func run(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> NightRunSummary {
            while shouldStop() == nil { try? await Task.sleep(nanoseconds: 2_000_000) }
            return NightRunSummary(finishedAt: Date(timeIntervalSinceNow: 3_600))
        }
    }

    func testExpiryCompletesFirstThenWritesWhatIsBufferedAndReportsWhenItEnded() async {
        let task = Task1()
        let seen = Review1228Locked<[Int]>([])
        let summaries = Review1228Locked<[NightRunSummary]>([])
        let controller = NightRunController(identifier: "test.night", scheduler: Scheduler(), work: WaitsForStop(),
                                            isEnabled: { true }, finished: { summary in summaries.mutate { $0.append(summary) } })
        controller.afterCompletingOnExpiry = { seen.mutate { $0.append(task.count) } }
        let job = controller.handle(task)
        let expired = Date()
        task.expirationHandler?()
        await job.value
        XCTAssertEqual(seen.value, [1], "completed first (a busy lock or disk must not delay it), then flushed once")
        XCTAssertEqual(task.completions, [false])
        let summary = summaries.value.first
        XCTAssertEqual(summary?.stopReason, .expired)
        XCTAssertLessThan(summary?.finishedAt.timeIntervalSince(expired) ?? 9_999, 60, "the time iOS ended it")
    }

    // MARK: night-library-02: a short or empty listing removes nothing

    func testLibraryListingFarBelowWhatIsSavedRemovesNothing() async {
        XCTAssertTrue(LAPlanner.listingLooksComplete(total: 0, storedRows: 0))
        XCTAssertTrue(LAPlanner.listingLooksComplete(total: 5, storedRows: 10))
        XCTAssertFalse(LAPlanner.listingLooksComplete(total: 4, storedRows: 10))

        let library = LAFakeLibrary(laStubs(years: [2023, 2024, 2025], perYear: 4))
        func engine() -> LibraryAnalysisEngine {
            let engine = LibraryAnalysisEngine(library: library, analyzer: LAFakeAnalyzer(),
                                               store: LibraryAnalysisStore(directory: directory),
                                               runStore: LibraryAnalysisRunStore(directory: directory),
                                               conditions: LAFakeConditions(), clock: LAFakeClock())
            engine.calendar = LATestCalendar.utc
            return engine
        }
        _ = await engine().run(stop: LAStopFlag())
        XCTAssertEqual(LibraryAnalysisStore(directory: directory).counts().rows, 12)
        // Photos lists only one year for a while (a library being moved): nothing is removed.
        library.set(laStubs(years: [2025], perYear: 4))
        _ = await engine().run(stop: LAStopFlag())
        XCTAssertEqual(LibraryAnalysisStore(directory: directory).counts().rows, 12)
        // Photos lists nothing: the run waits instead of finishing with nothing.
        library.set([])
        let outcome = await engine().run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .paused(.background))
        XCTAssertEqual(LibraryAnalysisStore(directory: directory).counts().rows, 12)
    }

    // MARK: night-library-12: with limited access only the photos the app can see are shown

    func testLimitedAccessResultsLeaveOutPhotosTheAppCannotSee() async {
        let library = LAFakeLibrary(laStubs(years: [2024, 2025], perYear: 4))
        let store = LibraryAnalysisStore(directory: directory)
        let engine = LibraryAnalysisEngine(library: library, analyzer: LAFakeAnalyzer(), store: store,
                                           runStore: LibraryAnalysisRunStore(directory: directory),
                                           conditions: LAFakeConditions(), clock: LAFakeClock())
        engine.calendar = LATestCalendar.utc
        _ = await engine.run(stop: LAStopFlag())
        let all = LAResults.load(store: store, calendar: LATestCalendar.utc)
        let visible: Set<String> = ["p2024-0"]
        let limited = LAResults.load(store: store, calendar: LATestCalendar.utc, visible: visible)
        XCTAssertGreaterThan(all.stats.photos, limited.stats.photos)
        XCTAssertLessThanOrEqual(limited.stats.photos, 1)
        XCTAssertTrue(limited.favorites.allSatisfy { visible.contains($0.id) }, "no grey tiles for hidden photos")
        XCTAssertTrue(limited.slides.allSatisfy { visible.contains($0.id) })
    }

    // MARK: night-library-10: Library Tools month not replaced after a failed read

    private func asset(_ id: String, month: Int) -> LTAsset {
        let created = Int64(LATestCalendar.utc.date(from: DateComponents(year: 2024, month: month, day: 10))!.timeIntervalSince1970)
        return LTAsset(id: id, kind: .photo, created: created, width: 4000, height: 3000)
    }

    /// night-library-11: the app ended after an update removed the old records and before it saved the new
    /// token; the replayed update finds no old record. Its prints and subject go too, so an edited photo
    /// never keeps the old picture's ones.
    func testATouchedPhotoWithNoOldRecordLosesItsAnalysis() {
        let kept = asset("KEPT", month: 3)
        let before = asset("RESIZED", month: 5)
        let replayed = asset("REPLAYED", month: 7)
        let old = ["KEPT": kept, "RESIZED": before]
        let resized = LTAsset(id: "RESIZED", kind: .photo, created: before.created, width: 2000, height: 1500)
        let (stale, months) = LTIndexer.staleAnalysis(touched: ["KEPT", "RESIZED", "REPLAYED", "GONE"],
                                                       fresh: [kept, resized, replayed], old: old)
        XCTAssertEqual(stale, ["RESIZED", "REPLAYED", "GONE"], "the unchanged photo keeps its analysis")
        XCTAssertTrue(months.contains(LTShardKey.key(for: replayed.created)), "the replayed photo's month is cleaned")
        XCTAssertTrue(months.contains(LTShardKey.key(for: kept.created)))
    }

    func testLibraryToolsMonthIsNotReplacedWhenItCannotBeRead() throws {
        let store = LTIndexStore(directory: directory)
        let month = LTShardKey.key(for: asset("x", month: 7).created)
        store.saveAssets((0..<10).map { asset("old\($0)", month: 7) }, month: month)
        let file = directory.appendingPathComponent("meta").appendingPathComponent(month + ".json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        lock(file)
        var manifest = LTIndexStore.Manifest()
        manifest.counts[month] = 10
        store.insert([asset("new", month: 7)], manifest: &manifest)
        unlock(file)
        XCTAssertEqual(store.assets(month).count, 10, "the month on disk is kept")
        XCTAssertEqual(manifest.counts[month], 10)

        // Damaged: kept, not replaced by the one new record.
        try Data("{ not json".utf8).write(to: file)
        store.insert([asset("new", month: 7)], manifest: &manifest)
        XCTAssertEqual(try Data(contentsOf: file), Data("{ not json".utf8))
    }

    // MARK: cull-decode-02: a card taken out during a decode

    func testAFailedDecodeOfAFileThatWentAwayIsGoneNotUnreadable() {
        XCTAssertEqual(FileCullSource.decodeFailure(name: "P1.ORF", closed: false, exists: false), .gone("P1.ORF"))
        XCTAssertEqual(FileCullSource.decodeFailure(name: "P1.ORF", closed: true, exists: true), .gone("P1.ORF"))
        XCTAssertEqual(FileCullSource.decodeFailure(name: "P1.ORF", closed: false, exists: true), .unreadable("P1.ORF"))
        XCTAssertFalse(CullPipeline.isPermanentFailure(CullImageError.gone("P1.ORF"), cancelled: false, availableMB: nil))
    }

    // MARK: cull-index-01: the id just removed is never the one dropped over the cap

    func testRemovedListOverItsCapKeepsTheIdJustRemoved() {
        let store = CullSessionIndexStore(directory: directory)
        func record(_ id: String) -> CullSessionRecord {
            CullSessionRecord(id: id, kind: .photos, photosScope: .recent(count: 1), title: id, photoCount: 7,
                              burstsToReview: nil, analysisComplete: true, analysisVersion: FrameAnalysis.currentVersion,
                              lastOpened: Date(timeIntervalSince1970: 1_765_000_000))
        }
        for index in 0..<(CullSessionIndexStore.removedCap + 40) {
            let id = String(format: "a%04d", index)
            store.upsert(record(id))
            store.remove(id: id)
            XCTAssertEqual(store.removedCount(id: id), 7, "\(id) is remembered as removed")
        }
    }

    // MARK: A mark made just before closing is there when the cull is opened again

    /// The closing store folds its log (writes the whole file, then removes the log) on its write queue while the
    /// reopening store reads. Read file-then-log, a fold between the two reads lost the mark
    /// (CullSessionTrackingTests.testAfterAnAnalysisChangeMarksStayAndEarlierResultsAreReplaced in the full suite).
    func testAReaderNeverLosesAMarkToAFoldBetweenItsReads() {
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let kept = CullContentID.file(filename: "K.JPG", captureDate: date, size: 1)
        let closing = CullDecisionStore(directory: directory)
        closing.set(.keep, for: [kept])
        closing.waitForWrites()
        XCTAssertFalse(FileManager.default.fileExists(atPath: closing.fileURL.path), "set-up: the mark is only in the log")
        let reopening = CullDecisionStore(directory: directory, betweenReads: { closing.flush() })
        XCTAssertEqual(reopening.decision(for: kept), .keep)
        XCTAssertFalse(FileManager.default.fileExists(atPath: closing.logURL.path), "set-up: the fold ran between the reads")
    }

    /// The closing store's marks are still being appended on its write queue when the cull is opened again (closing
    /// no longer waits on the main thread): the store opened next waits for them before it reads.
    func testAStoreOpenedRightAfterAnotherSeesItsQueuedMarks() {
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let kept = CullContentID.file(filename: "Q.JPG", captureDate: date, size: 1)
        let closing = CullDecisionStore(directory: directory, appender: { lines, url in
            Thread.sleep(forTimeInterval: 0.3)  // a slow append, still queued when the next store reads
            try ChangeLog.append(lines, to: url)
        })
        closing.set(.keep, for: [kept])
        let reopened = CullDecisionStore(directory: directory)
        XCTAssertEqual(reopened.decision(for: kept), .keep)
        withExtendedLifetime(closing) {}
    }

    /// Undo of Forget All (`restore`) and Forget All (`clearAll`) queue their file work too: a store opened right
    /// after sees what they did, never the file from before.
    func testAStoreOpenedRightAfterRestoreOrClearAllSeesTheirResult() {
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let ids = (0..<30).map { CullContentID.file(filename: "R\($0).JPG", captureDate: date, size: Int64($0)) }
        let store = CullDecisionStore(directory: directory)
        store.set(.keep, for: ids)
        let saved = store.snapshot()
        store.clearAll()
        XCTAssertEqual(CullDecisionStore(directory: directory).count, 0, "cleared, not the file from before")
        store.restore(saved)
        let reopened = CullDecisionStore(directory: directory)
        XCTAssertEqual(reopened.count, 30, "put back")
        XCTAssertEqual(reopened.decision(for: ids[29]), .keep)
        withExtendedLifetime(store) {}
    }

    /// A store made by work already running on that file's write queue (the end of a background save) reads what is
    /// on disk and returns: waiting for the queue there waited for itself and hung (LeaveAppSavingTests).
    @MainActor
    func testAStoreMadeOnItsOwnWriteQueueDoesNotWaitForItself() {
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let id = CullContentID.file(filename: "W.JPG", captureDate: date, size: 1)
        let store = CullDecisionStore(directory: directory)
        store.set(.keep, for: [id])
        let seen = Review1228Locked<[CullDecision]>([])
        let done = expectation(description: "the queued step returned")
        let folder = directory!
        store.flushBeforeSuspending(keepAlive: {
            { () in
                let inner = CullDecisionStore(directory: folder)
                inner.waitForWrites()
                inner.flush()
                seen.mutate { $0.append(inner.decision(for: id)) }
            }
        }, done: { done.fulfill() })
        wait(for: [done], timeout: 10)
        XCTAssertEqual(seen.value, [.keep], "the whole file was written before the step ran")
    }

    // MARK: cull-stores-05: sessions, favorites and Best Photos days

    func testContinueReviewingFromANewerVersionIsNotWrittenOver() throws {
        let file = directory.appendingPathComponent("sessions.json")
        var contents = CullSessionIndexStore.Contents()
        contents.version = 99
        let newer = try JSONEncoder().encode(contents)
        try newer.write(to: file)
        let store = CullSessionIndexStore(directory: directory)
        store.upsert(CullSessionRecord(id: "n", kind: .photos, photosScope: .recent(count: 1), title: "n", photoCount: 1,
                                       burstsToReview: nil, analysisComplete: true, analysisVersion: 0,
                                       lastOpened: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }

    func testFavoritesAreNotReplacedWhileTheirFileCannotBeRead() {
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let old = (0..<20).map { CullContentID.file(filename: "H\($0).JPG", captureDate: date, size: Int64($0)) }
        let first = CullFavoriteStore(directory: directory)
        first.set(true, for: old)
        lock(first.fileURL)
        let second = CullFavoriteStore(directory: directory)
        let new = CullContentID.file(filename: "NEW.JPG", captureDate: date, size: 1)
        second.set(true, for: [new])
        second.set(nil, for: [old[0]])
        unlock(first.fileURL)
        XCTAssertEqual(second.count, 20, "19 earlier hearts and the new one")
        let third = CullFavoriteStore(directory: directory)
        XCTAssertEqual(third.count, 20)
        XCTAssertTrue(third.value(for: new) == true)
        XCTAssertNil(third.value(for: old[0]))
    }

    func testBestPhotosDaysAreNotReplacedWhenUnreadableOrNewer() throws {
        let store = BestDayStore(directory: directory)
        let day = BestDayKey(Date(timeIntervalSince1970: 1_765_000_000))
        let record = BestDayRecord(day: day, ranAt: Date(timeIntervalSince1970: 1_765_000_000),
                                   analysisVersion: FrameAnalysis.currentVersion, photoCount: 3, picks: [])
        XCTAssertTrue(store.saveRecord(record, queue: BestDayQueue()))
        lock(store.fileURL)
        XCTAssertFalse(store.saveQueue(BestDayQueue()), "not written while it cannot be read")
        unlock(store.fileURL)
        XCTAssertEqual(store.load().records.count, 1)

        var contents = BestDayStore.Contents()
        contents.version = 99
        let newer = try JSONEncoder().encode(contents)
        try newer.write(to: store.fileURL)
        XCTAssertFalse(store.saveQueue(BestDayQueue()))
        XCTAssertEqual(try Data(contentsOf: store.fileURL), newer)
    }
}

/// The overnight run's day keeps going when the app is opened and left again during the night (review 1228,
/// night-library-08): before, leaving paused it and the night waited until iOS ended the task.
@MainActor
final class Review1228OvernightPauseTests: XCTestCase {
    private final class GatedAnalyzer: FrameAnalyzing, @unchecked Sendable {
        let entered = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var first = true
        func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
            let wait = lock.withLock { () -> Bool in defer { first = false }; return first }
            if wait {
                entered.signal()
                _ = gate.wait(timeout: .now() + 30)
            }
            var analysis = FrameAnalysis()
            analysis.subjectSharpness = 1
            analysis.workingLongEdge = max(image.image.width, image.image.height)
            return analysis
        }
    }

    func testLeavingTheAppDoesNotPauseTheOvernightDay() async {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let analyzer = GatedAnalyzer()
        let defaults = UserDefaults(suiteName: "review1228-\(UUID().uuidString)")!
        let model = CullSessionModel(analyzer: analyzer, cache: CullAnalysisCache(directory: folder),
                                     decisionStore: CullDecisionStore(directory: folder),
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder),
                                     lifecycle: NotificationCenter())
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        model.appInBackground = { true }
        model.windDown = AnalysisWindDown(grace: BackgroundGracePeriod(begin: { _, _ in .invalid }, end: { _ in }))
        model.releaseImagesInBackground = {}
        defer { model.close() }
        model.mayAnalyseInBackground = true
        var items: [CullItem] = []
        for f in 0..<6 { items.append(CullTestSupport.item("N0F\(f)", time: 1_700_000_000 + Double(f) * 0.1)) }
        model.start(FakeCullSource(items: items))
        let entered = await Task.detached { analyzer.entered.wait(timeout: .now() + 30) == .success }.value
        XCTAssertTrue(entered, "set-up: a photo is being measured")
        model.appEnteredBackground()
        XCTAssertFalse(model.pausedInBackground)
        analyzer.gate.signal()
        await model.untilWorkEnds()
        XCTAssertFalse(model.pausedInBackground)
        XCTAssertEqual(model.analyses.count, 6, "every photo measured")
    }
}

/// A value behind a lock (tests).
final class Review1228Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}
