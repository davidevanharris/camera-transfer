import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import CameraTransfer

/// Continue Reviewing: scope identity, the list's rules, the words and the store. All data is synthetic.
final class CullSessionIndexTests: XCTestCase {
    private var folder: URL!
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private let locale = Locale(identifier: "en_US")

    override func setUp() {
        super.setUp()
        folder = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func record(_ id: String, opened: Double, kind: CullSessionRecord.Kind = .photos, photos: Int = 10,
                        toReview: Int? = 3, complete: Bool = true, version: Int = FrameAnalysis.currentVersion) -> CullSessionRecord {
        CullSessionRecord(id: id, kind: kind, photosScope: kind == .photos ? .recent(count: 10) : nil, title: "T-\(id)",
                          photoCount: photos, burstsToReview: toReview, analysisComplete: complete, analysisVersion: version,
                          lastOpened: Date(timeIntervalSince1970: opened))
    }

    // MARK: Identity

    func testDayIdentityIgnoresTheTimeOfDayAndNamesTheCalendarDay() {
        let morning = utc.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 8))!
        let evening = morning.addingTimeInterval(12 * 3600)
        let a = CullSessionIdentity.photos(.day(morning), excludeFavorites: false, calendar: utc)
        XCTAssertEqual(a, CullSessionIdentity.photos(.day(evening), excludeFavorites: false, calendar: utc))
        XCTAssertEqual(a, "photos|day|2026-12-20")
        XCTAssertEqual(CullSessionIdentity.photos(.day(morning), excludeFavorites: true, calendar: utc), "photos|day|2026-12-20|nofav")
    }

    func testOtherScopesHaveStableDistinctIdentities() {
        let start = utc.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let end = utc.date(from: DateComponents(year: 2026, month: 12, day: 4))!
        XCTAssertEqual(CullSessionIdentity.photos(.dateRange(start, end), excludeFavorites: false, calendar: utc),
                       "photos|range|2026-12-01|2026-12-04")
        XCTAssertEqual(CullSessionIdentity.photos(.album(localIdentifier: "A1", title: "Garden"), excludeFavorites: false), "photos|album|A1")
        XCTAssertEqual(CullSessionIdentity.photos(.recent(count: 500), excludeFavorites: false), "photos|recent|500")
        XCTAssertEqual(CullSessionIdentity.photos(.allVisible, excludeFavorites: false), "photos|all")
        // The same picked photos in another order are the same cull; another set is not.
        let picked = CullSessionIdentity.photos(.assets(["a", "b", "c"], title: "Picked"), excludeFavorites: false)
        XCTAssertEqual(picked, CullSessionIdentity.photos(.assets(["c", "a", "b"], title: "Other title"), excludeFavorites: false))
        XCTAssertNotEqual(picked, CullSessionIdentity.photos(.assets(["a", "b", "d"], title: "Picked"), excludeFavorites: false))
        XCTAssertEqual(CullSessionIdentity.folder(volumeID: "V", pathOnVolume: "/DCIM"), "folder|V|/DCIM")
        XCTAssertEqual(CullSessionIdentity.folder(volumeID: nil, pathOnVolume: "/x"), "folder|-|/x")
    }

    func testStableHashIsTheSameOnEveryLaunch() {
        // FNV-1a 64 of "" and "a" (published values).
        XCTAssertEqual(CullSessionIdentity.stableHash(""), "cbf29ce484222325")
        XCTAssertEqual(CullSessionIdentity.stableHash("a"), "af63dc4c8601ec8c")
    }

    // MARK: Rules

    func testUpsertReplacesByIdKeepsNewestFirstAndCaps() {
        var list: [CullSessionRecord] = []
        list = CullSessionIndex.upsert(list, record("a", opened: 1))
        list = CullSessionIndex.upsert(list, record("b", opened: 3))
        list = CullSessionIndex.upsert(list, record("a", opened: 5, photos: 99))
        XCTAssertEqual(list.map(\.id), ["a", "b"])
        XCTAssertEqual(list.first?.photoCount, 99)
        list = CullSessionIndex.upsert(list, record("c", opened: 0), cap: 2)
        XCTAssertEqual(list.map(\.id), ["a", "b"], "beyond the cap the one opened longest ago goes")
        XCTAssertEqual(CullSessionIndex.remove(list, id: "a").map(\.id), ["b"])
    }

    func testCullsWhosePhotosAreGoneAreDroppedButUncountedOnesStay() {
        let list = [record("a", opened: 1), record("b", opened: 2), record("card", opened: 3, kind: .folder)]
        XCTAssertEqual(CullSessionIndex.droppingGone(list, counts: ["a": 0, "b": 4]).map(\.id), ["b", "card"])
    }

    func testStaleAndLeavingRulesAndNewPhotos() {
        XCTAssertFalse(CullSessionIndex.isStale(record("a", opened: 1)))
        XCTAssertTrue(CullSessionIndex.isStale(record("a", opened: 1, version: FrameAnalysis.currentVersion - 1)))
        XCTAssertTrue(CullSessionIndex.leavesList(finishApplied: true, burstsToReview: 0, analysisComplete: true))
        XCTAssertFalse(CullSessionIndex.leavesList(finishApplied: true, burstsToReview: 4, analysisComplete: true),
                       "bursts still to review: it stays listed")
        XCTAssertFalse(CullSessionIndex.leavesList(finishApplied: true, burstsToReview: 0, analysisComplete: false))
        XCTAssertFalse(CullSessionIndex.leavesList(finishApplied: false, burstsToReview: 0, analysisComplete: true))
        XCTAssertFalse(CullSessionIndex.leavesList(finishApplied: true, burstsToReview: nil, analysisComplete: true))
        XCTAssertEqual(CullSessionIndex.newPhotos(now: 424, before: 412), 12)
        XCTAssertEqual(CullSessionIndex.newPhotos(now: 400, before: 412), 0)
    }

    // MARK: Words

    func testRowWording() {
        XCTAssertEqual(CullContinueWording.detail(record("a", opened: 1, photos: 412, toReview: 31), locale: locale),
                       "412 photos \u{00B7} 31 bursts to review")
        XCTAssertEqual(CullContinueWording.detail(record("a", opened: 1, photos: 1, toReview: 1), locale: locale),
                       "1 photo \u{00B7} 1 burst to review")
        XCTAssertEqual(CullContinueWording.detail(record("a", opened: 1, photos: 96, toReview: 0), locale: locale),
                       "96 photos \u{00B7} all reviewed, Finish to apply your marks")
        XCTAssertEqual(CullContinueWording.detail(record("a", opened: 1, photos: 640, toReview: 18, complete: false), locale: locale),
                       "640 photos \u{00B7} analysis not finished")
        var overnight = record("a", opened: 1, photos: 1_280, toReview: nil)
        overnight.addedOvernight = true
        overnight.analysedOvernight = 12
        XCTAssertEqual(CullContinueWording.detail(overnight, locale: locale), "1,280 photos \u{00B7} ready to review")
        XCTAssertEqual(CullContinueWording.note(overnight, locale: locale), "12 photos analyzed overnight")
        XCTAssertEqual(CullContinueWording.note(record("a", opened: 1, version: FrameAnalysis.currentVersion - 1)),
                       "Updating after an app update. Your marks stay, and the earlier results show until then.")
        XCTAssertNil(CullContinueWording.note(record("a", opened: 1)))
        XCTAssertEqual(CullContinueWording.newPhotos(12, locale: locale), "12 new photos added since you last opened this. Only they are analyzed.")
        XCTAssertEqual(CullContinueWording.newPhotos(1, locale: locale), "1 new photo added since you last opened this. Only they are analyzed.")
        XCTAssertNil(CullContinueWording.newPhotos(0))
        XCTAssertTrue(CullContinueWording.removed("Dec 20, 2026").contains("No photos were deleted"))
        XCTAssertTrue(CullContinueWording.footer.contains("deletes no photos"))
    }

    func testUpdatingLine() {
        XCTAssertEqual(CullContinueWording.updating(stale: 280, total: 400, running: true, locale: locale), "Updating analysis: 120 of 400")
        XCTAssertEqual(CullContinueWording.updating(stale: 280, total: 400, running: false, locale: locale),
                       "Earlier analysis shown for 280 photos. It updates when you continue, or overnight.")
        XCTAssertNil(CullContinueWording.updating(stale: 0, total: 400, running: true))
    }

    func testDateRangeWording() throws {
        let day = utc.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9))!
        XCTAssertNil(CullContinueWording.dateRange(first: nil, last: nil, calendar: utc, locale: locale))
        XCTAssertEqual(CullContinueWording.dateRange(first: day, last: day.addingTimeInterval(3600), calendar: utc, locale: locale),
                       "Dec 20, 2026")
        let span = try XCTUnwrap(CullContinueWording.dateRange(first: day.addingTimeInterval(-2 * 86_400), last: day,
                                                               calendar: utc, locale: locale))
        XCTAssertTrue(span.contains("18") && span.contains("20"), span)
    }

    // MARK: Store

    func testStoreRoundTripRemoveAndFinish() {
        let store = CullSessionIndexStore(directory: folder)
        store.upsert(record("a", opened: 1, photos: 12))
        store.upsert(record("b", opened: 2))
        // A new store (the next launch) reads the same rows, newest first.
        let reread = CullSessionIndexStore(directory: folder)
        XCTAssertEqual(reread.records().map(\.id), ["b", "a"])
        XCTAssertEqual(reread.record(id: "a")?.photoCount, 12)
        reread.remove(id: "a")
        XCTAssertEqual(reread.removedCount(id: "a"), 12, "removed rows are remembered so the night does not add them back")
        reread.finish(id: "b")
        XCTAssertNil(reread.removedCount(id: "b"), "a finished cull is not 'removed'")
        XCTAssertEqual(CullSessionIndexStore(directory: folder).records(), [])
        // Opening it again lists it again.
        reread.upsert(record("a", opened: 9))
        XCTAssertNil(reread.removedCount(id: "a"))
    }

    func testUnreadableOrNewerFileReadsAsEmpty() throws {
        let store = CullSessionIndexStore(directory: folder)
        try Data("not json".utf8).write(to: store.fileURL)
        XCTAssertEqual(CullSessionIndexStore(directory: folder).records(), [])
        var contents = CullSessionIndexStore.Contents()
        contents.version = CullSessionIndexStore.Contents.currentVersion + 1
        contents.records = [record("a", opened: 1)]
        try JSONEncoder().encode(contents).write(to: store.fileURL)
        XCTAssertEqual(CullSessionIndexStore(directory: folder).records(), [])
    }

    func testDropGoneThroughTheStore() {
        let store = CullSessionIndexStore(directory: folder)
        store.upsert(record("a", opened: 1))
        store.upsert(record("b", opened: 2))
        store.dropGone(counts: ["a": 0])
        XCTAssertEqual(store.records().map(\.id), ["b"])
    }

    func testOnlyCountsDatesTitlesAndLocalIdentifiersAreSaved() throws {
        let store = CullSessionIndexStore(directory: folder)
        var row = record("photos|day|2026-12-20", opened: 1)
        row.thumbnailAssetID = "LOCAL-ID/L0/001"
        store.upsert(row)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
        let saved = try XCTUnwrap((object["records"] as? [[String: Any]])?.first)
        let allowed: Set<String> = ["id", "kind", "photosScope", "excludeFavorites", "folderBookmark", "title", "firstDate", "lastDate",
                                    "photoCount", "burstsToReview", "analysisComplete", "analysisVersion", "lastOpened",
                                    "thumbnailAssetID", "analysedOvernight", "addedOvernight"]
        XCTAssertTrue(Set(saved.keys).isSubset(of: allowed), "\(saved.keys)")
    }

    // MARK: Earlier analysis versions

    func testEarlierVersionResultsAreKeptAsideAndReplacedNeverCountedAsAnalysed() {
        let cache = CullAnalysisCache(directory: folder, maxPendingAge: 0.05)
        var old = FrameAnalysis()
        old.version = FrameAnalysis.currentVersion - 1
        old.subjectSharpness = 7
        cache.store(old, forKey: "a")
        cache.store(old, forKey: "b")
        cache.flush()
        let reopened = CullAnalysisCache(directory: folder)
        XCTAssertNil(reopened.analysis(forKey: "a"), "an earlier result is not a current one")
        XCTAssertEqual(reopened.staleAnalyses(forKeys: ["a", "b", "c"]).count, 2)
        XCTAssertEqual(reopened.staleAnalyses(forKeys: ["a"])["a"]?.subjectSharpness, 7)
        reopened.store(FrameAnalysis(), forKey: "a")
        XCTAssertNil(reopened.staleAnalyses(forKeys: ["a"])["a"], "the new result replaces it")
        reopened.flush()
        let third = CullAnalysisCache(directory: folder)
        XCTAssertNotNil(third.analysis(forKey: "a"))
        XCTAssertEqual(third.staleCount, 1)
        // A newer version (going back to an older build) is not used.
        var newer = FrameAnalysis()
        newer.version = FrameAnalysis.currentVersion + 1
        third.store(newer, forKey: "n")
        third.flush()
        XCTAssertEqual(CullAnalysisCache(directory: folder).staleAnalyses(forKeys: ["n"]).count, 0)
    }

    func testPartitionOffersEarlierResultsButStillAnalysesThePhotos() {
        let cache = CullAnalysisCache(directory: folder)
        let items = [CullTestSupport.item("A", time: 1), CullTestSupport.item("B", time: 2), CullTestSupport.item("C", time: 3)]
        var old = FrameAnalysis()
        old.version = FrameAnalysis.currentVersion - 1
        cache.store(old, forKey: items[0].analysisKey)
        cache.store(FrameAnalysis(), forKey: items[1].analysisKey)
        let partition = CullPipeline.partitionAll(items, cache: cache, keepOrder: true)
        XCTAssertEqual(partition.cached.map(\.0), [items[1].id])
        XCTAssertEqual(partition.remaining.map(\.id), [items[0].id, items[2].id])
        XCTAssertEqual(partition.stale.map(\.0), [items[0].id])
    }

    func testCompactionKeepsEarlierResults() throws {
        let cache = CullAnalysisCache(directory: folder)
        var old = FrameAnalysis()
        old.version = FrameAnalysis.currentVersion - 1
        // Many superseded lines for one key force a compaction on the next load.
        for _ in 0..<1_200 { cache.store(old, forKey: "a") }
        cache.flush()
        XCTAssertEqual(CullAnalysisCache(directory: folder).staleCount, 1)
        XCTAssertEqual(CullAnalysisCache(directory: folder).staleAnalyses(forKeys: ["a"]).count, 1, "still there after compacting")
    }
}

