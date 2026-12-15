import XCTest
import Photos
@testable import CameraTransfer

/// The photo editor's real save paths (PhotoEditSaver) against the simulator's Photos library
/// (qa-deep workflow only): Save as New Photo, Save to Original, Revert to Original. After each, the
/// original resource's bytes are the same, nothing was deleted, and only Save as New adds an item.
final class QAPhotoEditorE2ETests: XCTestCase {
    override func setUp() async throws {
        try QA.requireDeep()
        try XCTSkipUnless(QALibrary.authorized, "Photos access was not granted to the test host")
        PhotoAccess.setMode(.fullLibrary)
        executionTimeAllowance = 900
    }

    private func document() -> PhotoEditDocument {
        var doc = PhotoEditDocument()
        doc.groups[0][.exposure] = 0.6
        return doc
    }

    private func asset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    func testSaveAsNewSaveToOriginalAndRevertKeepTheOriginalBytes() async throws {
        _ = try await QALibrary.seedIfNeeded()
        let ids = Array(QALibrary.imageIDs(favourite: false).dropFirst(900).prefix(2))
        XCTAssertEqual(ids.count, 2)
        let countBefore = QALibrary.count()
        let namesBefore = QALibrary.primaryNames()

        // Save as New Photo
        let id = ids[0]
        let hashBefore = await QALibrary.resourceHash(try XCTUnwrap(asset(id)), original: true)
        XCTAssertNotNil(hashBefore)
        let original = try await PhotoEditOriginal.open(.photosAsset(localIdentifier: id))
        let options = PhotoEditRenderOptions(fullSize: original.fullSize)
        var export = PhotoEditExportOptions()
        export.format = .jpeg
        let result = try await PhotoEditSaver.saveAsNewPhoto(document(), original: original, renderOptions: options, export: export)
        XCTAssertEqual(result.failures, [], "Save as New: Photos took the file")
        XCTAssertGreaterThanOrEqual(result.confirmed, 1, "Save as New: read back from Photos")
        XCTAssertEqual(QALibrary.count(), countBefore + 1, "Save as New adds exactly one item")
        let hashAfterNew = await QALibrary.resourceHash(try XCTUnwrap(asset(id)), original: true)
        XCTAssertEqual(hashAfterNew, hashBefore, "Save as New leaves the source item's original unchanged")

        // Save to Original, then Revert
        let id2 = ids[1]
        let before2 = await QALibrary.resourceHash(try XCTUnwrap(asset(id2)), original: true)
        let original2 = try await PhotoEditOriginal.open(.photosAsset(localIdentifier: id2))
        XCTAssertEqual(PhotoEditSaver.targetAsset(for: original2), id2, "the editor links the item it opened")
        try await PhotoEditSaver.saveToOriginal(document(), original: original2,
                                                renderOptions: PhotoEditRenderOptions(fullSize: original2.fullSize))
        let edited = try XCTUnwrap(asset(id2))
        XCTAssertTrue(edited.hasAdjustments, "Save to Original makes an edit in Photos")
        let afterSave = await QALibrary.resourceHash(edited, original: true)
        XCTAssertEqual(afterSave, before2, "Save to Original leaves the original resource unchanged")
        let current = await QALibrary.resourceHash(edited, original: false)
        XCTAssertNotEqual(current, before2, "the current version differs from the original")
        XCTAssertEqual(QALibrary.count(), countBefore + 1, "Save to Original adds no item")

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for: edited).revertAssetContentToOriginal()
        }
        let reverted = try XCTUnwrap(asset(id2))
        XCTAssertFalse(reverted.hasAdjustments, "Revert removes the edit")
        let afterRevert = await QALibrary.resourceHash(reverted, original: true)
        XCTAssertEqual(afterRevert, before2, "the original after Revert")

        let namesAfter = QALibrary.primaryNames()
        let lost = namesBefore.filter { (namesAfter[$0.key] ?? 0) < $0.value }.map(\.key)
        XCTAssertEqual(lost, [], "nothing was deleted")
        QA.emit("photos", "photoEditorSaves", [("assetsBefore", countBefore), ("assetsAfter", QALibrary.count()), ("lost", lost.count),
                                               ("newConfirmed", result.confirmed),
                                               ("originalsUnchanged", (hashAfterNew == hashBefore && afterSave == before2 && afterRevert == before2) ? "yes" : "no")])
    }
}
