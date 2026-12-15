import XCTest
@testable import CameraTransfer

final class LibraryToolsEntryTests: XCTestCase {
    func testTheEntryUsesTheSettingsName() {
        XCTAssertEqual(LibraryToolsEntry.title, "Library Tools")
        XCTAssertLessThan(LibraryToolsEntry.title.count, 15, "titles stay under 15 characters")
    }

    func testAddOnlyHintNamesFullLibraryOffline() {
        let hint = LibraryToolsEntry.accessibilityHint(hasFullLibrary: false)
        XCTAssertTrue(hint.contains("Full library (offline)"))
        XCTAssertFalse(LibraryToolsEntry.accessibilityHint(hasFullLibrary: true).contains("Full library (offline)"))
    }
}
