import XCTest
@testable import CameraTransfer

/// An open cull shows marks that arrive from another device at once, without being opened again, and never
/// changes what is under the person's finger: the burst open now keeps its marks until another burst opens,
/// and a mark the person makes is never undone. Synthetic items only.
@MainActor
final class ResultsLiveMarksTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("live-marks-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func id(_ value: String) -> CullContentID { CullContentID(rawValue: value) }

    private func makeModel(store: CullDecisionStore) -> CullSessionModel {
        let defaults = UserDefaults(suiteName: "live-marks-\(UUID().uuidString)")!
        let model = CullSessionModel(decisionStore: store,
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder))
        let ids = ["a1", "a2", "b1", "b2"].map(id)
        model.items = ids.map { CullItem(id: $0, name: $0.rawValue, captureDate: nil, detectorForCacheKey: .builtIn) }
        model.bursts = [
            CullBurstState(burst: Burst(frameIDs: [id("a1"), id("a2")], startTime: 0, cameraKey: "c"), ranks: [:], isReady: true),
            CullBurstState(burst: Burst(frameIDs: [id("b1"), id("b2")], startTime: 10, cameraKey: "c"), ranks: [:], isReady: true)
        ]
        return model
    }

    /// What the results engine does when another device's marks are saved here.
    private func arrive(_ store: CullDecisionStore, _ changes: [CullContentID: CullDecision]) {
        let expected = store.decisions(for: Array(changes.keys))
        store.set(changes, ifStill: expected)
        NotificationCenter.default.post(name: ResultsLocalEngine.marksArrived, object: store)
    }

    func testArrivingMarksShowAtOnceOutsideTheOpenBurst() {
        let store = CullDecisionStore(directory: folder)
        let model = makeModel(store: store)
        model.selectedBurstID = id("a1")
        arrive(store, [id("a2"): .reject, id("b1"): .keep])
        XCTAssertEqual(model.decision(id("b1")), .keep, "another burst: shown now")
        XCTAssertEqual(model.decision(id("a2")), .undecided, "the open burst keeps what it shows")
        XCTAssertTrue(model.hasHeldRemoteMarks)
        XCTAssertEqual(model.selectedBurstID, id("a1"), "the selection never moves")
        model.selectedBurstID = id("b1")
        XCTAssertEqual(model.decision(id("a2")), .reject, "shown once another burst opens")
        XCTAssertFalse(model.hasHeldRemoteMarks)
    }

    func testAMarkTheyJustMadeIsNeverUndone() {
        let store = CullDecisionStore(directory: folder)
        let model = makeModel(store: store)
        // An import read "undecided" for b2, then the person kept it, then the import tried to save its Reject.
        let staleExpected: [CullContentID: CullDecision] = [id("b2"): .undecided]
        model.setDecision(.keep, for: id("b2"))
        store.set([id("b2"): .reject], ifStill: staleExpected)
        NotificationCenter.default.post(name: ResultsLocalEngine.marksArrived, object: store)
        XCTAssertEqual(model.decision(id("b2")), .keep)
        XCTAssertEqual(store.decision(for: id("b2")), .keep)
        // Undo still undoes the person's own mark, not the arrived one.
        model.undo()
        XCTAssertEqual(model.decision(id("b2")), .undecided)
    }

    func testAnotherStoresNoticeIsIgnored() {
        let store = CullDecisionStore(directory: folder)
        let model = makeModel(store: store)
        let other = CullDecisionStore(directory: folder.appendingPathComponent("other"))
        model.decisions[id("b1")] = .keep  // shown, as a test sets it
        NotificationCenter.default.post(name: ResultsLocalEngine.marksArrived, object: other)
        XCTAssertEqual(model.decision(id("b1")), .keep, "only its own store's notice refreshes a session")
    }
}
