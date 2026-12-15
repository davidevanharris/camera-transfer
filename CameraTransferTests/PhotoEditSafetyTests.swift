import XCTest
@testable import CameraTransfer

/// The safety promises about Photos stay true of the photo editor: the only edit written onto a
/// Photos item is "Save to Original in Photos", the safety pages say so, and an edit made in Photos
/// or another app is never replaced without asking.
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
        XCTAssertTrue(sheet.contains("PhotoEditSaveWording.replaceOtherEditTitle"))
        XCTAssertTrue(sheet.contains("saveToOriginal(replacingOtherEdit: true)"))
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
        XCTAssertEqual(Set(found), ["PhotoEditSaver.swift"])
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

        let changes = PrivacyOfflinePage.changes
        let edited = try XCTUnwrap(changes.first { $0.kind == "Edited versions in Photos" })
        XCTAssertTrue(edited.text.contains("Save to Original in Photos"))
        XCTAssertTrue(edited.text.contains("keeps the original"))
        XCTAssertTrue(edited.text.contains("only after you confirm"))
        let originals = try XCTUnwrap(changes.first { $0.kind == "Original image files" })
        XCTAssertFalse(originals.text.contains("Never edited"))
    }
}
