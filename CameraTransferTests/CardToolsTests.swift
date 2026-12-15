import XCTest
@testable import CameraTransfer

final class CardToolsTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cardtools-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("DCIM/100TEST"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testListsEveryFileIncludingSidecarsButNotHiddenOnes() throws {
        for name in ["DCIM/100TEST/P1.JPG", "DCIM/100TEST/P1.ORF", "DCIM/100TEST/C1.XMP", "MISC/SETTINGS.BIN", ".Trashes"] {
            let url = directory.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1, 2, 3]).write(to: url)
        }
        let files = CardFileLister.allFiles(root: directory)
        // Paths start at DCIM, as the importer's do.
        XCTAssertEqual(files.map(\.relativePath), ["DCIM/100TEST/C1.XMP", "DCIM/100TEST/P1.JPG", "DCIM/100TEST/P1.ORF", "MISC/SETTINGS.BIN"])
        XCTAssertEqual(CardFileLister.url(for: files[0], root: directory)?.lastPathComponent, "C1.XMP")

        let item = ImportItem(id: "DCIM/100TEST/P1.JPG", filename: "P1.JPG", relativePath: "DCIM/100TEST/P1.JPG", kind: .photo, size: 3,
                              captureDate: Date(timeIntervalSince1970: 1000))
        let merged = CardFileLister.merge(files, with: [item])
        XCTAssertEqual(merged.first { $0.filename == "P1.JPG" }?.captureDate, Date(timeIntervalSince1970: 1000))
    }

    func testSafeToFormatWordingNeverClaimsMoreThanWasChecked() {
        let a = CardFileEntry(id: "a", relativePath: "100/A.JPG", filename: "A.JPG", size: 10)
        let b = CardFileEntry(id: "b", relativePath: "100/B.XMP", filename: "B.XMP", size: 5)
        let verified = CopyEvidence(location: .photosLibrary, strength: .photosImportConfirmed, detail: "x")
        let safe = SafeToFormatReport(verdict: .safe,
                                      files: [SafeToFormatFileStatus(file: a, evidence: [verified], isVerified: true, verifiedLocations: [.photosLibrary])],
                                      ignored: [], hashFailures: [], checkedAt: Date())
        XCTAssertEqual(SafeToFormatWording.headline(safe, coversWholeCard: true), "All \(safe.totalFiles) originals have a verified copy")
        XCTAssertFalse(SafeToFormatWording.headline(safe, coversWholeCard: true).lowercased().contains("safe to format"),
                       "never an unconditional safe to format")
        XCTAssertEqual(SafeToFormatWording.headline(safe, coversWholeCard: false), "Every listed photo and video has a verified copy",
                       "a card read directly lists only media, so it is never called safe to format")
        XCTAssertTrue(SafeToFormatWording.explanation(safe, coversWholeCard: false).contains("Not checked"))

        let notSafe = SafeToFormatReport(verdict: .notSafe,
                                         files: [SafeToFormatFileStatus(file: a, evidence: [verified], isVerified: true, verifiedLocations: [.photosLibrary]),
                                                 SafeToFormatFileStatus(file: b, evidence: [], isVerified: false, verifiedLocations: [])],
                                         ignored: [], hashFailures: [], checkedAt: Date())
        XCTAssertEqual(SafeToFormatWording.headline(notSafe, coversWholeCard: true), "Keep this card for now: 1 without a verified copy")
        XCTAssertTrue(SafeToFormatWording.explanation(notSafe, coversWholeCard: true).hasPrefix("1 file has no verified copy"))
        XCTAssertEqual(SafeToFormatWording.reason(notSafe.files[1]), "No copy found")
        let empty = SafeToFormatReport(verdict: .nothingChecked, files: [], ignored: [], hashFailures: [], checkedAt: Date())
        XCTAssertEqual(SafeToFormatWording.headline(empty, coversWholeCard: true), "Nothing was checked")
    }

    func testBackupFolderStoreRemembersOnceNewestFirst() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "cardtools-\(UUID().uuidString)"))
        let store = BackupFolderStore(defaults: defaults)
        let first = directory.appendingPathComponent("DCIM")
        let second = directory.appendingPathComponent("DCIM/100TEST")
        store.remember(first)
        store.remember(second)
        store.remember(first)
        XCTAssertEqual(store.folders().map(\.standardizedFileURL.path), [first, second].map(\.standardizedFileURL.path))
    }

    func testFirmwareSummaryLines() throws {
        let catalog = try XCTUnwrap(CameraCatalog.shared)
        let firmware = try XCTUnwrap(FirmwareCatalog.shared)
        guard let product = firmware.products.first(where: { $0.catalogModelId != nil && $0.status == .ok && $0.latestVersion != nil }),
              let modelID = product.catalogModelId, let latest = product.latestVersion else {
            throw XCTSkip("No checked firmware entry in the bundled data")
        }
        let unknown = FirmwareSummary.make(modelID: modelID, sighting: nil, catalog: catalog, firmware: firmware)
        XCTAssertTrue(unknown.line.hasPrefix("Latest firmware: \(latest)"))
        XCTAssertNil(unknown.advice)
        XCTAssertNotNil(unknown.officialURL)

        let same = FirmwareSighting(make: nil, model: nil, version: latest, seen: Date(), via: "a photo")
        let current = FirmwareSummary.make(modelID: modelID, sighting: same, catalog: catalog, firmware: firmware)
        XCTAssertEqual(current.line, "Firmware \(latest) \u{00B7} the latest the app knows of")

        let old = FirmwareSighting(make: nil, model: nil, version: "0.1", seen: Date(), via: "a photo")
        let outdated = FirmwareSummary.make(modelID: modelID, sighting: old, catalog: catalog, firmware: firmware)
        XCTAssertTrue(outdated.line.hasPrefix("Firmware 0.1 \u{00B7} update available: \(latest)"))
        XCTAssertEqual(outdated.advice?.state, .updateAvailable)
    }

    func testFirmwareSightingsKeepTheNewestPerCamera() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "firmware-\(UUID().uuidString)"))
        let store = FirmwareSightingStore(defaults: defaults)
        let catalog = try XCTUnwrap(CameraCatalog.shared)
        let (brand, model) = try XCTUnwrap(catalog.allModels.first { !$0.model.exifModels.isEmpty })
        let reported = ReportedFirmware(kind: .camera, make: brand.exifMakes.first, model: model.exifModels.first,
                                        version: try XCTUnwrap(FirmwareVersion.parse("1.2")), source: .exif)
        store.record(reported, catalog: catalog)
        XCTAssertEqual(store.sighting(forCatalogModelID: model.id)?.version, "1.2")
        XCTAssertEqual(store.sighting(forCatalogModelID: model.id)?.via, "a photo")
        let lens = ReportedFirmware(kind: .lens, make: nil, model: "Some lens", version: try XCTUnwrap(FirmwareVersion.parse("2.0")), source: .exif)
        store.record(lens, catalog: catalog)
        XCTAssertEqual(store.sighting(forCatalogModelID: model.id)?.version, "1.2", "lenses are not camera firmware")
    }

    func testSupportedCameraWordingListsWorkingRoutesFirst() throws {
        let catalog = try XCTUnwrap(CameraCatalog.shared)
        for (brand, model) in catalog.allModels {
            let routes = SupportedCameraWording.routes(brand: brand, model: model)
            if let firstOther = routes.firstIndex(where: { !$0.works }), let lastWorking = routes.lastIndex(where: \.works) {
                XCTAssertLessThan(lastWorking, firstOther, "\(model.name): working routes come first")
            }
            XCTAssertFalse(SupportedCameraWording.summary(brand: brand, model: model).isEmpty)
        }
    }

    func testCatalogFileTypesAreRecognised() {
        for name in ["G0010001.GPR", "IMGP0001.PEF", "B0000001.3FR", "B0000001.FFF", "SDIM0001.X3F"] {
            XCTAssertEqual(CardFileKind.classify(name), .raw, name)
            XCTAssertEqual(ImportMediaKind.classify(name), .raw, name)
        }
        for name in ["A001C001.CRM", "DSC_0001.NEV", "GS010001.360", "CAM_0001.OSV"] {
            XCTAssertEqual(CardFileKind.classify(name), .video, name)
        }
        XCTAssertEqual(CardFileKind.classify("P1000001.HSP"), .photo)
        for name in ["GL010001.LRV", "C0001M01.XML", "P1.XMP", "DJI_0001.SCR", "DJI_0001.XRF"] {
            XCTAssertEqual(CardFileKind.classify(name), .sidecar, name)
            XCTAssertNil(ImportMediaKind.classify(name), "\(name) is never imported")
        }
        XCTAssertEqual(CardFileKind.classify("MISC.TXT"), .other)
        // A GoPro RAW pairs with its JPEG like any other RAW.
        let jpeg = ImportItem(id: "a", filename: "G0010001.JPG", relativePath: "100GOPRO/G0010001.JPG", kind: .photo, size: 1)
        let raw = ImportItem(id: "b", filename: "G0010001.GPR", relativePath: "100GOPRO/G0010001.GPR", kind: .raw, size: 1)
        XCTAssertEqual(ImportPlanner.units(for: [jpeg, raw], options: ImportOptions()).map(\.items.count), [2])
    }
}