/// A real cull on a temporary card (tiny generated JPEGs, a fake analyser): its row is written while it is
/// open, says what is left, leaves the list after Finish when nothing is left, a reopened cull says how many
/// photos are new and analyses only them, and earlier-version results show at once and are replaced.
@MainActor
final class CullSessionTrackingTests: XCTestCase {
    private var folder: URL!
    private var models: [CullSessionModel] = []

    override func setUp() {
        super.setUp()
        folder = CullTestSupport.temporaryDirectory()
        GentleScroll.shared.reset()
    }

    override func tearDown() {
        for model in models { model.close() }
        models = []
        CullSessionModel.sessionWriter.sync {}
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func writeJPEG(_ url: URL) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, CullTestSupport.cgImage(width: 48, height: 32), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func writeCard(photos: Int) throws -> URL {
        let card = folder.appendingPathComponent("CARD", isDirectory: true)
        let dcim = card.appendingPathComponent("DCIM/100TEST", isDirectory: true)
        try FileManager.default.createDirectory(at: dcim, withIntermediateDirectories: true)
        for index in 0..<photos { try writeJPEG(dcim.appendingPathComponent(String(format: "IMG_%04d.JPG", index))) }
        return card
    }

    private func makeModel(index: CullSessionIndexStore, analyzer: FakeAnalyzer = FakeAnalyzer()) -> CullSessionModel {
        let defaults = UserDefaults(suiteName: "cull-tracking-\(UUID().uuidString)")!
        let model = CullSessionModel(analyzer: analyzer, cache: CullAnalysisCache(directory: folder),
                                     decisionStore: CullDecisionStore(directory: folder),
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder))
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        model.skipCameraChooser = true
        model.sessionIndex = index
        models.append(model)
        return model
    }

