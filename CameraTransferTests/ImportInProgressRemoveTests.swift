import XCTest
@testable import CameraTransfer

final class ImportInProgressRemoveTests: XCTestCase {
    func testAnUnfinishedImportCanBeRemovedWhenNothingRuns() {
        XCTAssertEqual(ImportInProgressWording.removable(rowID: "a", unfinishedIDs: ["a", "b"], runningID: nil, importing: false), "a")
    }

    func testNothingIsRemovableWhileAnImportRuns() {
        XCTAssertNil(ImportInProgressWording.removable(rowID: "b", unfinishedIDs: ["a", "b"], runningID: "a", importing: true))
        XCTAssertNil(ImportInProgressWording.removable(rowID: "a", unfinishedIDs: ["a", "b"], runningID: "a", importing: true))
    }

    func testAWaitingImportIsNotAnUnfinishedOne() {
        XCTAssertNil(ImportInProgressWording.removable(rowID: "queued", unfinishedIDs: ["a"], runningID: nil, importing: false))
    }

    func testTheWordingAsksBeforeRemoving() {
        XCTAssertEqual(ImportInProgressWording.removeTitle, "Remove From List\u{2026}")
        XCTAssertEqual(ImportInProgressWording.removeQuestion, "Remove this unfinished import?")
    }
}
