import XCTest
@testable import CameraTransfer

/// The safety promises about Photos stay true of the photo editor: the only edits written onto a
/// Photos item are "Save to Original in Photos" and a Live Photo's Change Key Photo, each only after a
/// confirmation, the safety pages say so, and an edit made in Photos or another app is never replaced
/// without asking (Change Key Photo refuses such items).
@MainActor
final class PhotoEditSafetyTests: XCTestCase {
    private var appDirectory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer", isDirectory: true)
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: appDirectory.appendingPathComponent(relativePath), encoding: .utf8)
    }

    // MARK: Existing edits

    func testExistingEditsAreClassified() {
        XCTAssertEqual(PhotoEditExistingEdit.classify(hasAdjustments: false, ownAdjustmentData: false), .none)
        XCTAssertEqual(PhotoEditExistingEdit.classify(hasAdjustments: true, ownAdjustmentData: true), .thisApp)
        XCTAssertEqual(PhotoEditExistingEdit.classify(hasAdjustments: true, ownAdjustmentData: false), .otherApp,
                       "an edit this app cannot read (Photos, another app) needs a confirmation")
    }

    func testReplacingAnotherEditIsExplained() {
        let message = PhotoEditSaveWording.replaceOtherEditMessage
        XCTAssertTrue(message.contains("replaces that edit"))
        XCTAssertTrue(message.contains("Photos still keeps the original"))
        XCTAssertTrue(message.contains("not to the earlier edit"))
        XCTAssertEqual(PhotoEditSaveError.otherEditWouldBeReplaced.errorDescription, message)
        XCTAssertTrue(PhotoEditSaveWording.originalDetail.contains("you are asked first"))
    }

    func testSaverAsksBeforeReplacingAnotherEdit() throws {
        let saver = try source("Core/Editor/Photo/PhotoEditSaver.swift")
        let check = try XCTUnwrap(saver.range(of: "if existing == .otherApp && !replacingOtherEdit"))
        let write = try XCTUnwrap(saver.range(of: "request.contentEditingOutput = output"))
        XCTAssertLessThan(check.lowerBound, write.lowerBound, "the check comes before Photos is changed")
        let sheet = try source("UI/Editor/Photo/PhotoEditorSheets.swift")
        XCTAssertTrue(sheet.contains("PhotoEditSaveWording.otherEditQuestion("))
        XCTAssertTrue(sheet.contains("saveToOriginal(replacingOtherEdit: true)"))
    }

    func testChangeKeyPhotoRefusesEditedItemsAndIsConfirmed() throws {
        let library = try source("Core/LivePhoto/LivePhotoLibrary.swift")
        let refusal = try XCTUnwrap(library.range(of: "guard !asset.hasAdjustments else { throw LibraryError.hasEdits }"))
        let output = try XCTUnwrap(library.range(of: "PHContentEditingOutput(contentEditingInput: input)"))
        let write = try XCTUnwrap(library.range(of: "PHAssetChangeRequest(for: asset).contentEditingOutput = output"))
        XCTAssertLessThan(refusal.lowerBound, output.lowerBound, "an item with edits is refused before any edit is made")
        XCTAssertLessThan(refusal.lowerBound, write.lowerBound, "the refusal comes before Photos is changed")

        let sheet = try source("UI/Editor/Photo/LivePhotoKeyPhotoSheet.swift")
        let dialog = try XCTUnwrap(sheet.range(of: ".confirmationDialog(\"Change the key photo?\""))
        let confirmButton = try XCTUnwrap(sheet.range(of: "Button(LivePhotoPlan.changeKeyTitle) { change() }"))
        XCTAssertLessThan(dialog.lowerBound, confirmButton.lowerBound, "the change is made from the dialog's button")
        XCTAssertEqual(sheet.components(separatedBy: "change()").count - 1, 2, "one call (the dialog's button) and the definition")
        XCTAssertTrue(sheet.contains("LivePhotoLibrary.changeKeyPhoto("))

        // Nothing else in the app calls it.
        var callers: [String] = []
        let enumerator = FileManager.default.enumerator(at: appDirectory, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            if text.contains("LivePhotoLibrary.changeKeyPhoto(") { callers.append(url.lastPathComponent) }
        }
        XCTAssertEqual(callers, ["LivePhotoKeyPhotoSheet.swift"])
    }

    // MARK: Where Photos items can be edited, and what the pages say

    func testOnlyTheEditorSavesEditsOntoPhotosItems() throws {
        var found: [String] = []
        let enumerator = FileManager.default.enumerator(at: appDirectory, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in text.components(separatedBy: "\n") {
                let code = line.components(separatedBy: "//").first ?? line
                if code.contains("PHContentEditingOutput(") || code.contains("contentEditingOutput =") {
                    found.append(url.lastPathComponent)
                }
            }
        }
        XCTAssertGreaterThan(try FileManager.default.contentsOfDirectory(atPath: appDirectory.path).count, 3)
        XCTAssertEqual(Set(found), ["PhotoEditSaver.swift", "LivePhotoLibrary.swift"])
    }

    func testSafetyPagesDescribeSaveToOriginal() throws {
        let page = try source("UI/PhotoSafetyView.swift")
        XCTAssertFalse(page.contains("never edits, crops or filters"), "no longer true: Save to Original in Photos")
        XCTAssertFalse(page.contains("No PHContentEditingOutput anywhere"))
        let confirmed = try XCTUnwrap(page.range(of: "Only when you confirm"))
        let row = try XCTUnwrap(page.range(of: "Save to Original in Photos"))
        let rowTitle = try XCTUnwrap(page.range(of: "Save an edit onto a photo in Photos"))
        XCTAssertLessThan(rowTitle.lowerBound, confirmed.lowerBound, "the row sits in the \u{201C}Only when you confirm\u{201D} section (header after its rows)")
        let never = try XCTUnwrap(page.range(of: "Text(\"Never\")"))
        XCTAssertGreaterThan(rowTitle.lowerBound, never.lowerBound, "not under \u{201C}Never\u{201D}")
        XCTAssertGreaterThan(row.lowerBound, never.lowerBound)
        XCTAssertTrue(page.contains("keeps the original; Revert in Photos removes the edit"))
        let keyRow = try XCTUnwrap(page.range(of: "title: \"Change a Live Photo\\u{2019}s key photo\""))
        XCTAssertGreaterThan(keyRow.lowerBound, never.lowerBound)
        XCTAssertLessThan(keyRow.lowerBound, confirmed.lowerBound, "Change Key Photo sits in \u{201C}Only when you confirm\u{201D}")
        XCTAssertTrue(page.contains("Photos keeps the original; Revert in Photos undoes it. A Live Photo that already has an edit is refused"))
        let makeRow = try XCTUnwrap(page.range(of: "title: \"Make a Live Photo from a burst\""))
        XCTAssertGreaterThan(makeRow.lowerBound, never.lowerBound)
        XCTAssertLessThan(makeRow.lowerBound, confirmed.lowerBound)
        XCTAssertTrue(page.contains("The burst\\u{2019}s photos are not changed."))

        let changes = PrivacyOfflinePage.changes
        let edited = try XCTUnwrap(changes.first { $0.kind == "Edited versions in Photos" })
        XCTAssertTrue(edited.text.contains("Save to Original in Photos"))
        XCTAssertTrue(edited.text.contains("keeps the original"))
        XCTAssertTrue(edited.text.contains("only after you confirm"))
        XCTAssertTrue(edited.text.contains("Change Key Photo"))
        XCTAssertTrue(edited.text.contains("refused for a photo that already has an edit"))
        let originals = try XCTUnwrap(changes.first { $0.kind == "Original image files" })
        XCTAssertFalse(originals.text.contains("Never edited"))
    }
}
