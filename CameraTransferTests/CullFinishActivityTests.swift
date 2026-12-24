import XCTest
@testable import CameraTransfer

/// The Finish sheet's Apply and Delete buttons wait while an action or an Undo of Apply runs.
final class CullFinishActivityTests: XCTestCase {
    func testActionsWaitWhileUndoRuns() {
        XCTAssertTrue(CullFinishActivity.actionsDisabled(busy: false, undoing: true))
    }

    func testActionsWaitWhileAnActionRuns() {
        XCTAssertTrue(CullFinishActivity.actionsDisabled(busy: true, undoing: false))
    }

    func testActionsAreAvailableWhenNothingRuns() {
        XCTAssertFalse(CullFinishActivity.actionsDisabled(busy: false, undoing: false))
    }

    func testProgressWordingIsShort() {
        XCTAssertEqual(CullFinishUndoWording.inProgress, "Undoing Apply in Photos\u{2026}")
    }
}
