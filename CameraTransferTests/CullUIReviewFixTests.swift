import XCTest
@testable import CameraTransfer

/// Cull screen fixes from the 1228 review (cull-ui-01 to cull-ui-08). All data is synthetic.
@MainActor
final class CullUIReviewFixTests: XCTestCase {
    private var folder: URL!
    private let base = 1_700_000_000.0
    private var started: [CullSessionModel] = []

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cull-ui-fix-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for model in started { model.close() }
        started = []
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    // MARK: Helpers

    private func makeModel(decisionStore: CullDecisionStore? = nil, showSingles: Bool = false) -> CullSessionModel {
        let defaults = UserDefaults(suiteName: "cull-ui-fix-\(UUID().uuidString)")!
        let model = CullSessionModel(analyzer: FakeAnalyzer(),
                                     cache: CullAnalysisCache(directory: folder),
                                     decisionStore: decisionStore ?? CullDecisionStore(directory: folder),
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder))
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        model.forceShowSingles = showSingles
        started.append(model)
        return model
    }

    private func shot(_ name: String, at time: Double, paired: [String] = []) -> CullItem {
        let date = Date(timeIntervalSince1970: time)
        return CullItem(id: .file(filename: name + ".JPG", captureDate: date, size: 100), name: name, captureDate: date,
                        cameraKey: "Cam", pairedAssetIdentifiers: paired, cameraName: "Cam")
    }

    /// A burst of `frames` frames 0.1 s apart, starting `minutes` after the base time.
    private func burst(_ prefix: String, frames: Int, minutes: Double) -> [CullItem] {
        (0..<frames).map { shot("\(prefix)\($0)", at: base + minutes * 60 + Double($0) * 0.1) }
    }

    private func single(_ name: String, minutes: Double) -> CullItem {
        shot(name, at: base + minutes * 60)
    }

    private func start(_ model: CullSessionModel, _ items: [CullItem], failing: Set<String> = []) async {
        model.start(FakeCullSource(items: items, failing: failing))
        await model.untilWorkEnds()
        XCTAssertEqual(model.phase, .finished)
    }

    private func burstState(_ model: CullSessionModel, containing name: String) -> CullBurstState? {
        model.bursts.first { burst in burst.frameIDs.contains { model.item($0)?.name == name } }
    }

    // MARK: cull-ui-01: a second press during the fly-off

    func testSecondDecisionPressOnTheSameFrameDuringItsFlyOffIsIgnored() {
        let frame = CullContentID(rawValue: "F1")
        let now = Date()
        let pending = CullSwipeRequest(kind: .keep, frameID: frame, made: now)
        XCTAssertFalse(CullViewerRules.acceptsDecisionPress(pending: pending, shown: frame, now: now.addingTimeInterval(0.1)),
                       "Keep then Reject within the fly-off must not decide the first frame again")
        XCTAssertTrue(CullViewerRules.acceptsDecisionPress(pending: nil, shown: frame, now: now))
        XCTAssertTrue(CullViewerRules.acceptsDecisionPress(pending: pending, shown: CullContentID(rawValue: "F2"), now: now),
                      "another frame on screen: the press is for it")
        XCTAssertTrue(CullViewerRules.acceptsDecisionPress(pending: pending, shown: frame, now: now.addingTimeInterval(2)),
                      "a request whose fly-off never played does not block for good")
        let heart = CullSwipeRequest(kind: .favorite, frameID: frame, made: now)
        XCTAssertTrue(CullViewerRules.acceptsDecisionPress(pending: heart, shown: frame, now: now))
    }

    // MARK: cull-ui-02: no Undo message for a decision that changed nothing

    func testSettingTheSameDecisionAgainReportsNoChange() {
        let model = makeModel()
        let a = CullContentID(rawValue: "a")
        let b = CullContentID(rawValue: "b")
        XCTAssertTrue(model.setDecision(.keep, for: a))
        XCTAssertTrue(model.setDecision(.reject, for: b))
        let center = UndoCenter()
        center.announce = { _ in }
        center.duration = { 0 }
        // Keep on a frame already kept: nothing recorded, so the viewers post no message for it.
        XCTAssertFalse(model.setDecision(.keep, for: a))
        XCTAssertFalse(model.setDecisions([a: .keep, b: .reject]))
        XCTAssertTrue(model.setDecisions([a: .keep, b: .keep]))
    }

    // MARK: cull-ui-03: Reject Burst spares kept frames and favorites

    func testRejectBurstSparesKeptFramesAndFavorites() async {
        let model = makeModel()
        await start(model, burst("A", frames: 5, minutes: 0))
        guard let a = burstState(model, containing: "A0") else { return XCTFail("no burst") }
        let ids = a.frameIDs
        model.toggleFavorite(ids[3])
        model.setDecision(.undecided, for: ids[3])            // a heart without a keep is spared too
        model.setDecision(.keep, for: ids[4])
        XCTAssertTrue(model.canRejectWholeBurst(a))
        XCTAssertEqual(model.wholeBurstRejectCount(a), 3)

        model.rejectWholeBurst(a)
        XCTAssertEqual(ids[0..<3].map { model.decision($0) }, [.reject, .reject, .reject])
        XCTAssertNotEqual(model.decision(ids[3]), .reject, "a favorite is never rejected by Reject Burst")
        XCTAssertEqual(model.decision(ids[4]), .keep, "a frame you kept stays kept")
        XCTAssertTrue(model.isFavorite(ids[3]))
        XCTAssertFalse(model.canRejectWholeBurst(a), "nothing left to reject: the action is off")

        model.undo()
        XCTAssertEqual(ids[0..<3].map { model.decision($0) }, [.undecided, .undecided, .undecided], "one undo step")
    }

    // MARK: cull-ui-04: Undo reverses "burst finished"

    func testUndoingTheOnlyDecisionOfAFinishedBurstOffersItForReviewAgain() async {
        let model = makeModel()
        await start(model, burst("A", frames: 4, minutes: 0) + burst("B", frames: 4, minutes: 10))
        guard let a = burstState(model, containing: "A0") else { return XCTFail("no burst") }
        model.setDecision(.keep, for: a.frameIDs[0])
        model.finishBurstIfStarted(a.id)                        // Next Burst
        XCTAssertFalse(model.needsReview(a))

        model.undo()
        XCTAssertEqual(model.decision(a.frameIDs[0]), .undecided)
        XCTAssertTrue(model.needsReview(a), "after undo the burst has no decision: it needs review again")
        XCTAssertEqual(model.nextBurstNeedingReview(after: nil), a.id)
    }

    /// rv-cullui F4: the "reviewed" lines Next Burst wrote for the undecided frames go too, so Import does not
    /// count those files as reviewed after the only decision was undone.
    func testUndoAfterNextBurstTakesBackTheReviewedRecord() async {
        let history = ReviewHistoryStore(directory: folder.appendingPathComponent("history"), legacyDecisionsURL: nil)
        let model = makeModel(decisionStore: CullDecisionStore(directory: folder, reviewHistory: history))
        let items = burst("A", frames: 4, minutes: 0)
        await start(model, items)
        guard let a = burstState(model, containing: "A0") else { return XCTFail("no burst") }
        model.setDecision(.keep, for: a.frameIDs[0])
        model.finishBurstIfStarted(a.id)                        // Next Burst
        func verdict(_ item: CullItem) -> ReviewVerdict? {
            history.index().verdict(filename: item.name + ".JPG", size: 100, captureDate: item.captureDate)
        }
        XCTAssertEqual(verdict(items[2]), .reviewed, "set-up: the undecided frames were recorded as reviewed")
        model.undo()
        XCTAssertTrue(model.needsReview(a))
        XCTAssertNil(verdict(items[2]), "no longer recorded as reviewed")
        XCTAssertNil(verdict(items[0]), "the undone keep is cleared too")
    }

    func testUndoKeepsABurstFinishedWhileItStillHasADecision() async {
        let model = makeModel()
        await start(model, burst("A", frames: 4, minutes: 0))
        guard let a = burstState(model, containing: "A0") else { return XCTFail("no burst") }
        model.setDecision(.keep, for: a.frameIDs[0])
        model.setDecision(.reject, for: a.frameIDs[1])
        model.finishBurstIfStarted(a.id)
        model.undo()
        XCTAssertFalse(model.needsReview(a), "the keep is still there: the burst stays finished")
    }

    // MARK: cull-ui-06: merges never join only a hidden single photo

    func testMergeWithNextAcrossAHiddenSingleJoinsTheNextShownBurst() async {
        let model = makeModel()
        await start(model, burst("A", frames: 3, minutes: 0) + [single("S", minutes: 10)] + burst("B", frames: 3, minutes: 20))
        model.showSingles = false
        XCTAssertEqual(model.visibleBursts.count, 2)
        guard let a = burstState(model, containing: "A0") else { return XCTFail("no burst") }
        XCTAssertTrue(model.canMergeWithNext(a))
        XCTAssertFalse(model.canMergeWithPrevious(a), "only a hidden photo (none) before it")

        model.mergeWithNext(a)
        guard let merged = burstState(model, containing: "A0") else { return XCTFail("no burst") }
        XCTAssertTrue(merged.frameIDs.contains { model.item($0)?.name == "B0" }, "A joins B, the next burst the list shows")
        XCTAssertEqual(merged.count, 7)
        XCTAssertEqual(model.visibleBursts.count, 1)
    }

    func testMergeWithPreviousAcrossAHiddenSingleJoinsThePreviousShownBurst() async {
        let model = makeModel()
        await start(model, burst("A", frames: 3, minutes: 0) + [single("S", minutes: 10)] + burst("B", frames: 3, minutes: 20))
        model.showSingles = false
        guard let b = burstState(model, containing: "B0") else { return XCTFail("no burst") }
        XCTAssertTrue(model.canMergeWithPrevious(b))
        XCTAssertFalse(model.canMergeWithNext(b))
        model.mergeWithPrevious(b)
        guard let merged = burstState(model, containing: "B0") else { return XCTFail("no burst") }
        XCTAssertTrue(merged.frameIDs.contains { model.item($0)?.name == "A0" }, "B joins A, not the hidden single alone")
        XCTAssertEqual(model.visibleBursts.count, 1)
    }

    func testMergeIsOffWhenTheOnlyNeighbourIsAHiddenSingle() async {
        let model = makeModel()
        await start(model, burst("A", frames: 3, minutes: 0) + [single("S", minutes: 10)])
        model.showSingles = false
        guard let a = burstState(model, containing: "A0") else { return XCTFail("no burst") }
        XCTAssertFalse(model.canMergeWithNext(a))
        let before = model.bursts.count
        model.mergeWithNext(a)
        XCTAssertEqual(model.bursts.count, before, "nothing joined")
        XCTAssertFalse(model.canUndo)
    }

    // MARK: cull-ui-07: a sync refresh keeps a mark saved for the other half of a pair

    func testRefreshFromStoreKeepsAMarkSavedUnderAPairedFile() async {
        let store = CullDecisionStore(directory: folder)
        let model = makeModel(decisionStore: store)
        let items = [shot("P0", at: base, paired: ["raw-0"]), shot("P1", at: base + 0.1, paired: ["raw-1"])]
        // Another device marked only the RAW of P0.
        store.set([CullContentID.photosAsset("raw-0"): .keep])
        await start(model, items)
        model.selectedBurstID = nil
        XCTAssertEqual(model.decision(items[0].id), .keep, "found on load through the pair")

        model.refreshDecisionsFromStore()                      // the next marks-arrived notification
        XCTAssertEqual(model.decision(items[0].id), .keep, "a refresh must not clear it")
    }

    // MARK: cull-ui-05: a burst whose frames all failed is never "Reviewed"

    func testBurstWhoseFramesAllFailedCouldNotBeAnalyzed() async {
        let model = makeModel()
        await start(model, burst("A", frames: 3, minutes: 0) + burst("B", frames: 3, minutes: 10), failing: ["A0", "A1", "A2"])
        guard let a = burstState(model, containing: "A0"), let b = burstState(model, containing: "B0") else { return XCTFail("no burst") }
        XCTAssertTrue(a.isReady)
        XCTAssertFalse(model.needsReview(a))
        XCTAssertTrue(model.couldNotBeAnalyzed(a), "the row says it could not be analyzed, not Reviewed")
        XCTAssertFalse(model.couldNotBeAnalyzed(b))
    }

    // MARK: cull-ui-08: Next Burst follows the list's filter

    func testNextBurstNeedingReviewStaysInTheFilteredList() async {
        let model = makeModel(showSingles: true)
        let items = burst("A", frames: 3, minutes: 0) + [single("S1", minutes: 10)]
            + burst("B", frames: 3, minutes: 20) + [single("S2", minutes: 30)]
        await start(model, items)
        XCTAssertTrue(model.showSingles)
        model.filter = .singles
        XCTAssertEqual(model.effectiveFilter, .singles)
        guard let s1 = burstState(model, containing: "S1"), let s2 = burstState(model, containing: "S2"),
              let b = burstState(model, containing: "B0") else { return XCTFail("no burst") }
        XCTAssertTrue(model.needsReview(b))
        XCTAssertEqual(model.nextBurstNeedingReview(after: s1.id), s2.id, "the next burst the list shows, not B")
        XCTAssertEqual(model.adjacentBurst(to: s1.id, offset: 1), s2.id)

        // The filter has none left: the other bursts still come next (the end screen's "review remaining").
        model.setDecision(.keep, for: s2.frameIDs[0])
        model.setDecision(.keep, for: s1.frameIDs[0])
        XCTAssertNotNil(model.nextBurstNeedingReview(after: s1.id))
    }

    func testNextBurstUnderNeedsReviewStartsAfterTheBurstJustDecided() async {
        let model = makeModel()
        await start(model, burst("A", frames: 2, minutes: 0) + burst("B", frames: 2, minutes: 10) + burst("C", frames: 2, minutes: 20))
        model.filter = .needsReview
        guard let b = burstState(model, containing: "B0"), let c = burstState(model, containing: "C0") else { return XCTFail("no burst") }
        model.setDecisions([b.frameIDs[0]: .keep, b.frameIDs[1]: .reject])
        XCTAssertFalse(model.filteredBursts.contains { $0.id == b.id }, "B left the filtered list")
        XCTAssertEqual(model.nextBurstNeedingReview(after: b.id), c.id, "after B, not back to the top")
    }
}
