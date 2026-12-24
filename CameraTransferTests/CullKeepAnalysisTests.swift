import XCTest
@testable import CameraTransfer

/// A finished analysis must still be there after leaving the app and coming back: keys that do not move
/// when only metadata changes, results written soon after they exist, failures remembered, the last
/// source reopened, and wording that says "checking" before it says "left".
final class CullKeepAnalysisTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func analysis(_ sharpness: Double = 1) -> FrameAnalysis {
        var value = FrameAnalysis()
        value.subjectSharpness = sharpness
        return value
    }

    /// The cache's write-out timer, fired by the test instead of waiting for the clock.
    private final class ManualTimer: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [(delay: TimeInterval, fire: @Sendable () -> Void)] = []
        func schedule(_ delay: TimeInterval, _ fire: @escaping @Sendable () -> Void) {
            lock.withLock { waiting.append((delay, fire)) }
        }
        /// Delays of the timers set and not fired yet.
        var delays: [TimeInterval] { lock.withLock { waiting.map(\.delay) } }
        /// Fires every timer set so far (their time has passed); returns how many.
        @discardableResult
        func fireAll() -> Int {
            let due = lock.withLock { () -> [(delay: TimeInterval, fire: @Sendable () -> Void)] in
                defer { waiting = [] }
                return waiting
            }
            for timer in due { timer.fire() }
            return due.count
        }
    }

    // MARK: Keys

    func testPhotosKeyIgnoresModificationDateWhenNotAdjusted() {
        let before = CullAnalysisKey.photos(identifier: "ID-1", modified: Date(timeIntervalSince1970: 1000), hasAdjustments: false)
        let afterFavorite = CullAnalysisKey.photos(identifier: "ID-1", modified: Date(timeIntervalSince1970: 5000), hasAdjustments: false)
        let noDate = CullAnalysisKey.photos(identifier: "ID-1", modified: nil, hasAdjustments: false)
        XCTAssertEqual(before, afterFavorite)
        XCTAssertEqual(before, noDate)
        XCTAssertNotEqual(before, CullAnalysisKey.photos(identifier: "ID-2", modified: nil, hasAdjustments: false))
    }

    func testPhotosKeyChangesWhenTheAssetIsAdjustedAgain() {
        let first = CullAnalysisKey.photos(identifier: "ID-1", modified: Date(timeIntervalSince1970: 1000), hasAdjustments: true)
        let second = CullAnalysisKey.photos(identifier: "ID-1", modified: Date(timeIntervalSince1970: 2000), hasAdjustments: true)
        XCTAssertNotEqual(first, second, "a new edit changes the pixels, so it is analyzed again")
        XCTAssertNotEqual(first, CullAnalysisKey.photos(identifier: "ID-1", modified: Date(timeIntervalSince1970: 1000), hasAdjustments: false))
    }

    func testLegacyPhotosKeyKeepsTheOldFormat() {
        XCTAssertEqual(CullAnalysisKey.photosLegacy(identifier: "ID-1", modified: Date(timeIntervalSince1970: 1.5)), "P|ID-1|1500")
        XCTAssertEqual(CullAnalysisKey.photosLegacy(identifier: "ID-1", modified: nil), "P|ID-1|-")
    }

    func testOldFormatResultIsFoundAndSavedUnderTheNewKey() {
        let cache = CullAnalysisCache(directory: directory)
        let legacy = CullAnalysisKey.photosLegacy(identifier: "ID-1", modified: Date(timeIntervalSince1970: 10))
        cache.store(analysis(7), forKey: legacy)
        let newKey = CullAnalysisKey.photos(identifier: "ID-1", modified: Date(timeIntervalSince1970: 10), hasAdjustments: false)
        let item = CullItem(id: .photosAsset("ID-1"), analysisKey: newKey, name: "A", captureDate: nil, legacyAnalysisKeys: [legacy])

        let result = CullPipeline.partitionAll([item], cache: cache)
        XCTAssertEqual(result.cached.first?.1.subjectSharpness, 7)
        XCTAssertTrue(result.remaining.isEmpty)
        XCTAssertEqual(cache.analysis(forKey: newKey)?.subjectSharpness, 7, "now found even after a Favorite moves the date")

        // After a Favorite the old key no longer matches, the new one does.
        let touched = CullItem(id: .photosAsset("ID-1"), analysisKey: newKey, name: "A", captureDate: nil,
                               legacyAnalysisKeys: [CullAnalysisKey.photosLegacy(identifier: "ID-1", modified: Date(timeIntervalSince1970: 99))])
        XCTAssertEqual(CullPipeline.partitionAll([touched], cache: cache).cached.count, 1)
    }

    func testMetadataKeyHasNoMountPath() {
        let date = Date(timeIntervalSince1970: 500.9)
        let first = CullMetadataCache.key(volume: "CARD", relativePath: "DCIM/100OMSYS/P1010001.JPG", size: 9, modified: date)
        let again = CullMetadataCache.key(volume: "CARD", relativePath: "DCIM/100OMSYS/P1010001.JPG", size: 9, modified: date)
        XCTAssertEqual(first, again)
        XCTAssertFalse(first.contains("/private/"))
        let byPath = CullMetadataCache.key(path: "/private/var/mobile/mount-A/DCIM/P1010001.JPG", size: 9, modified: date)
        let byOtherPath = CullMetadataCache.key(path: "/private/var/mobile/mount-B/DCIM/P1010001.JPG", size: 9, modified: date)
        XCTAssertNotEqual(byPath, byOtherPath, "the old key moved with the mount path")
        XCTAssertNotEqual(first, CullMetadataCache.key(volume: "OTHER", relativePath: "DCIM/100OMSYS/P1010001.JPG", size: 9, modified: date))
    }

    func testAnalysisVersionsArePinned() {
        // Bumping either number drops every saved result (see the comment on `FrameAnalysis.currentVersion`).
        // Change these on purpose, together with What's New, never as a side effect.
        XCTAssertEqual(FrameAnalysis.currentVersion, 7)
        // 4: exposure bias and program for exposure brackets (EXIF is read again once; analysis results stay).
        XCTAssertEqual(CullCaptureMetadata.currentVersion, 4)
    }

    // MARK: Write-through, kill, retry

    func testResultsAreWrittenWithinTheTimeBoundWithoutAFlush() {
        let timer = ManualTimer()
        let cache = CullAnalysisCache(directory: directory, maxPendingAge: 0.05, timer: { timer.schedule($0, $1) })
        for index in 0..<5 { cache.store(analysis(Double(index)), forKey: "k\(index)") }
        XCTAssertLessThan(cache.pendingLineCount, cache.batchSize, "fewer than a batch: only the timer can write")
        XCTAssertEqual(timer.delays, [0.05], "one timer, set for the time bound")
        XCTAssertEqual(CullAnalysisCache(directory: directory).count, 0, "nothing written before the time bound")
        // The time bound passes. The app is killed here: no flush, no deinit. A new instance (the next launch) reads the file.
        XCTAssertEqual(timer.fireAll(), 1)
        let next = CullAnalysisCache(directory: directory)
        XCTAssertEqual(next.count, 5)
        XCTAssertEqual(next.analysis(forKey: "k3")?.subjectSharpness, 3)
        XCTAssertEqual(cache.pendingLineCount, 0)
    }

    func testABatchIsWrittenWhenFull() {
        let cache = CullAnalysisCache(directory: directory, maxPendingAge: 60)
        cache.batchSize = 4
        for index in 0..<4 { cache.store(analysis(), forKey: "k\(index)") }
        XCTAssertEqual(cache.pendingLineCount, 0)
        XCTAssertEqual(CullAnalysisCache(directory: directory).count, 4)
    }

    private final class FlakyAppender: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var attempts = 0
        private var failuresLeft: Int
        private let leaveHalfALine: Bool
        init(failures: Int, leaveHalfALine: Bool = false) {
            failuresLeft = failures
            self.leaveHalfALine = leaveHalfALine
        }
        func append(_ url: URL, _ blob: Data) throws {
            lock.lock()
            attempts += 1
            let fail = failuresLeft > 0
            if fail { failuresLeft -= 1 }
            lock.unlock()
            if fail {
                if leaveHalfALine { try CullAnalysisCache.appendToFile(url, Data("{\"k\":\"half".utf8)) }
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try CullAnalysisCache.appendToFile(url, blob)
        }
    }

    func testAFailedWriteKeepsTheLinesAndRetries() {
        let flaky = FlakyAppender(failures: 1)
        let cache = CullAnalysisCache(directory: directory, maxPendingAge: 60, appender: { try flaky.append($0, $1) })
        cache.batchSize = 3
        for index in 0..<3 { cache.store(analysis(Double(index)), forKey: "k\(index)") }
        XCTAssertEqual(flaky.attempts, 1)
        XCTAssertEqual(cache.pendingLineCount, 3, "kept, not dropped")
        XCTAssertEqual(CullAnalysisCache(directory: directory).count, 0)
        cache.flush()
        XCTAssertEqual(cache.pendingLineCount, 0)
        XCTAssertEqual(CullAnalysisCache(directory: directory).count, 3)
    }

    func testAFailedWriteIsRetriedByTheTimerAndHalfALineDoesNotSpoilTheNextOne() {
        let flaky = FlakyAppender(failures: 2, leaveHalfALine: true)
        let timer = ManualTimer()
        let cache = CullAnalysisCache(directory: directory, maxPendingAge: 0.05, appender: { try flaky.append($0, $1) },
                                      timer: { timer.schedule($0, $1) })
        cache.store(analysis(1), forKey: "a")
        cache.store(analysis(2), forKey: "b")
        // Each failed write sets the timer again; the third try works.
        XCTAssertEqual(timer.fireAll(), 1)
        XCTAssertEqual(cache.pendingLineCount, 2, "kept after the first failure")
        XCTAssertEqual(timer.fireAll(), 1)
        XCTAssertEqual(timer.fireAll(), 1)
        XCTAssertEqual(timer.fireAll(), 0, "no timer left once written")
        XCTAssertEqual(cache.pendingLineCount, 0)
        XCTAssertGreaterThanOrEqual(flaky.attempts, 3)
        let next = CullAnalysisCache(directory: directory)
        XCTAssertEqual(next.analysis(forKey: "a")?.subjectSharpness, 1)
        XCTAssertEqual(next.analysis(forKey: "b")?.subjectSharpness, 2)
    }

    func testPendingLinesAreBoundedWhenTheDiskKeepsRefusing() {
        let flaky = FlakyAppender(failures: Int.max)
        let cache = CullAnalysisCache(directory: directory, maxPendingAge: 60, appender: { try flaky.append($0, $1) })
        cache.batchSize = 1
        cache.maxPendingLines = 100
        for index in 0..<150 { cache.store(analysis(), forKey: "k\(index)") }
        XCTAssertLessThanOrEqual(cache.pendingLineCount, 100)
        XCTAssertEqual(cache.count, 150, "still known in memory")
        XCTAssertEqual(flaky.attempts, 1, "no new try on every result, only by the timer or a flush")
    }

    func testANewResultAfterATornLastLineIsNotLost() throws {
        let first = CullAnalysisCache(directory: directory)
        first.store(analysis(1), forKey: "a")
        first.flush()
        let handle = try FileHandle(forWritingTo: first.fileURL)
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"k\":\"torn\",\"a\":{\"vers".utf8))
        try handle.close()

        let second = CullAnalysisCache(directory: directory)
        XCTAssertEqual(second.count, 1)
        second.store(analysis(2), forKey: "b")
        second.flush()
        let third = CullAnalysisCache(directory: directory)
        XCTAssertEqual(third.analysis(forKey: "a")?.subjectSharpness, 1)
        XCTAssertEqual(third.analysis(forKey: "b")?.subjectSharpness, 2, "started on a new line, not glued to the torn one")
    }

    func testClearStopsTheTimerAndForgetsEverything() {
        let timer = ManualTimer()
        let cache = CullAnalysisCache(directory: directory, maxPendingAge: 0.05, timer: { timer.schedule($0, $1) })
        cache.store(analysis(), forKey: "a")
        cache.storeFailure("bad", forKey: "b")
        cache.clear()
        // The timer set before Clear goes off: it writes nothing.
        XCTAssertEqual(timer.fireAll(), 1)
        XCTAssertEqual(CullAnalysisCache(directory: directory).count, 0)
        XCTAssertNil(CullAnalysisCache(directory: directory).failure(forKey: "b"))
    }

    // MARK: Failure markers

    func testFailureMarkIsKeptForThisVersionAndRetriedAfterAnUpdate() {
        let cache = CullAnalysisCache(directory: directory, appVersion: "1.0(1)")
        cache.storeFailure("could not be read", forKey: "x")
        cache.flush()
        XCTAssertEqual(CullAnalysisCache(directory: directory, appVersion: "1.0(1)").failure(forKey: "x"), "could not be read")
        XCTAssertNil(CullAnalysisCache(directory: directory, appVersion: "1.0(2)").failure(forKey: "x"), "a new build tries again")
    }

    func testAResultReplacesAFailureMark() {
        let cache = CullAnalysisCache(directory: directory, appVersion: "v")
        cache.storeFailure("bad", forKey: "x")
        cache.store(analysis(3), forKey: "x")
        cache.flush()
        let next = CullAnalysisCache(directory: directory, appVersion: "v")
        XCTAssertNil(next.failure(forKey: "x"))
        XCTAssertEqual(next.analysis(forKey: "x")?.subjectSharpness, 3)
        next.storeFailure("again", forKey: "y")
        next.forgetFailures(forKeys: ["y"])
        XCTAssertNil(next.failure(forKey: "y"))
    }

    func testCompactionKeepsResultsAndFailureMarks() {
        let cache = CullAnalysisCache(directory: directory, appVersion: "v")
        cache.batchSize = 500
        for index in 0..<1100 { cache.store(analysis(Double(index)), forKey: "same") }
        cache.storeFailure("bad", forKey: "broken")
        cache.flush()
        let before = cache.byteSize
        let reopened = CullAnalysisCache(directory: directory, appVersion: "v")
        XCTAssertEqual(reopened.analysis(forKey: "same")?.subjectSharpness, 1099)
        XCTAssertEqual(reopened.failure(forKey: "broken"), "bad")
        XCTAssertLessThan(reopened.byteSize, before, "rewritten without the superseded lines")
        let again = CullAnalysisCache(directory: directory, appVersion: "v")
        XCTAssertEqual(again.analysis(forKey: "same")?.subjectSharpness, 1099)
        XCTAssertEqual(again.failure(forKey: "broken"), "bad")
    }

    private final class UnreadableSource: CullSource, @unchecked Sendable {
        let kind: CullSourceKind = .folder
        let title = "Unreadable"
        private let lock = NSLock()
        private(set) var imageRequests = 0
        func loadItems(progress: @escaping @Sendable (Int) -> Void) async throws -> [CullItem] { [] }
        func image(for item: CullItem, maxPixelSize: Int, purpose: CullImagePurpose) async throws -> CullLoadedImage {
            lock.withLock { imageRequests += 1 }
            if item.name.hasPrefix("BAD") { throw CullImageError.unreadable(item.name) }
            return CullLoadedImage(image: CullTestSupport.cgImage())
        }
        var canDelete: Bool { false }
        func delete(_ items: [CullItem]) async -> CullDeleteOutcome { CullDeleteOutcome() }
        func close() {}
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var batches: [CullAnalysisBatch] = []
        func add(_ batch: CullAnalysisBatch) { lock.lock(); batches.append(batch); lock.unlock() }
    }

    func testUnreadableFramesAreNotAnalysedAgainOnTheNextOpen() async {
        let list = [CullTestSupport.item("BAD1", time: 1), CullTestSupport.item("OK1", time: 2), CullTestSupport.item("BAD2", time: 3)]
        let source = UnreadableSource()
        let cache = CullAnalysisCache(directory: directory, appVersion: "v")
        await CullPipeline(source: source, analyzer: FakeAnalyzer(), cache: cache, config: CullConfig()).run(items: list) { _ in }
        XCTAssertEqual(source.imageRequests, 3)

        let next = UnreadableSource()
        let collector = Collector()
        await CullPipeline(source: next, analyzer: FakeAnalyzer(), cache: CullAnalysisCache(directory: directory, appVersion: "v"),
                           config: CullConfig()).run(items: list) { collector.add($0) }
        XCTAssertEqual(next.imageRequests, 0, "nothing is read again")
        let first = collector.batches.first
        XCTAssertEqual(first?.fromCache, true)
        XCTAssertEqual(first?.analyses.count, 1)
        XCTAssertEqual(first?.failures.count, 2)
        XCTAssertEqual(first?.done, 3)
        XCTAssertEqual(first?.total, 3)
    }

    func testAnIcloudOnlyFrameIsRetriedNextTime() async {
        let list = [CullTestSupport.item("P1", time: 1), CullTestSupport.item("P2", time: 2)]
        let source = FakeCullSource(items: list, failing: ["P1"])  // throws notOnDevice
        let cache = CullAnalysisCache(directory: directory, appVersion: "v")
        await CullPipeline(source: source, analyzer: FakeAnalyzer(), cache: cache, config: CullConfig()).run(items: list) { _ in }
        XCTAssertFalse(CullPipeline.isPermanentFailure(CullImageError.notOnDevice("P1")))
        XCTAssertFalse(CullPipeline.isPermanentFailure(CullImageError.gone("P1")))
        XCTAssertTrue(CullPipeline.isPermanentFailure(CullImageError.unreadable("P1")))
        XCTAssertFalse(CullPipeline.isPermanentFailure(CancellationError()))
        XCTAssertEqual(CullAnalysisCache(directory: directory, appVersion: "v").failureCount, 0)
    }

    func testTheSavedResultsAreAlwaysDeliveredFirstEvenWhenThereAreNone() async {
        let list = [CullTestSupport.item("A", time: 1), CullTestSupport.item("B", time: 2)]
        let collector = Collector()
        await CullPipeline(source: FakeCullSource(items: list), analyzer: FakeAnalyzer(),
                           cache: CullAnalysisCache(directory: directory), config: CullConfig()).run(items: list) { collector.add($0) }
        XCTAssertEqual(collector.batches.first?.fromCache, true)
        XCTAssertEqual(collector.batches.first?.analyses.count, 0)
        XCTAssertEqual(collector.batches.first?.done, 0)
        XCTAssertEqual(collector.batches.last?.done, 2)
    }

    // MARK: Restore

    private let scope = CullPhotosScope.day(Date(timeIntervalSince1970: 86400))

    func testRestoreDecisionTable() {
        func decide(_ last: CullLastSource?, folder: Bool = true, photos: Bool = true, asked: Bool = false) -> CullRestore.Action {
            CullRestore.decide(last: last, folderReachable: folder, photosCanRead: photos, userAsked: asked)
        }
        XCTAssertEqual(decide(nil), .openFolder, "nothing saved yet: the remembered folder, as before")
        XCTAssertEqual(decide(nil, folder: false), .none)
        XCTAssertEqual(decide(CullLastSource(kind: .folder)), .openFolder)
        XCTAssertEqual(decide(CullLastSource(kind: .folder), folder: false), .none, "a card that is not there is not opened")
        XCTAssertEqual(decide(CullLastSource(kind: .library)), .openLibrary)
        XCTAssertEqual(decide(CullLastSource(kind: .photos, photosScope: scope, excludeFavorites: true)),
                       .openPhotos(scope, excludeFavorites: true))
        XCTAssertEqual(decide(CullLastSource(kind: .photos, photosScope: scope), folder: false), .openPhotos(scope, excludeFavorites: false),
                       "Photos does not depend on a card")
        XCTAssertEqual(decide(CullLastSource(kind: .photos, photosScope: scope), photos: false), .none)
        XCTAssertEqual(decide(CullLastSource(kind: .photos, photosScope: nil)), .none)
        XCTAssertEqual(decide(CullLastSource(kind: .closed)), .none, "Close is respected")
        XCTAssertEqual(decide(CullLastSource(kind: .closed), asked: true), .openFolder, "Cull Latest still reopens the card")
        XCTAssertEqual(decide(CullLastSource(kind: .closed), folder: false, asked: true), .none)
    }

    func testLastSourceRoundTripsEveryScope() throws {
        let scopes: [CullPhotosScope] = [.recent(count: 500), scope, .dateRange(Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 9)),
                                         .album(localIdentifier: "ALBUM", title: "Trip"), .assets(["A", "B"], title: "Picked"), .allVisible]
        let store = CullLastSourceStore(directory: directory)
        for value in scopes {
            store.save(CullLastSource(kind: .photos, photosScope: value, excludeFavorites: true, openBurst: "P|X"))
            let loaded = CullLastSourceStore(directory: directory).load()
            XCTAssertEqual(loaded?.photosScope, value)
            XCTAssertEqual(loaded?.excludeFavorites, true)
            XCTAssertEqual(loaded?.openBurst, "P|X")
        }
    }

    func testOpenBurstIsRememberedUnlessTheSessionWasClosed() {
        let store = CullLastSourceStore(directory: directory)
        store.updateOpenBurst("F|A")
        XCTAssertNil(store.load(), "nothing is remembered without a source")
        store.save(CullLastSource(kind: .folder))
        store.updateOpenBurst("F|A")
        XCTAssertEqual(store.load()?.openBurst, "F|A")
        store.updateOpenBurst(nil)
        XCTAssertNil(store.load()?.openBurst)
        store.markClosed()
        store.updateOpenBurst("F|B")
        XCTAssertEqual(store.load()?.kind, .closed)
        XCTAssertNil(store.load()?.openBurst)
        store.clear()
        XCTAssertNil(store.load())
    }

    func testBurstToOpenFollowsItsFirstFrame() {
        let a = CullContentID(rawValue: "F|A"), b = CullContentID(rawValue: "F|B"), c = CullContentID(rawValue: "F|C")
        let shown = [(id: a, frames: [a]), (id: b, frames: [b, c])]
        XCTAssertEqual(CullRestore.burstToOpen(saved: "F|B", shown: shown), b)
        XCTAssertEqual(CullRestore.burstToOpen(saved: "F|C", shown: shown), b, "the burst that now holds the frame")
        XCTAssertNil(CullRestore.burstToOpen(saved: "F|Z", shown: shown))
        XCTAssertNil(CullRestore.burstToOpen(saved: nil, shown: shown))
    }

    // MARK: Wording

    func testProgressSaysCheckingBeforeItCounts() {
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(CullProgressWording.headline(checkingSaved: true, done: 0, total: 2400, locale: us), "Checking saved analysis\u{2026}")
        XCTAssertEqual(CullProgressWording.headline(checkingSaved: false, done: 2340, total: 2400, locale: us), "2,340 of 2,400 analyzed")
        XCTAssertEqual(CullProgressWording.headline(checkingSaved: false, done: 0, total: 0, locale: us), "Analyzing photos\u{2026}")
        XCTAssertEqual(CullProgressWording.savedLine(saved: 2340, total: 2400, locale: us), "2,340 of them from last time")
        XCTAssertNil(CullProgressWording.savedLine(saved: 0, total: 2400, locale: us))
        XCTAssertFalse(CullProgressWording.headline(checkingSaved: true, done: 0, total: 2400, locale: us).contains("0 of"))
    }

    // MARK: Photos resource listing

    func testPhotosResourceAnswersAreKeptAcrossLaunches() throws {
        let cache = CullPhotosResourceCache(directory: directory)
        XCTAssertNil(cache.entry(for: "A"))
        let raw = CullPhotosResourceCache.Entry(filename: "IMG_1.JPG", hasAlternateRAW: true, alternateFilename: "IMG_1.ORF")
        cache.store(raw, for: "A")
        cache.store(CullPhotosResourceCache.Entry(filename: "IMG_2.HEIC", hasAlternateRAW: false, alternateFilename: nil), for: "B")
        XCTAssertNil(CullPhotosResourceCache(directory: directory).entry(for: "A"), "not written before a flush")
        cache.flush()
        let next = CullPhotosResourceCache(directory: directory)
        XCTAssertEqual(next.entry(for: "A"), raw)
        XCTAssertEqual(next.entry(for: "B")?.filename, "IMG_2.HEIC")
        XCTAssertNil(next.entry(for: "C"), "a new asset is not in it and is asked from Photos")
        XCTAssertEqual(next.count, 2)
    }

    func testPhotosResourceCacheSkipsTornLinesAndOtherVersions() throws {
        let cache = CullPhotosResourceCache(directory: directory)
        cache.store(CullPhotosResourceCache.Entry(filename: "A.JPG", hasAlternateRAW: false, alternateFilename: nil), for: "A")
        cache.flush()
        var data = try Data(contentsOf: cache.fileURL)
        data.append(Data("{\"v\":99,\"k\":\"V\",\"e\":{\"filename\":\"X\",\"hasAlternateRAW\":false}}\n{\"v\":1,\"k\":\"torn".utf8))
        try data.write(to: cache.fileURL)
        let next = CullPhotosResourceCache(directory: directory)
        XCTAssertEqual(next.count, 1)
        XCTAssertNil(next.entry(for: "V"))
        next.store(CullPhotosResourceCache.Entry(filename: "B.JPG", hasAlternateRAW: false, alternateFilename: nil), for: "B")
        next.flush()
        XCTAssertEqual(CullPhotosResourceCache(directory: directory).entry(for: "B")?.filename, "B.JPG")
    }
}
