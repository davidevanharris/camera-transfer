import XCTest
import SQLite3
@testable import CameraTransfer

/// Store files that are there but cannot be read for a while (the device was not unlocked since it started and iOS
/// launched the app in the background, too many files open, an I/O error). Simulated with a file the test process
/// may not read (mode 000). Before, each store took such a file for "empty" and its next write replaced everything
/// saved: every Keep and Reject, the Continue Reviewing list, the overnight days, the Library Analysis results
/// (set aside as if damaged) and its run state. Synthetic data only.
final class StoreUnreadableTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        // Readable again so the folder can be removed.
        if let items = FileManager.default.enumerator(atPath: directory.path) {
            for case let name as String in items {
                chmod(directory.appendingPathComponent(name).path, 0o644)
            }
        }
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func lock(_ url: URL) {
        XCTAssertEqual(chmod(url.path, 0o000), 0)
        XCTAssertNil(try? Data(contentsOf: url), "the test needs a file it cannot read")
    }

    private func unlock(_ url: URL) {
        XCTAssertEqual(chmod(url.path, 0o644), 0)
    }

    // MARK: The helper

    func testStoreFileReadTellsMissingFromNotReadableNow() throws {
        let url = directory.appendingPathComponent("x.json")
        XCTAssertEqual(StoreFileRead.read(url), .missing)
        try Data("{}".utf8).write(to: url)
        XCTAssertEqual(StoreFileRead.read(url), .data(Data("{}".utf8)))
        lock(url)
        XCTAssertEqual(StoreFileRead.read(url), .unavailable)
    }

    // MARK: Keep and Reject

    func testDecisionsAreNotReplacedWhileTheirFileCannotBeRead() {
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let old = (0..<50).map { CullContentID.file(filename: "OLD\($0).JPG", captureDate: date, size: Int64($0)) }
        let first = CullDecisionStore(directory: directory)
        first.set(.keep, for: old)
        first.flush()
        lock(first.fileURL)

        // A launch while the file cannot be read: a new mark, then the app leaves the screen (whole file written).
        let second = CullDecisionStore(directory: directory)
        let new = CullContentID.file(filename: "NEW.JPG", captureDate: date, size: 1)
        second.set(.reject, for: [new])
        second.flush()
        XCTAssertEqual(second.decision(for: new), .reject, "the new mark is kept meanwhile")

        unlock(first.fileURL)
        XCTAssertEqual(second.decision(for: old[0]), .keep, "read again once readable")
        XCTAssertEqual(second.decision(for: new), .reject)
        second.flush()

        let third = CullDecisionStore(directory: directory)
        XCTAssertEqual(third.count, 51, "every earlier decision and the new one")
        XCTAssertEqual(third.decision(for: old[49]), .keep)
        XCTAssertEqual(third.decision(for: new), .reject)
    }

    func testDecisionTakenAwayWhileUnreadableStaysTakenAway() {
        let date = Date(timeIntervalSince1970: 1_765_000_000)
        let a = CullContentID.file(filename: "A.JPG", captureDate: date, size: 1)
        let b = CullContentID.file(filename: "B.JPG", captureDate: date, size: 2)
        let first = CullDecisionStore(directory: directory)
        first.set(.keep, for: [a, b])
        first.flush()
        lock(first.fileURL)
        let second = CullDecisionStore(directory: directory)
        second.set(.undecided, for: [a])
        unlock(first.fileURL)
        XCTAssertEqual(second.decision(for: a), .undecided)
        XCTAssertEqual(second.decision(for: b), .keep)
        second.flush()
        XCTAssertEqual(CullDecisionStore(directory: directory).decision(for: a), .undecided)
        XCTAssertEqual(CullDecisionStore(directory: directory).decision(for: b), .keep)
    }

    // MARK: Continue Reviewing

    private func record(_ id: String) -> CullSessionRecord {
        CullSessionRecord(id: id, kind: .photos, photosScope: .recent(count: 10), title: "T-\(id)", photoCount: 10,
                          burstsToReview: 3, analysisComplete: true, analysisVersion: FrameAnalysis.currentVersion,
                          lastOpened: Date(timeIntervalSince1970: 1_765_000_000))
    }

    func testContinueReviewingListIsNotReplacedWhileItsFileCannotBeRead() {
        let first = CullSessionIndexStore(directory: directory)
        for index in 0..<5 { first.upsert(record("r\(index)")) }
        lock(first.fileURL)

        // The overnight run lists a day while the file cannot be read.
        let second = CullSessionIndexStore(directory: directory)
        second.upsert(record("night"))
        unlock(first.fileURL)

        let ids = Set(CullSessionIndexStore(directory: directory).records().map(\.id))
        XCTAssertEqual(ids, Set((0..<5).map { "r\($0)" }), "the list on disk is kept as it was")
        XCTAssertEqual(second.records().count, 5, "read again once readable")
    }

    // MARK: Overnight state

    func testOvernightDaysAreNotForgottenWhileTheirFileCannotBeRead() {
        let store = NightAnalysisStateStore(directory: directory)
        store.update { $0.markDone("2026-12-20", count: 40) }
        lock(store.fileURL)
        store.update { $0.lastRun = NightRunSummary(finishedAt: Date(timeIntervalSince1970: 1_765_000_000)) }
        unlock(store.fileURL)
        XCTAssertEqual(store.load().doneDays["2026-12-20"], 40)
    }

    // MARK: Library Analysis

    func testLibraryAnalysisStoreOpensNothingWhileTheAppLaunches() {
        let store = LibraryAnalysisStore(directory: directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path),
                       "opened (and checked) at the first use, not in init on the main thread at launch")
        store.save(LARecord(stub: LAAssetStub(id: "a", modified: 1, created: 0)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL.path))
        XCTAssertEqual(store.key(for: "a")?.status, .done)
    }

    func testLibraryAnalysisStoreThatCannotBeOpenedNowIsKeptAndOpenedLater() {
        do {
            let first = LibraryAnalysisStore(directory: directory)
            for index in 0..<20 {
                first.save(LARecord(stub: LAAssetStub(id: "p\(index)", modified: 1, created: 0)))
            }
        }
        let file = directory.appendingPathComponent(LibraryAnalysisStore.fileName)
        lock(file)
        let store = LibraryAnalysisStore(directory: directory)
        XCTAssertNil(store.key(for: "p0"), "cannot be read now")
        XCTAssertEqual(store.setAside, [], "not taken for a damaged file")
        unlock(file)
        XCTAssertEqual(store.key(for: "p0")?.status, .done, "opened at a later use, every result still there")
        XCTAssertEqual(store.counts().rows, 20)
    }

    func testSQLiteDamageCodesAreTheOnlyOnesThatSetTheStoreAside() {
        XCTAssertTrue(LibraryAnalysisStore.isDamage(SQLITE_CORRUPT))
        XCTAssertTrue(LibraryAnalysisStore.isDamage(SQLITE_NOTADB))
        XCTAssertFalse(LibraryAnalysisStore.isDamage(SQLITE_CANTOPEN))
        XCTAssertFalse(LibraryAnalysisStore.isDamage(SQLITE_IOERR | (13 << 8)))
        XCTAssertFalse(LibraryAnalysisStore.isDamage(SQLITE_AUTH))
        XCTAssertFalse(LibraryAnalysisStore.isDamage(SQLITE_BUSY))
        XCTAssertFalse(LibraryAnalysisStore.isDamage(SQLITE_FULL))
    }

    func testLibraryAnalysisRunStateIsNotReplacedWhileItsFileCannotBeRead() {
        let runStore = LibraryAnalysisRunStore(directory: directory)
        runStore.update {
            $0.phase = .paused
            $0.yearsDone = [2026, 2025]
            $0.analysedThisRun = 1_234
        }
        lock(runStore.fileURL)
        runStore.update { $0.hasUnseenResults = true }
        XCTAssertEqual(runStore.setAside, [], "not set aside as unreadable")
        unlock(runStore.fileURL)
        let state = runStore.load()
        XCTAssertEqual(state.phase, .paused)
        XCTAssertEqual(state.yearsDone, [2026, 2025])
        XCTAssertEqual(state.analysedThisRun, 1_234)
    }

    // MARK: Library Analysis memory in the background

    private struct ShortOfMemory: LAConditions {
        var thermal: NightConditions.Thermal = .nominal
        var lowPower = false
        var isBackground = true
        var memoryShort = true
        func secondsSinceMemoryWarning() -> TimeInterval? { nil }
    }

    func testLibraryAnalysisPausesInsteadOfStartingAPhotoWithMemoryShortInTheBackground() async {
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 6))
        let analyzer = LAFakeAnalyzer()
        let engine = LibraryAnalysisEngine(library: library, analyzer: analyzer, store: LibraryAnalysisStore(directory: directory),
                                           runStore: LibraryAnalysisRunStore(directory: directory),
                                           conditions: ShortOfMemory(), clock: LAFakeClock())
        engine.calendar = LATestCalendar.utc
        let outcome = await engine.run(stop: LAStopFlag())
        XCTAssertEqual(outcome, .paused(.background))
        XCTAssertEqual(analyzer.calls, [], "no photo started")
        XCTAssertEqual(LibraryAnalysisRunStore(directory: directory).load().phase, .paused)
    }

    // MARK: Tiny images

    func testNoiseOfAnImageWithNoInnerPixelIsZeroInsteadOfStopping() {
        for (w, h) in [(0, 0), (1, 1), (2, 2), (2, 9), (9, 2)] {
            let image = LumaImage(width: w, height: h, fill: 0.5)
            XCTAssertEqual(FocusMeasure.noiseSigma(image, weights: nil), 0)
        }
        XCTAssertEqual(FocusMeasure.noiseSigma(LumaImage(width: 3, height: 3, fill: 0.5), weights: nil), 0)
    }

    // MARK: Stress and odd inputs (pure parts of the overnight run and Library Analysis)

    func testPlannersTakeEmptyHugeAndDuplicateInputs() {
        XCTAssertEqual(CullIncremental.batches(count: 0, size: 16), [])
        XCTAssertEqual(CullIncremental.batches(count: 10, size: 0), [])
        XCTAssertEqual(CullIncremental.batches(count: 100_000, size: 16).count, 6_250)
        XCTAssertEqual(LAPlanner.chunks(count: 5, size: 0).count, 5)
        XCTAssertEqual(LAPlanner.chunks(count: 0, size: 0), [])

        // 100,000 synthetic photos with every id twice: each is planned once.
        let stubs = (0..<100_000).map { LAAssetStub(id: "s\($0 % 50_000)", modified: 1, created: Double($0)) }
        let plan = LAPlanner.plan(stubs: stubs, stored: [:])
        XCTAssertEqual(plan.todo.count, 50_000)

        // Days remembered stay bounded however many are marked.
        var state = NightAnalysisState()
        for day in 0..<5_000 { state.markDone(String(format: "2026-%05d", day), count: day) }
        XCTAssertEqual(state.doneDays.count, 60)

        // Sessions with the same id twice, no days, a planner run with a negative window.
        let record = CullSessionRecord(id: "same", kind: .photos, photosScope: .recent(count: 1), title: "T", photoCount: 1,
                                       burstsToReview: nil, analysisComplete: false, analysisVersion: 0,
                                       lastOpened: Date(timeIntervalSince1970: 0))
        let units = NightPlanner.plan(NightPlanInput(sessions: [record, record], now: Date(timeIntervalSince1970: 0),
                                                     recentDays: -3))
        XCTAssertEqual(units.count, 2)
    }

    func testLastRunWordingWithTheClockGoneBackwards() {
        let summary = NightRunSummary(finishedAt: Date(timeIntervalSince1970: 2_000_000_000), analysed: 3)
        let text = NightAnalysisWording.lastRun(summary, now: Date(timeIntervalSince1970: 1_000_000_000))
        XCTAssertTrue(text.hasPrefix("On "), text)
    }

    // MARK: Best Photos videos with odd durations

    func testPerSecondCurvesOfOddDurationsStaySmall() {
        for duration in [Double.nan, .infinity, -5, 0, 1e30, 9.3e18, 1e9] {
            let a = BestVideo.perSecond(times: [], values: [], duration: duration)
            let b = BestVideo.perSecond(windows: [0.5], window: 0.5, duration: duration)
            XCTAssertLessThanOrEqual(a.count, 86_400, "\(duration)")
            XCTAssertLessThanOrEqual(b.count, 86_400, "\(duration)")
            XCTAssertGreaterThanOrEqual(a.count, 1)
        }
        XCTAssertEqual(BestVideo.perSecond(times: [], values: [], duration: 12.2).count, 13)
    }

    // MARK: Cull list row

    func testEmptyBurstRowShowsNoThumbnailInsteadOfStopping() {
        let empty = CullBurstState(burst: Burst(frameIDs: [], startTime: nil, cameraKey: "Photos"), ranks: [:], isReady: true)
        XCTAssertEqual(empty.thumbnailIDs, [])
        let one = CullContentID(rawValue: "P|one")
        let single = CullBurstState(burst: Burst(frameIDs: [one], startTime: nil, cameraKey: "Photos"), ranks: [:], isReady: false)
        XCTAssertEqual(single.thumbnailIDs, [one])
    }
}
