import XCTest
@testable import CameraTransfer

/// The "i" explanations of the photo editor and the "Favorite the New Photo" choice on its Save sheet.
final class EditHelpAndFavoriteTests: XCTestCase {

    // MARK: Help topics

    func testEveryTopicHasShortPlainText() {
        for topic in EditHelpTopic.allCases {
            XCTAssertFalse(topic.title.trimmingCharacters(in: .whitespaces).isEmpty, "\(topic) has no title")
            XCTAssertFalse(topic.body.trimmingCharacters(in: .whitespaces).isEmpty, "\(topic) has no text")
            XCTAssertLessThan(topic.body.count, 450, "\(topic) is too long for a popover")
            XCTAssertFalse(topic.body.contains("  "), "\(topic) has a double space")
            let lower = (topic.title + " " + topic.body).lowercased()
            for token in ["http", "www.", ".com", "://"] {
                XCTAssertFalse(lower.contains(token), "\(topic) contains \(token)")
            }
        }
    }

    func testEveryToolSectionHasATopic() {
        let topics = Set(PhotoEditSection.allCases.map(EditHelpTopic.section))
        XCTAssertEqual(topics.count, PhotoEditSection.allCases.count, "each section has its own explanation")
        XCTAssertEqual(EditHelpTopic.section(.local), .masks)
    }

    func testBitDepthTopicFollowsTheFormat() {
        XCTAssertEqual(EditHelpTopic.deepColor(.heic), .tenBit)
        XCTAssertEqual(EditHelpTopic.deepColor(.png), .sixteenBit)
        XCTAssertEqual(EditHelpTopic.deepColor(.tiff), .sixteenBit)
        XCTAssertNil(EditHelpTopic.deepColor(.jpeg), "JPEG has no bit-depth switch")
        // Every format with a switch has an explanation, and the titles match the switch.
        for format in PhotoEditExportOptions.Format.allCases {
            XCTAssertEqual(format.deepColorTitle, EditHelpTopic.deepColor(format)?.title)
        }
    }

    func testTenBitTextSaysWhatItDoesAndWhenToUseIt() {
        let text = EditHelpTopic.tenBit.body
        for phrase in ["256", "1,024", "banding", "RAW", "JPEG", "larger", "older apps"] {
            XCTAssertTrue(text.contains(phrase), "10-bit text lacks \(phrase)")
        }
        let sixteen = EditHelpTopic.sixteenBit.body
        for phrase in ["65,536", "desktop editor", "print lab", "very large", "10-bit HEIC is enough"] {
            XCTAssertTrue(sixteen.contains(phrase), "16-bit text lacks \(phrase)")
        }
    }

    func testSaveDestinationTextMatchesWhatSavingDoes() {
        let text = EditHelpTopic.saveDestination.body
        XCTAssertTrue(text.contains("Revert"), "Save to Original can be reverted in Photos")
        XCTAssertTrue(text.contains("original is not touched"))
    }

    // MARK: Favorite the new photo

    private func defaults() -> UserDefaults {
        let name = "EditHelpAndFavoriteTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testFavoriteIsOfferedOnlyForANewPhoto() {
        XCTAssertTrue(PhotoEditFavoriteOnSave.offered(savingNewPhoto: true))
        XCTAssertFalse(PhotoEditFavoriteOnSave.offered(savingNewPhoto: false), "not for Save to Original or Files")
        XCTAssertTrue(PhotoEditFavoriteOnSave.marksFavorite(savingNewPhoto: true, isOn: true))
        XCTAssertFalse(PhotoEditFavoriteOnSave.marksFavorite(savingNewPhoto: true, isOn: false))
        XCTAssertFalse(PhotoEditFavoriteOnSave.marksFavorite(savingNewPhoto: false, isOn: true))
    }

    func testFavoriteChoiceIsRememberedAndOffAtFirst() {
        let d = defaults()
        XCTAssertFalse(PhotoEditFavoriteOnSave.load(d), "off until chosen")
        PhotoEditFavoriteOnSave.save(true, d)
        XCTAssertTrue(PhotoEditFavoriteOnSave.load(d))
        XCTAssertTrue(d.bool(forKey: "photoEditFavoriteNewPhoto"), "the Save sheet's AppStorage key")
        PhotoEditFavoriteOnSave.save(false, d)
        XCTAssertFalse(PhotoEditFavoriteOnSave.load(d))
    }

    func testCreationEntryCarriesFavoriteOnlyWhenAsked() {
        let item = PhotoExporter.ExportItem(primary: URL(fileURLWithPath: "/tmp/Sample-Edited.heic"), kind: .photo, alternateRAW: nil)
        XCTAssertTrue(PhotoExporter.entry(for: item, camera: nil, favorite: true).favorite)
        XCTAssertFalse(PhotoExporter.entry(for: item, camera: nil, favorite: false).favorite)
        XCTAssertFalse(PhotoExporter.entry(for: item, camera: nil).favorite, "imports and other adds are not favorites")
    }

    func testFavoriteIsSetInTheSameChangeThatAddsThePhoto() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer", isDirectory: true)
        let exporter = try String(contentsOf: app.appendingPathComponent("Core/PhotoExporter.swift"), encoding: .utf8)
        XCTAssertTrue(exporter.contains("if entry.favorite { request.isFavorite = true }"),
                      "set on the creation request, so no second Photos change or permission is needed")
    }
}
