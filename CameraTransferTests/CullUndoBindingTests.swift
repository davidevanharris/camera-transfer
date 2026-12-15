import XCTest
@testable import CameraTransfer

/// Safety audit M3: the shell's Undo message is bound to exactly one change. Undoing that change any
/// other way withdraws the message, and the message never undoes an older or newer change.
@MainActor
final class CullUndoBindingTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("undo-binding-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func makeModel() -> CullSessionModel {
        let defaults = UserDefaults(suiteName: "undo-binding-\(UUID().uuidString)")!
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

    private func id(_ value: String) -> CullContentID { CullContentID(rawValue: value) }

    func testUndoneInViewWithdrawsTheMessageAndNeverUndoesTheOlderChange() {
        let model = makeModel()
        let center = makeCenter()
        model.setDecisions([id("a1"): .keep, id("a2"): .keep])            // an older, unrelated change
        model.setDecisions([id("b1"): .reject, id("b2"): .reject])
        model.postUndo("Rejected 2 photos", center: center)
        XCTAssertNotNil(center.current)

        model.undo()                                                       // the in-view Undo or ⌘Z
        XCTAssertNil(center.current, "the message is withdrawn when its change is undone another way")
        XCTAssertEqual(model.decision(id("b1")), .undecided)

        center.undoCurrent()                                               // nothing left to tap
        XCTAssertEqual(model.decision(id("a1")), .keep, "the older change is never undone by the message")
        XCTAssertEqual(model.decision(id("a2")), .keep)
    }

    func testMessageDoesNothingOnceANewerChangeIsOnTop() {
        let model = makeModel()
        let center = makeCenter()
        model.setDecisions([id("b1"): .reject, id("b2"): .reject])
        model.postUndo("Rejected 2 photos", center: center)
        model.setDecisions([id("c1"): .keep, id("c2"): .keep])            // a newer change without a message
        center.undoCurrent()
        XCTAssertEqual(model.decision(id("c1")), .keep, "the newer change is not undone")
        XCTAssertEqual(model.decision(id("b1")), .reject, "and the bound change is not undone out of order")
    }

    func testMessageUndoesExactlyItsChange() {
        let model = makeModel()
        let center = makeCenter()
        model.setDecisions([id("a1"): .keep, id("a2"): .keep])
        model.setDecisions([id("b1"): .reject, id("b2"): .reject])
        model.postUndo("Rejected 2 photos", center: center)
        center.undoCurrent()
        XCTAssertEqual(model.decision(id("b1")), .undecided)
        XCTAssertEqual(model.decision(id("a1")), .keep)
        XCTAssertFalse(model.undo(onlyIf: -1))
    }

    func testStackIDsFollowUndoAndRedo() {
        var stack = CullUndoStack<String>()
        let first = stack.record("a")
        let second = stack.record("b")
        XCTAssertEqual(stack.topID, second)
        _ = stack.undo()
        XCTAssertEqual(stack.topID, first)
        XCTAssertFalse(stack.isDone(second))
        _ = stack.redo()
        XCTAssertEqual(stack.topID, second)
        XCTAssertTrue(stack.isDone(second))
        let third = stack.record("c")
        XCTAssertNotEqual(third, second)
        stack.clear()
        XCTAssertNil(stack.topID)
    }

    func testWithdrawOnlyTakesAwayThatOffer() {
        let center = makeCenter()
        center.post("First") {}
        let firstID = center.current?.id
        center.post("Second") {}
        center.withdraw(id: try! XCTUnwrap(firstID))
        XCTAssertEqual(center.current?.title, "Second", "a newer offer stays")
    }
}
