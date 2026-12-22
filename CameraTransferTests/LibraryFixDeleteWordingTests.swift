import XCTest
@testable import CameraTransfer

/// Audit 6: the On iPhone delete message says which files are only in this app.
final class LibraryDeleteWordingTests: XCTestCase {
    func testOnlyHereFilesAreNamed() {
        let text = LibraryDeleteWording.message(total: 5, notInPhotos: 2, unknown: 0)
        XCTAssertTrue(text.contains("2 of them are not in Photos and are gone for good once Undo ends."), text)
        XCTAssertFalse(text.contains("in Photos stay"), text)
        XCTAssertEqual(LibraryDeleteWording.message(total: 1, notInPhotos: 1, unknown: 0),
                       "It is deleted from this app; you can undo for a few seconds. Nothing on the camera is deleted. It is not in Photos, so once Undo ends it is gone for good.")
    }

    func testUnknownAndAllInPhotos() {
        XCTAssertTrue(LibraryDeleteWording.message(total: 3, notInPhotos: 0, unknown: 3).hasSuffix("This app can\u{2019}t check whether they are in Photos."))
        XCTAssertTrue(LibraryDeleteWording.message(total: 3, notInPhotos: 0, unknown: 1).hasSuffix("whether 1 of them is in Photos."))
        XCTAssertTrue(LibraryDeleteWording.message(total: 3, notInPhotos: 0, unknown: 0).hasSuffix("Their copies in Photos stay."))
    }
}
