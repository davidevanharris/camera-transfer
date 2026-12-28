import XCTest
import Photos
@testable import CameraTransfer

final class ImportScanTests: XCTestCase {
    private func item(_ name: String, kind: ImportMediaKind = .photo) -> ImportItem {
        ImportItem(id: "DCIM/100TEST/" + name, filename: name, relativePath: "DCIM/100TEST/" + name, kind: kind, size: 1000)
    }

    func testStatusFromReason() {
        XCTAssertEqual(ImportScanStatus(reason: nil, pending: true), .checking)
        XCTAssertEqual(ImportScanStatus(reason: nil, pending: false), .new)
        XCTAssertEqual(ImportScanStatus(reason: .inPhotosLibrary, pending: true), .inLibrary, "a known reason wins over pending")
        for reason: ImportedReason in [.importedByImporter, .legacyCardImport, .addedByApp, .deletedByUser] {
            XCTAssertEqual(ImportScanStatus(reason: reason, pending: false), .importedByApp)
        }
    }

    func testCountsAndSummary() {
        let items = (0..<6).map { item("IMG_000\($0).JPG") }
        let statuses: [ImportScanStatus] = [.new, .new, .inLibrary, .importedByApp, .checking, .new]
        var byID: [String: ImportScanStatus] = [:]
        for (item, status) in zip(items, statuses) { byID[item.id] = status }
        let counts = ImportScanCounts.count(items) { byID[$0.id] ?? .checking }
        XCTAssertEqual(counts, ImportScanCounts(found: 6, new: 3, inLibrary: 1, importedByApp: 1, checking: 1))
        XCTAssertEqual(counts.summary, "6 found · 3 new · 1 already in Photos · 1 imported before · 1 checking")
        XCTAssertEqual(ImportScanCounts().summary, "0 found")
    }

    func testAccumulatorKeepsFirstCopyAndReportsOnlyNewItems() {
        var accumulator = ImportScanAccumulator(existing: [item("A.JPG")])
        let first = accumulator.add([item("A.JPG"), item("B.JPG")])
        XCTAssertEqual(first.map(\.filename), ["B.JPG"])
        let second = accumulator.add([item("B.JPG"), item("C.JPG"), item("C.JPG")])
        XCTAssertEqual(second.map(\.filename), ["C.JPG"])
        XCTAssertEqual(accumulator.items.map(\.filename), ["A.JPG", "B.JPG", "C.JPG"])
        XCTAssertTrue(accumulator.contains("DCIM/100TEST/C.JPG"))
    }

    func testDefaultStreamingHandsOverTheWholeList() async throws {
        let items = [item("A.JPG"), item("B.ARW", kind: .raw)]
        let source = InMemoryImportSource(items: items, files: [:])
        var batches: [[ImportItem]] = []
        let listed = try await source.listItems(progress: { _ in }, found: { batches.append($0) })
        XCTAssertEqual(listed, items)
        XCTAssertEqual(batches.flatMap { $0 }, items, "every item is delivered through found")
    }

    @MainActor
    func testImporterAddsScannedBatchesWithoutDuplicates() {
        let model = ImporterModel()
        model.addScanned([item("B.JPG"), item("A.JPG")])
        model.addScanned([item("A.JPG"), item("C.JPG")])
        // Found files are applied in spaced passes (at most every half second); the last pass ends it.
        model.flushScanned()
        XCTAssertEqual(Set(model.items.map(\.filename)), ["A.JPG", "B.JPG", "C.JPG"])
        XCTAssertEqual(model.items.count, 3)
        XCTAssertEqual(model.scanCounts.found, 3)
    }

    func testAlbumAvailability() {
        XCTAssertEqual(PhotoAccess.albumAvailability(mode: .fullLibrary, status: .authorized), .available)
        XCTAssertEqual(PhotoAccess.albumAvailability(mode: .addOnly, status: .authorized), .needsFullLibraryMode,
                       "iOS already granted Full Access: offer the switch, never switch silently")
        XCTAssertEqual(PhotoAccess.albumAvailability(mode: .addOnly, status: .notDetermined), .needsPermission)
        XCTAssertEqual(PhotoAccess.albumAvailability(mode: .fullLibrary, status: .notDetermined), .needsPermission)
        XCTAssertEqual(PhotoAccess.albumAvailability(mode: .addOnly, status: .limited), .limitedByIOS)
        XCTAssertEqual(PhotoAccess.albumAvailability(mode: .fullLibrary, status: .denied), .deniedByIOS)
        XCTAssertEqual(PhotoAccess.albumAvailability(mode: .fullLibrary, status: .restricted), .deniedByIOS)
    }

    func testDestinationLine() {
        XCTAssertEqual(ImportDestinationSummary.line(kind: .photos, albumInEffect: true, albumTitle: "Trip", keepCopy: false),
                       "Photos library, album \u{201C}Trip\u{201D}")
        XCTAssertEqual(ImportDestinationSummary.line(kind: .photos, albumInEffect: false, albumTitle: "Trip", keepCopy: true),
                       "Photos library (no album), plus a copy in Files")
        XCTAssertTrue(ImportDestinationSummary.line(kind: .appFolder, albumInEffect: true, albumTitle: "x", keepCopy: false).hasPrefix("Files"))
    }

    func testDestinationLineNeverClaimsAnAlbumWithoutFullLibrary() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "destination-\(UUID().uuidString)"))
        defaults.set(true, forKey: SettingsKey.importAlbumEnabled)
        defaults.set(PhotoAccessMode.addOnly.rawValue, forKey: SettingsKey.photoAccessMode)
        XCTAssertEqual(ImportDestinationSummary.current(ImportOptions(), defaults: defaults), "Photos library (no album)")
    }

    func testRestoredTab() {
        XCTAssertEqual(AppTab.restored(from: "cull"), .cull)
        XCTAssertEqual(AppTab.restored(from: "library"), .onDevice, "the Library tab's stored value carries over")
        XCTAssertEqual(AppTab.restored(from: "cameras"), .importer, "Cameras is part of Import now")
        XCTAssertEqual(AppTab.restored(from: "settings"), .home, "the retired Settings tab falls back to Home")
        XCTAssertEqual(AppTab.restored(from: nil), .home, "a first launch opens Home")
        XCTAssertEqual(AppTab.allCases.count, 5)
        XCTAssertEqual(AppTab.onDeviceTitle(device: "iPad"), "In This App")
        XCTAssertEqual(AppTab.onDeviceTitle(device: "iPhone"), "In This App")
        XCTAssertEqual(ImportRoute(stored: ImportRoute.camera(.ricoh).stored), .camera(.ricoh))
        XCTAssertEqual(ImportRoute(stored: ImportRoute.source("ic:abc").stored), .source("ic:abc"))
        XCTAssertNil(ImportRoute(stored: "nonsense"))
        for tab in AppTab.allCases {
            XCTAssertEqual(AppTab.restored(from: tab.rawValue), tab)
        }
    }
}
