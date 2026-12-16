import XCTest
@testable import CameraTransfer

final class ImportRecentWordingTests: XCTestCase {
    func testAStoppedImportSaysToReconnectAndHowManyAreLeft() {
        XCTAssertEqual(ImportRecentWording.nextStep(remaining: 111, notImported: 3, needsPerson: true),
                       "Reconnect the card, then tap here to import the other 111.")
        XCTAssertEqual(ImportRecentWording.nextStep(remaining: 1, notImported: 0, needsPerson: true),
                       "Reconnect the card, then tap here to import the last 1.")
    }

    func testItemsThatDidNotImportPointToTheReport() {
        XCTAssertEqual(ImportRecentWording.nextStep(remaining: 0, notImported: 1, needsPerson: true), "1 item didn\u{2019}t import. Tap to see why.")
        XCTAssertEqual(ImportRecentWording.nextStep(remaining: 0, notImported: 3, needsPerson: true), "3 items didn\u{2019}t import. Tap to see why.")
    }

    func testADoneImportSaysNothing() {
        XCTAssertNil(ImportRecentWording.nextStep(remaining: 0, notImported: 0, needsPerson: false))
        XCTAssertNil(ImportRecentWording.nextStep(remaining: 5, notImported: 0, needsPerson: false))
    }
}
