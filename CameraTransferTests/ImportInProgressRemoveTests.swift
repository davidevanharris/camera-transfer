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

    func testTheRemoveMessageCountsItemsInTheRightNumber() {
        func message(units: Int, done: Int) -> String {
            let ids = (0..<units).map { "IMG_\($0).JPG" }
            let header = ImportSessionState.Header(sessionID: "s", sourceID: "card", sourceName: "SAMPLE_CARD", options: ImportOptions(),
                                                   units: ids.map { [$0] }, unitNames: ids, startedAt: Date())
            var state = ImportSessionState(header: header)
            for id in ids.prefix(done) { state.apply(.init(unitID: id, status: .done(assetIdentifier: nil))) }
            return ImportSessionWording.discardMessage(state)
        }
        XCTAssertTrue(message(units: 3, done: 2).contains("(1 item still to do)"))
        XCTAssertTrue(message(units: 3, done: 0).contains("(3 items still to do)"))
        XCTAssertFalse(message(units: 3, done: 2).contains("1 items"))
        XCTAssertTrue(message(units: 1200, done: 0).contains("items still to do)"))
        XCTAssertFalse(message(units: 3, done: 3).contains("still to do"))
        XCTAssertTrue(message(units: 3, done: 1).contains("stay on SAMPLE_CARD"))
    }
}
