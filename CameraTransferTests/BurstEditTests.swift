import XCTest
@testable import CameraTransfer

final class BurstEditTests: XCTestCase {
    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: name) }

    private var bursts: [Burst] {
        [Burst(frameIDs: [id("a1"), id("a2")], startTime: 0, cameraKey: "c"),
         Burst(frameIDs: [id("b1"), id("b2"), id("b3")], startTime: 10, cameraKey: "c"),
         Burst(frameIDs: [id("c1")], startTime: 20, cameraKey: "c")]
    }

    private func names(_ result: [Burst]) -> [[String]] {
        result.map { $0.frameIDs.map(\.rawValue) }
    }

    func testNoEditsKeepsGrouping() {
        XCTAssertEqual(names(BurstEditor.apply(bursts, edits: BurstEdits())), [["a1", "a2"], ["b1", "b2", "b3"], ["c1"]])
    }

    func testMergeWithPrevious() {
        let edits = BurstEditor.mergeWithPrevious(bursts[1], edits: BurstEdits())
        XCTAssertEqual(names(BurstEditor.apply(bursts, edits: edits)), [["a1", "a2", "b1", "b2", "b3"], ["c1"]])
        // Merging the next one too chains.
        let more = BurstEditor.mergeWithPrevious(bursts[2], edits: edits)
        XCTAssertEqual(names(BurstEditor.apply(bursts, edits: more)), [["a1", "a2", "b1", "b2", "b3", "c1"]])
        // The first burst has nothing before it.
        let first = BurstEditor.mergeWithPrevious(bursts[0], edits: BurstEdits())
        XCTAssertEqual(names(BurstEditor.apply(bursts, edits: first)), [["a1", "a2"], ["b1", "b2", "b3"], ["c1"]])
    }

    func testSplitAndUndoTheSplitByMergingBack() {
        let split = BurstEditor.split(before: id("b2"), in: bursts[1], edits: BurstEdits())
        let result = BurstEditor.apply(bursts, edits: split)
        XCTAssertEqual(names(result), [["a1", "a2"], ["b1"], ["b2", "b3"], ["c1"]])
        XCTAssertEqual(result[2].id, id("b2"))
        // Merging the new burst back removes the split.
        let merged = BurstEditor.mergeWithPrevious(result[2], edits: split)
        XCTAssertFalse(merged.breakBefore.contains(id("b2")))
        XCTAssertEqual(names(BurstEditor.apply(bursts, edits: merged)), [["a1", "a2"], ["b1", "b2", "b3"], ["c1"]])
        // Splitting at the first frame does nothing.
        XCTAssertEqual(BurstEditor.split(before: id("b1"), in: bursts[1], edits: BurstEdits()), BurstEdits())
    }

    func testResetRemovesEditsOfTheBurst() {
        var edits = BurstEditor.mergeWithPrevious(bursts[1], edits: BurstEdits())
        let merged = BurstEditor.apply(bursts, edits: edits)
        edits = BurstEditor.split(before: id("b3"), in: merged[0], edits: edits)
        XCTAssertEqual(names(BurstEditor.apply(bursts, edits: edits)), [["a1", "a2", "b1", "b2"], ["b3"], ["c1"]])
        let reset = BurstEditor.reset(BurstEditor.apply(bursts, edits: edits)[0], edits: edits)
        XCTAssertTrue(reset.breakBefore.contains(id("b3")), "b3 is in another burst now")
        XCTAssertFalse(reset.joinBefore.contains(id("b1")))
    }

    func testEditsSurviveRegroupingWhereTheyNoLongerApply() {
        // b2 is joined, but automatic grouping now puts it in the middle of a burst: no effect.
        var edits = BurstEdits()
        edits.joinBefore.insert(id("b2"))
        XCTAssertEqual(names(BurstEditor.apply(bursts, edits: edits)), [["a1", "a2"], ["b1", "b2", "b3"], ["c1"]])
    }

    func testStorePersists() throws {
        let directory = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var edits = BurstEdits()
        edits.breakBefore.insert(id("x"))
        CullBurstEditStore(directory: directory).save(edits)
        XCTAssertEqual(CullBurstEditStore(directory: directory).edits, edits)
    }

    // MARK: Undo

    func testUndoRedo() {
        var stack = CullUndoStack<Int>()
        XCTAssertFalse(stack.canUndo)
        stack.record(1)
        stack.record(2)
        XCTAssertEqual(stack.undo(), 2)
        XCTAssertTrue(stack.canRedo)
        XCTAssertEqual(stack.redo(), 2)
        XCTAssertEqual(stack.undo(), 2)
        stack.record(3)
        XCTAssertFalse(stack.canRedo, "a new change clears redo")
        XCTAssertEqual(stack.undo(), 3)
        XCTAssertEqual(stack.undo(), 1)
        XCTAssertNil(stack.undo())
    }

    func testUndoLimit() {
        var stack = CullUndoStack<Int>()
        stack.limit = 3
        for value in 1...5 { stack.record(value) }
        XCTAssertEqual(stack.undoEntries, [3, 4, 5])
    }

    func testDecisionEditLabels() {
        let one = CullEdit.decisions(before: [id("a"): .undecided], after: [id("a"): .keep])
        XCTAssertEqual(one.label, "Decision")
        XCTAssertEqual(CullEdit.bursts(before: BurstEdits(), after: BurstEdits()).label, "Burst change")
    }
}
