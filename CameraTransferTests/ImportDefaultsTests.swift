import XCTest
@testable import CameraTransfer

/// Round three, item N: Settings › Import Defaults sets what a new card starts with; deleting originals
/// is never a default; a dimmed Include Videos says why.
final class ImportDefaultsTests: XCTestCase {
    private func suite() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: "ImportDefaultsTests-\(UUID().uuidString)"))
    }

    func testStoreNeverKeepsDeletingOrTheShareSheet() throws {
        let store = ImportDefaultsStore(defaults: try suite())
        XCTAssertNil(store.load(), "nothing set: new cards behave as before")
        var options = ImportOptions()
        options.what = .jpegOnly
        options.deleteAfterImport = true
        options.rememberDelete = true
        options.destination = .share
        store.save(ImportDefaults(options: options, newOnly: false))
        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.options.what, .jpegOnly)
        XCTAssertFalse(loaded.newOnly)
        XCTAssertFalse(loaded.options.deleteAfterImport, "deleting originals is never a default")
        XCTAssertFalse(loaded.options.rememberDelete)
        XCTAssertEqual(loaded.options.destination, .photos, "the Share Sheet is a one-off choice")
    }

    func testCurrentFallsBackToTheOptionsInEffect() throws {
        let store = ImportDefaultsStore(defaults: try suite())
        var options = ImportOptions()
        options.destination = .appFolder
        options.deleteAfterImport = true
        let current = store.current(fallback: options, newOnly: true)
        XCTAssertEqual(current.options.destination, .appFolder)
        XCTAssertFalse(current.options.deleteAfterImport)
    }

    func testVideosFootnoteSaysWhyVideosAreOff() {
        var options = ImportOptions()
        XCTAssertNil(ImportOptionsWording.videosFootnote(options))
        options.what = .jpegOnly
        XCTAssertEqual(ImportOptionsWording.videosFootnote(options),
                       "JPEG Only imports no videos. Choose Together or As Separate Photos to include them.")
        options.what = .rawOnly
        XCTAssertTrue(ImportOptionsWording.videosFootnote(options)?.hasPrefix("RAW Only imports no videos.") == true)
        options.what = .photosOnly
        XCTAssertNil(ImportOptionsWording.videosFootnote(options), "videos turned off by hand can be turned on again")
    }

    @MainActor
    func testANewCardStartsWithTheDefaults() throws {
        let saved = ImportOptions.load()
        defer { saved.save() }
        let model = ImporterModel()
        let defaultsStore = ImportDefaultsStore(defaults: try suite())
        var chosen = ImportOptions()
        chosen.what = .jpegOnly
        chosen.destination = .appFolder
        defaultsStore.save(ImportDefaults(options: chosen, newOnly: false))
        model.applyRememberedChoices(store: ImportChoicesStore(defaults: try suite()), defaults: defaultsStore)
        XCTAssertEqual(model.options.what, .jpegOnly)
        XCTAssertEqual(model.options.destination, .appFolder)
        XCTAssertFalse(model.filter.notYetImported)
        XCTAssertNil(model.rememberedChoices, "the sheet still says Default")
    }
}
