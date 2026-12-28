import XCTest
@testable import CameraTransfer

/// "Keep Best 1 per Burst" on the session: one Undo puts back every decision it changed, in every burst, and
/// nothing older. Synthetic ids and temporary stores only.
@MainActor
final class CullKeepOnePerBurstUndoTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("keep-one-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func makeModel() -> CullSessionModel {
        let defaults = UserDefaults(suiteName: "keep-one-\(UUID().uuidString)")!
        return CullSessionModel(decisionStore: CullDecisionStore(directory: folder),
                                burstEditStore: CullBurstEditStore(directory: folder),
                                cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                favoriteStore: CullFavoriteStore(directory: folder))
    }

    private func makeCenter() -> UndoCenter {
        let center = UndoCenter()
        center.announce = { _ in }
        center.duration = { 0 }
        return center
    }

    private func burst(_ name: String, count: Int = 3) -> CullKeepOnePerBurst.Burst {
        let frames = (0..<count).map { CullContentID(rawValue: "F|\(name)-\($0)") }
        var suggestions: [CullContentID: CullSuggestion] = [:]
        var scores: [CullContentID: Double] = [:]
        for (index, id) in frames.enumerated() {
            suggestions[id] = index == 0 ? .best : .soft
            scores[id] = index == 0 ? 1 : 0.5
        }
        return CullKeepOnePerBurst.Burst(id: frames[0], frameIDs: frames, suggestions: suggestions, scores: scores,
                                         bestID: frames[0], isReady: true, needsReview: true, isStack: false,
                                         isLoneSpecies: false)
    }

    func testOneUndoPutsBackEveryBurstAndNothingOlder() {
        let model = makeModel()
        let older = CullContentID(rawValue: "F|older")
        model.setDecisions([older: .keep])                                  // an older, unrelated change
        let bursts = [burst("A"), burst("B"), burst("C", count: 4)]
        let plan = CullKeepOnePerBurst.plan(bursts, decisions: model.decisions, favorites: [])
        XCTAssertEqual(plan.burstCount, 3)

        XCTAssertTrue(model.applyKeepOnePerBurst(plan, center: makeCenter()))
        let all = bursts.flatMap(\.frameIDs)
        XCTAssertEqual(all.filter { model.decision($0) == .keep }.count, 3)
        XCTAssertEqual(all.filter { model.decision($0) == .reject }.count, 7)

        model.undo()
        XCTAssertTrue(all.allSatisfy { model.decision($0) == .undecided }, "one Undo restores every burst")
        XCTAssertEqual(model.decision(older), .keep, "the older change stays")
    }

    func testTheUndoMessageRestoresEveryBurst() {
        let model = makeModel()
        let center = makeCenter()
        let bursts = [burst("A"), burst("B")]
        let plan = CullKeepOnePerBurst.plan(bursts, decisions: [:], favorites: [])
        model.applyKeepOnePerBurst(plan, center: center)
        XCTAssertEqual(center.current?.title, "Kept the best photo in each of 2 bursts")

        center.undoCurrent()
        XCTAssertTrue(bursts.flatMap(\.frameIDs).allSatisfy { model.decision($0) == .undecided })
    }

    func testFramesDecidedAfterThePlanWasMadeAreLeftAlone() {
        let model = makeModel()
        let b = burst("A")
        let plan = CullKeepOnePerBurst.plan([b], decisions: [:], favorites: [])
        model.setDecisions([b.frameIDs[1]: .keep])                         // decided while the dialog was up
        model.applyKeepOnePerBurst(plan, center: makeCenter())
        XCTAssertEqual(model.decision(b.frameIDs[1]), .keep)

        model.undo()
        XCTAssertEqual(model.decision(b.frameIDs[1]), .keep, "Undo takes back only this step")
        XCTAssertEqual(model.decision(b.frameIDs[0]), .undecided)
    }

    func testNothingLeftToChangePostsNoUndo() {
        let model = makeModel()
        let center = makeCenter()
        let b = burst("A", count: 2)
        let plan = CullKeepOnePerBurst.plan([b], decisions: [:], favorites: [])
        model.setDecisions([b.frameIDs[0]: .reject, b.frameIDs[1]: .reject])
        XCTAssertFalse(model.applyKeepOnePerBurst(plan, center: center))
        XCTAssertNil(center.current, "an Undo now would take back the earlier change")
        XCTAssertFalse(model.applyKeepOnePerBurst(CullKeepOnePerBurst.Plan(), center: center))
    }
}
