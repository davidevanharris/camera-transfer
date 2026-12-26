import XCTest
@testable import CameraTransfer

/// Which file of a Photos item the editor opens (RAW or JPEG of a pair) and the line that says so.
final class PhotoEditPairChoiceTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "PhotoEditPairChoiceTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private let jpegMain: [(role: PhotoEditResourceRole, name: String)] = [(.main, "DSC_0001.JPG"), (.alternate, "DSC_0001.NEF")]

    func testPairIsFoundWithEitherFileAsMain() {
        let p = PhotoEditPairChoice.pair(jpegMain)
        XCTAssertEqual(p, PhotoEditPair(mainIsRAW: false, mainName: "DSC_0001.JPG", alternateName: "DSC_0001.NEF"))
        XCTAssertEqual(p?.mainFile, .processed)
        XCTAssertEqual(p?.processedKind, "JPEG")
        let rawMain = PhotoEditPairChoice.pair([(.main, "P1000001.RW2"), (.alternate, "P1000001.HEIF"), (.other, "Adjustments.plist")])
        XCTAssertEqual(rawMain?.mainIsRAW, true)
        XCTAssertEqual(rawMain?.mainFile, .raw)
        XCTAssertEqual(rawMain?.processedKind, "HEIF")
    }

    func testNotAPair() {
        XCTAssertNil(PhotoEditPairChoice.pair([(.main, "IMG_0001.HEIC")]), "a single photo")
        XCTAssertNil(PhotoEditPairChoice.pair([(.main, "A.ARW")]), "a RAW alone")
        XCTAssertNil(PhotoEditPairChoice.pair([(.main, "A.JPG"), (.alternate, "A.HEIC")]), "no RAW")
        XCTAssertNil(PhotoEditPairChoice.pair([(.main, "A.ARW"), (.alternate, "A.DNG")]), "two RAWs")
        XCTAssertNil(PhotoEditPairChoice.pair([(.main, "A.JPG"), (.alternate, "A.MOV")]), "not a photo")
        XCTAssertNil(PhotoEditPairChoice.pair([(.main, "A.JPG"), (.main, "B.JPG"), (.alternate, "A.ARW")]), "two mains")
        XCTAssertNil(PhotoEditPairChoice.pair([(.other, "FullSizeRender.jpg"), (.alternate, "A.ARW")]), "no main")
    }

    func testWhichFileOpens() {
        let pair = PhotoEditPairChoice.pair(jpegMain)
        // No choice made: the main file, as Photos hands it over.
        XCTAssertFalse(PhotoEditPairChoice.opensAlternate(pair: pair, preference: nil, hasAdjustments: false))
        XCTAssertTrue(PhotoEditPairChoice.opensAlternate(pair: pair, preference: .raw, hasAdjustments: false))
        XCTAssertFalse(PhotoEditPairChoice.opensAlternate(pair: pair, preference: .processed, hasAdjustments: false))
        // RAW as the main file: preferring the JPEG opens the alternate.
        let rawMain = PhotoEditPairChoice.pair([(.main, "A.CR3"), (.alternate, "A.JPG")])
        XCTAssertTrue(PhotoEditPairChoice.opensAlternate(pair: rawMain, preference: .processed, hasAdjustments: false))
        XCTAssertFalse(PhotoEditPairChoice.opensAlternate(pair: rawMain, preference: .raw, hasAdjustments: false))
        // An edit saved in Photos was made on the main file: no choice, the main file opens.
        XCTAssertFalse(PhotoEditPairChoice.choiceOffered(pair: pair, hasAdjustments: true))
        XCTAssertFalse(PhotoEditPairChoice.opensAlternate(pair: pair, preference: .raw, hasAdjustments: true))
        // Not a pair: never.
        XCTAssertFalse(PhotoEditPairChoice.choiceOffered(pair: nil, hasAdjustments: false))
        XCTAssertFalse(PhotoEditPairChoice.opensAlternate(pair: nil, preference: .raw, hasAdjustments: false))
    }

    func testPreferenceIsRemembered() {
        let d = defaults()
        XCTAssertNil(PhotoEditPairChoice.load(d), "no choice until the user makes one")
        PhotoEditPairChoice.save(.raw, d)
        XCTAssertEqual(PhotoEditPairChoice.load(d), .raw)
        PhotoEditPairChoice.save(.processed, d)
        XCTAssertEqual(PhotoEditPairChoice.load(d), .processed)
        d.set("nonsense", forKey: PhotoEditPairChoice.key)
        XCTAssertNil(PhotoEditPairChoice.load(d))
    }

    func testOpenedFileLine() {
        XCTAssertEqual(PhotoEditOpenedFile.line(fileName: "DSC_0001.NEF", otherAppEdit: false), "Editing the RAW")
        XCTAssertEqual(PhotoEditOpenedFile.line(fileName: "IMG_0001.JPG", otherAppEdit: false), "Editing the JPEG")
        XCTAssertEqual(PhotoEditOpenedFile.line(fileName: "IMG_0001.HEIC", otherAppEdit: false), "Editing the HEIF")
        XCTAssertEqual(PhotoEditOpenedFile.line(fileName: "FullSizeRender.jpg", otherAppEdit: true), "Editing the version edited in Photos (JPEG)")
        XCTAssertEqual(PhotoEditOpenedFile.line(fileName: "noextension", otherAppEdit: false), "Editing the photo")
        let pair = PhotoEditPair(mainIsRAW: false, mainName: "A.JPG", alternateName: "A.ARW")
        XCTAssertEqual(PhotoEditOpenedFile.switchTitle(to: .raw, pair: pair), "Edit RAW Instead")
        XCTAssertEqual(PhotoEditOpenedFile.switchTitle(to: .processed, pair: pair), "Edit JPEG Instead")
    }

    func testAlternateFileKeepsItsOwnEditAndCannotSaveToOriginal() {
        XCTAssertNotEqual(PhotoEditSourceID.photosAlternate(localIdentifier: "X").key, PhotoEditSourceID.photos(localIdentifier: "X").key)
        XCTAssertTrue(PhotoEditLinkCheck.Problem.pairAlternateFile.explanation.contains("Save as New Photo"))
    }

    func testTemporaryFileNameIsSafe() {
        XCTAssertEqual(PhotoEditPairFiles.fileName("DSC_0001.NEF"), "DSC_0001.NEF")
        XCTAssertEqual(PhotoEditPairFiles.fileName("../../evil.NEF"), "evil.NEF")
        XCTAssertEqual(PhotoEditPairFiles.fileName(""), "Photo.dng")
        XCTAssertTrue(PhotoEditPairFiles.folder.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    }
}