    private func waitUntil(_ seconds: TimeInterval = 40, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func source(_ card: URL) -> FileCullSource {
        FileCullSource(folder: card, metadataCache: CullMetadataCache(directory: folder.appendingPathComponent(".meta")))
    }

    private func ready(_ model: CullSessionModel, items: Int) -> Bool {
        model.phase == .finished && model.items.count == items && !model.visibleBursts.isEmpty
            && model.visibleBursts.allSatisfy(\.isReady)
    }

    func testOpenCullIsListedWithItsCountsAndLeavesAfterFinish() async throws {
        let card = try writeCard(photos: 3)
        let index = CullSessionIndexStore(directory: folder.appendingPathComponent("index"))
        let model = makeModel(index: index)
        model.start(source(card))
        await waitUntil { self.ready(model, items: 3) }
        XCTAssertTrue(ready(model, items: 3))
        model.noteSessionProgressNow()
        CullSessionModel.sessionWriter.sync {}
        let row = try XCTUnwrap(index.records().first)
        XCTAssertEqual(row.kind, .folder)
        XCTAssertEqual(row.title, "CARD")
        XCTAssertEqual(row.photoCount, 3)
        XCTAssertTrue(row.analysisComplete)
        XCTAssertEqual(row.burstsToReview, model.burstsToReviewCount)
        XCTAssertGreaterThan(row.burstsToReview ?? 0, 0)
        XCTAssertEqual(row.analysisVersion, FrameAnalysis.currentVersion)
        XCTAssertNotNil(row.folderBookmark, "a card can be opened again from the list")

        // Finish with bursts still to review: it stays.
        model.noteFinishApplied()
        CullSessionModel.sessionWriter.sync {}
        XCTAssertEqual(index.records().count, 1)

        // Everything decided, Finish applied: it leaves the list, and closing does not put it back.
        model.setDecisions(Dictionary(uniqueKeysWithValues: model.scopedItems.map { ($0.id, CullDecision.keep) }))
        XCTAssertEqual(model.burstsToReviewCount, 0)
        model.noteFinishApplied()
        model.close()
        CullSessionModel.sessionWriter.sync {}
        XCTAssertEqual(index.records(), [])
        XCTAssertNil(index.removedCount(id: row.id))
    }

    func testReopenedCullSaysHowManyPhotosAreNewAndAnalysesOnlyThem() async throws {
        let card = try writeCard(photos: 3)
        let index = CullSessionIndexStore(directory: folder.appendingPathComponent("index"))
        let first = makeModel(index: index)
        first.start(source(card))
        await waitUntil { self.ready(first, items: 3) }
        first.close()
        CullSessionModel.sessionWriter.sync {}
        let saved = try XCTUnwrap(index.records().first)
        XCTAssertEqual(saved.photoCount, 3)

        // One photo added to the card, then the cull is opened again from its row.
        try writeJPEG(card.appendingPathComponent("DCIM/100TEST/IMG_0100.JPG"))
        let analyzer = FakeAnalyzer()
        let second = makeModel(index: index, analyzer: analyzer)
        second.start(source(card))
        second.resumeBaseline = saved.photoCount
        await waitUntil { self.ready(second, items: 4) }
        second.noteSessionProgressNow()
        XCTAssertEqual(second.message, "1 new photo added since you last opened this. Only they are analyzed.")
        XCTAssertEqual(analyzer.calls, 1, "the three photos analysed before come from the saved analysis")
        CullSessionModel.sessionWriter.sync {}
        XCTAssertEqual(index.records().first?.photoCount, 4)
    }

    func testAfterAnAnalysisChangeMarksStayAndEarlierResultsAreReplaced() async throws {
        let card = try writeCard(photos: 3)
        let index = CullSessionIndexStore(directory: folder.appendingPathComponent("index"))
        let first = makeModel(index: index)
        first.start(source(card))
        await waitUntil { self.ready(first, items: 3) }
        let kept = try XCTUnwrap(first.scopedItems.first?.id)
        first.setDecision(.keep, for: kept)
        first.close()
        CullSessionModel.sessionWriter.sync {}

        // As if an update changed the analysis: every saved result is of the earlier version now.
        let file = folder.appendingPathComponent("analysis.jsonl")
        let text = try String(contentsOf: file, encoding: .utf8)
        try text.replacingOccurrences(of: "\"version\":\(FrameAnalysis.currentVersion)",
                                      with: "\"version\":\(FrameAnalysis.currentVersion - 1)")
            .write(to: file, atomically: true, encoding: .utf8)

        let analyzer = FakeAnalyzer()
        let second = makeModel(index: index, analyzer: analyzer)
        second.start(source(card))
        await waitUntil { self.ready(second, items: 3) && second.staleFrames.isEmpty }
        XCTAssertEqual(second.updatingTotal, 3, "the earlier results were shown first")
        XCTAssertEqual(analyzer.calls, 3, "then every photo was analysed again")
        XCTAssertTrue(second.staleFrames.isEmpty)
        XCTAssertNil(second.updatingLine)
        XCTAssertEqual(second.decision(kept), .keep, "marks survive the change")
        XCTAssertTrue(second.analyses.values.allSatisfy { $0.version == FrameAnalysis.currentVersion })
        second.noteSessionProgressNow()
        CullSessionModel.sessionWriter.sync {}
        XCTAssertEqual(index.records().first?.analysisVersion, FrameAnalysis.currentVersion)
    }
}
