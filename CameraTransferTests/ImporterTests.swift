import XCTest
import Photos
@testable import CameraTransfer

/// Pure parts of the importer.
final class ImporterTests: XCTestCase {

    static let base = Date(timeIntervalSince1970: 1_760_000_000)  // 2025-10-09 08:53:20 UTC

    static func item(_ path: String, size: Int64 = 1000, capture: TimeInterval? = 0, modified: TimeInterval? = 0,
                     model: String? = nil) -> ImportItem {
        let name = (path as NSString).lastPathComponent
        return ImportItem(id: path, filename: name, relativePath: path,
                          kind: ImportMediaKind.classify(name) ?? .photo, size: size,
                          captureDate: capture.map { base.addingTimeInterval($0) },
                          modified: modified.map { base.addingTimeInterval($0) },
                          cameraModelName: model)
    }

    private func item(_ path: String, size: Int64 = 1000, capture: TimeInterval? = 0, modified: TimeInterval? = 0, model: String? = nil) -> ImportItem {
        ImporterTests.item(path, size: size, capture: capture, modified: modified, model: model)
    }

    // MARK: Classification and camera identity

    func testClassification() {
        XCTAssertEqual(ImportMediaKind.classify("P1.ORF"), .raw)
        XCTAssertEqual(ImportMediaKind.classify("P1.ORI"), .raw)
        XCTAssertEqual(ImportMediaKind.classify("R0001.DNG"), .raw)
        XCTAssertEqual(ImportMediaKind.classify("DSC1.ARW"), .raw)
        XCTAssertEqual(ImportMediaKind.classify("DSC1.HIF"), .photo)
        XCTAssertEqual(ImportMediaKind.classify("DJI_1.MP4"), .video)
        XCTAssertNil(ImportMediaKind.classify("DJI_1.LRF"))
        XCTAssertNil(ImportMediaKind.classify("notes.txt"))
    }

    func testCameraFromEXIF() {
        XCTAssertEqual(CameraModel.fromEXIF(make: "OM Digital Solutions", model: "OM-3"), .olympus)
        XCTAssertEqual(CameraModel.fromEXIF(make: "OM Digital Solutions", model: "OM-5"), .om5)
        XCTAssertEqual(CameraModel.fromEXIF(make: "RICOH IMAGING COMPANY, LTD.", model: "RICOH GR IV"), .ricoh)
        XCTAssertEqual(CameraModel.fromEXIF(make: "SONY", model: "ILCE-7CR"), .sony)
        XCTAssertEqual(CameraModel.fromEXIF(make: "DJI", model: "Osmo Action 6"), .djiAction6)
        XCTAssertNil(CameraModel.fromEXIF(make: "Canon", model: "Canon EOS R5"))
        XCTAssertNil(CameraModel.fromEXIF(make: nil, model: nil))
    }

    func testMetadataParsing() {
        let properties: [String: Any] = [
            "PixelWidth": 6000, "PixelHeight": 4000,
            "{TIFF}": ["Make": "SONY", "Model": "ILCE-7CR"],
            "{Exif}": ["ExposureTime": 0.004, "FNumber": 2.8, "ISOSpeedRatings": [200], "FocalLength": 35.0,
                       "LensModel": "FE 35mm F1.8", "DateTimeOriginal": "2026:12:01 10:20:30"],
            "{GPS}": ["Latitude": 37.0]
        ]
        let metadata = ImportMetadata.parse(properties)
        XCTAssertEqual(metadata.cameraModel, "ILCE-7CR")
        XCTAssertEqual(metadata.iso, 200)
        XCTAssertEqual(metadata.exposureText, "1/250 s")
        XCTAssertEqual(metadata.apertureText, "f/2.8")
        XCTAssertEqual(metadata.focalText, "35 mm")
        XCTAssertEqual(metadata.dimensionsText, "6000 x 4000")
        XCTAssertTrue(metadata.hasGPS)
        XCTAssertEqual(metadata.captureDate, CaptureTimeReader.parseEXIF("2026:12:01 10:20:30"))
        XCTAssertFalse(ImportMetadata.parse([:]).hasGPS)
    }

    // MARK: Content identity

    func testIdentityMatchesNameSizeAndCaptureSecond() {
        let a = item("DCIM/100OMSYS/P1010001.ORF").identity
        XCTAssertTrue(a.matches(item("dcim/other/p1010001.orf").identity), "path and case do not matter")
        XCTAssertTrue(a.matches(item("X/P1010001.ORF", capture: 0.9).identity))
        XCTAssertFalse(a.matches(item("X/P1010001.ORF", size: 1001).identity))
        XCTAssertFalse(a.matches(item("X/P1010002.ORF").identity))
        XCTAssertFalse(a.matches(item("X/P1010001.ORF", capture: 30).identity), "file numbers wrap: other shot")
        XCTAssertTrue(a.matches(item("DCIM/100OMSYS/P1010001.ORF", capture: 3600 * 9).identity), "same clock read in another time zone")
        XCTAssertFalse(a.matches(item("X/P1010001.ORF", capture: 3600 * 9).identity),
                       "a whole-hour shift in another folder: a wrapped file counter, not the same file (audit finding 2)")
        XCTAssertFalse(a.matches(item("DCIM/100OMSYS/P1010001.ORF", capture: 3600 * 9 + 40).identity))
    }

    func testIdentityFallsBackToPathSizeAndModificationDate() {
        let a = item("DCIM/100/DJI_0001.MP4", capture: nil, modified: 0).identity
        XCTAssertTrue(a.matches(item("DCIM/100/DJI_0001.MP4", capture: nil, modified: 1.5).identity), "FAT 2-second resolution")
        XCTAssertFalse(a.matches(item("DCIM/101/DJI_0001.MP4", capture: nil, modified: 0).identity), "fallback needs the same path")
        XCTAssertFalse(a.matches(item("DCIM/100/DJI_0001.MP4", capture: nil, modified: 100).identity))
        XCTAssertFalse(a.matches(item("DCIM/100/DJI_0001.MP4", capture: nil, modified: nil).identity))
    }

    func testTimesAgree() {
        XCTAssertTrue(ContentIdentity.timesAgree(100, 101))
        XCTAssertFalse(ContentIdentity.timesAgree(100, 103))
        XCTAssertTrue(ContentIdentity.timesAgree(0, 3600 * 14))
        XCTAssertFalse(ContentIdentity.timesAgree(0, 3600 * 15))
        XCTAssertTrue(ContentIdentity.timesAgree(0, 3599))
    }

    // MARK: Already-imported providers

    func testLedgerProvider() {
        let imported = item("DCIM/100/P1.JPG")
        let provider = LedgerProvider(identities: [imported.identity])
        XCTAssertEqual(provider.importedReason(for: item("OTHER/P1.JPG")), .importedByImporter, "recognized from another source")
        XCTAssertNil(provider.importedReason(for: item("DCIM/100/P1.JPG", size: 5)))
    }

    func testLegacyCardImportHistoryIsRecognised() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = item("DCIM/DJI_001/DJI_0001.MP4", size: 5_000, capture: nil, modified: 0)
        CardImportHistory(camera: .djiAction6, directory: directory).markImported([try XCTUnwrap(old.legacyCardKey)])
        let provider = LegacyCardImportProvider.loadAll(directory: directory)
        XCTAssertEqual(provider.importedReason(for: old), .legacyCardImport)
        XCTAssertNil(provider.importedReason(for: item("DCIM/DJI_001/DJI_0002.MP4", size: 5_000, capture: nil, modified: 0)))
    }

    private func link(_ name: String, capture: TimeInterval?, approximate: Bool = false, state: PhotoLinkState = .jpegOnly, raw: String? = nil) -> PhotoLink {
        PhotoLink(localIdentifier: UUID().uuidString, camera: .olympus, originalFilename: name,
                  captureTime: capture.map { CaptureTime(date: ImporterTests.base.addingTimeInterval($0), isApproximate: approximate) },
                  state: state, createdWithReadWrite: false, rawFilename: raw)
    }

    func testPhotoLinksFromWirelessAndRAWCatchUpAreRecognised() {
        let provider = PhotoLinkProvider(links: [
            link("P1010001.JPG", capture: 0),                                            // auto-transfer field JPEG
            link("P1010002.JPG", capture: 0, state: .paired, raw: "P1010002.ORF"),         // RAW catch-up pair
            link("P1010003.JPG", capture: 0, state: .deletedByUser),                       // user deleted the shot
            link("P1010004.JPG", capture: 0, approximate: true),                           // camera listing date
            link("P1010005.JPG", capture: nil)
        ])
        XCTAssertEqual(provider.importedReason(for: item("A/P1010001.JPG", capture: 1)), .addedByApp)
        XCTAssertNil(provider.importedReason(for: item("A/P1010001.JPG", capture: 86_400 * 30)), "same name, other shot")
        XCTAssertNil(provider.importedReason(for: item("A/P1010001.ORF", capture: 0)), "a field JPEG does not make its RAW imported")
        XCTAssertTrue(provider.hasFieldJPEG(item("A/P1010001.ORF", capture: 0)))
        XCTAssertFalse(provider.hasFieldJPEG(item("A/P1010001.JPG", capture: 0)))
        XCTAssertEqual(provider.importedReason(for: item("A/P1010002.ORF", capture: 0)), .addedByApp)
        XCTAssertEqual(provider.importedReason(for: item("A/P1010002.JPG", capture: 0)), .addedByApp)
        XCTAssertEqual(provider.importedReason(for: item("A/P1010003.ORF", capture: 0)), .deletedByUser)
        XCTAssertEqual(provider.importedReason(for: item("A/P1010004.JPG", capture: 3600)), .addedByApp, "approximate: same day")
        XCTAssertNil(provider.importedReason(for: item("A/P1010005.JPG", capture: 0)), "no capture time: never matched on name alone")
    }

    func testCheckerUsesFirstMatchingProvider() {
        let ledger = LedgerProvider(identities: [item("A/X.JPG").identity])
        let links = PhotoLinkProvider(links: [link("X.JPG", capture: 0)])
        let checker = ImportedChecker(providers: [ledger, links])
        XCTAssertEqual(checker.reason(for: item("A/X.JPG")), .importedByImporter)
        XCTAssertNil(ImportedChecker(providers: []).reason(for: item("A/X.JPG")))
    }

    func testLibraryIndexMatching() {
        let created = Int64(ImporterTests.base.timeIntervalSince1970) - 7200  // Photos' instant; camera clock is UTC+2
        let records = [
            LibraryAssetRecord(id: "1", filenames: ["P1.JPG", "P1.ORF"], created: created, width: 5184, height: 3888),
            LibraryAssetRecord(id: "2", filenames: ["DJI_1.MP4"], created: created, width: 3840, height: 2160)
        ]
        let provider = LibraryIndexProvider(records: records)
        var jpeg = item("A/P1.JPG")
        jpeg.pixelWidth = 3888
        jpeg.pixelHeight = 5184
        XCTAssertEqual(provider.importedReason(for: jpeg), .inPhotosLibrary, "rotated dimensions match")
        XCTAssertEqual(provider.importedReason(for: item("A/P1.ORF")), .inPhotosLibrary, "the RAW of a pair matches too")
        var other = item("A/P1.JPG")
        other.pixelWidth = 100
        other.pixelHeight = 100
        XCTAssertNil(provider.importedReason(for: other))
        XCTAssertNil(provider.importedReason(for: item("A/P1.JPG", capture: 500)))
        XCTAssertNil(provider.importedReason(for: item("A/P2.JPG")))
        XCTAssertEqual(provider.importedReason(for: item("A/DJI_1.MP4", capture: nil, modified: 0)), .inPhotosLibrary)
    }

    // MARK: Ordering, units and pairing

    func testUnitsPairJPEGWithRAWAndPreferORFOverORI() {
        let items = [item("D/P3.JPG", capture: 30), item("D/P1.ORF", capture: 10), item("D/P1.ORI", capture: 10),
                     item("D/P1.JPG", capture: 10), item("D/P2.ORF", capture: 20), item("D/P4.HIF", capture: 5),
                     item("D/V.MP4", capture: 1)]
        let units = ImportPlanner.units(for: items, options: ImportOptions())
        XCTAssertEqual(units.map { $0.items.map(\.filename) },
                       [["V.MP4"], ["P4.HIF"], ["P1.JPG", "P1.ORF"], ["P1.ORI"], ["P2.ORF"], ["P3.JPG"]])
        XCTAssertTrue(units[2].isPair)
    }

    func testPairsNeedTheSameFolder() {
        let units = ImportPlanner.units(for: [item("A/P1.JPG"), item("B/P1.ORF")], options: ImportOptions())
        XCTAssertEqual(units.count, 2)
    }

    func testSeparateHandlingAndWhatToImport() {
        let items = [item("D/P1.JPG"), item("D/P1.ORF"), item("D/V.MP4", capture: 5), item("D/H.HIF", capture: 6)]
        var options = ImportOptions()
        options.rawJPEG = .separate
        XCTAssertEqual(ImportPlanner.units(for: items, options: options).count, 4)
        options.rawJPEG = .pairAsOne
        options.what = .rawOnly
        XCTAssertEqual(ImportPlanner.units(for: items, options: options).map(\.name), ["P1.ORF"])
        options.what = .jpegOnly
        XCTAssertEqual(ImportPlanner.units(for: items, options: options).map(\.name), ["P1.JPG"])
        options.what = .photosOnly
        XCTAssertEqual(ImportPlanner.units(for: items, options: options).map(\.name), ["P1.JPG + P1.ORF", "H.HIF"])
        options.what = .videosOnly
        XCTAssertEqual(ImportPlanner.units(for: items, options: options).map(\.name), ["V.MP4"])
    }

    func testOrderingFallsBackToModificationDateThenPath() throws {
        let ordered = ImportPlanner.ordered([item("B.JPG", capture: nil, modified: 50), item("A.JPG", capture: 50, modified: nil),
                                             item("C.JPG", capture: 10)])
        let names = ordered.map(\.filename)
        XCTAssertLessThan(try XCTUnwrap(names.firstIndex(of: "C.JPG")), try XCTUnwrap(names.firstIndex(of: "A.JPG")))
        XCTAssertEqual(ordered.count, 3)
    }

    // MARK: Filter and sections

    func testFilter() {
        var filter = ImportFilter()
        let raw = item("D/P1.ORF", model: "OM-3")
        XCTAssertFalse(filter.includes(raw, alreadyImported: true), "not-yet-imported is on by default")
        XCTAssertTrue(filter.includes(raw, alreadyImported: false))
        filter.kinds = [.photo]
        XCTAssertFalse(filter.includes(raw, alreadyImported: false))
        filter = ImportFilter()
        filter.extensions = ["jpg"]
        XCTAssertFalse(filter.includes(raw, alreadyImported: false))
        filter = ImportFilter()
        filter.cameraModels = ["GR IV"]
        XCTAssertFalse(filter.includes(raw, alreadyImported: false))
        filter.cameraModels = ["OM-3"]
        XCTAssertTrue(filter.includes(raw, alreadyImported: false))
        filter = ImportFilter()
        filter.from = ImporterTests.base.addingTimeInterval(86_400)
        XCTAssertFalse(filter.includes(raw, alreadyImported: false))
        filter.from = ImporterTests.base
        filter.to = ImporterTests.base
        XCTAssertTrue(filter.includes(raw, alreadyImported: false))
    }

    func testSectionsByDayMonthYear() {
        let day: TimeInterval = 86_400
        let items = ImportPlanner.ordered([item("A.JPG"), item("B.JPG", capture: 60), item("C.JPG", capture: day),
                                           item("D.JPG", capture: day * 40), item("E.JPG", capture: day * 400)])
        XCTAssertEqual(ImportSections.group(items, by: .day).map(\.itemIDs.count), [2, 1, 1, 1])
        XCTAssertEqual(ImportSections.group(items, by: .month).map(\.itemIDs.count), [3, 1, 1])
        XCTAssertEqual(ImportSections.group(items, by: .year).map(\.itemIDs.count), [4, 1])
        XCTAssertEqual(ImportSections.group(items, by: .day).first?.id, "2025-10-09")
        XCTAssertEqual(ImportSections.grouping(forZoomLevel: 0), .day)
        XCTAssertEqual(ImportSections.grouping(forZoomLevel: 4), .month)
        XCTAssertEqual(ImportSections.grouping(forZoomLevel: 5), .year)
    }

    // MARK: Space, delete, options

    func testFreeSpaceDecisions() {
        let gb: Int64 = 1 << 30
        XCTAssertEqual(ImportSpace.required(size: gb, destination: .photos, keepCopy: false), 2 * gb + ImportSpace.margin)
        XCTAssertEqual(ImportSpace.required(size: gb, destination: .photos, keepCopy: true), 3 * gb + ImportSpace.margin)
        XCTAssertEqual(ImportSpace.required(size: gb, destination: .appFolder, keepCopy: true), gb + ImportSpace.margin)
        XCTAssertEqual(ImportSpace.decide(size: gb, available: 3 * gb, destination: .photos, keepCopy: false), .fits)
        XCTAssertEqual(ImportSpace.decide(size: 4 * gb, available: 3 * gb, destination: .photos, keepCopy: false),
                       .doesNotFit(needed: 8 * gb + ImportSpace.margin, available: 3 * gb))
        XCTAssertEqual(ImportSpace.decide(size: gb, available: nil, destination: .photos, keepCopy: false), .unknown)
        XCTAssertTrue(FreeSpaceDecision.unknown.fits)
        let units = [ImportUnit(items: [item("A.JPG", size: gb)]), ImportUnit(items: [item("B.MP4", size: 4 * gb)])]
        XCTAssertEqual(ImportSpace.estimate(units: units, available: 10, destination: .photos, keepCopy: false).needed,
                       5 * gb + 4 * gb + ImportSpace.margin)
    }

    func testDeleteEligibilityOnlyVerifiedAndNeverForShare() {
        let a = item("A.JPG"), b = item("B.JPG")
        XCTAssertEqual(ImportDeletePolicy.eligible([a, b], verifiedIDs: ["A.JPG"], destination: .photos).map(\.id), ["A.JPG"])
        XCTAssertTrue(ImportDeletePolicy.eligible([a, b], verifiedIDs: ["A.JPG", "B.JPG"], destination: .share).isEmpty)
        XCTAssertTrue(ImportDeletePolicy.eligible([a], verifiedIDs: [], destination: .appFolder).isEmpty)
    }

    func testOptionsPersistDecodeTolerantlyAndResetDeletePerSource() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ImporterTests-\(UUID().uuidString)"))
        XCTAssertEqual(ImportOptions.load(defaults), ImportOptions())
        var options = ImportOptions()
        XCTAssertEqual(options.destination, .photos)
        XCTAssertEqual(options.rawJPEG, .pairAsOne)
        XCTAssertFalse(options.deleteAfterImport)
        options.what = .rawOnly
        options.deleteAfterImport = true
        options.save(defaults)
        XCTAssertEqual(ImportOptions.load(defaults).what, .rawOnly)
        XCTAssertFalse(options.forNewSource().deleteAfterImport, "delete goes back off for a new card")
        options.rememberDelete = true
        XCTAssertTrue(options.forNewSource().deleteAfterImport)
        let partial = try JSONDecoder().decode(ImportOptions.self, from: Data(#"{"destination":"appFolder","what":"bogus"}"#.utf8))
        XCTAssertEqual(partial.destination, .appFolder)
        XCTAssertEqual(partial.what, .everything)
        options.destination = .share
        XCTAssertFalse(options.allowsDelete)
    }

    // MARK: Session state machine

    func testSessionStateMachine() {
        let header = ImportSessionState.Header(sessionID: "s", sourceID: "card", sourceName: "Card", options: ImportOptions(),
                                               units: [["A.JPG", "A.ORF"], ["B.JPG"], ["C.JPG"], ["D.JPG"]],
                                               unitNames: ["A", "B", "C", "D"], startedAt: Date())
        var state = ImportSessionState(header: header)
        XCTAssertEqual(state.remaining(includingFailed: false), ["A.JPG+A.ORF", "B.JPG", "C.JPG", "D.JPG"])
        state.apply(.init(unitID: "A.JPG+A.ORF", status: .done(assetIdentifier: "x"), confirmed: true))
        state.apply(.init(unitID: "B.JPG", status: .failed("cable pulled")))
        state.apply(.init(unitID: "C.JPG", status: .skippedForSpace("full")))
        XCTAssertEqual(state.remaining(includingFailed: false), ["D.JPG"])
        XCTAssertEqual(state.remaining(includingFailed: true), ["B.JPG", "C.JPG", "D.JPG"])
        state.apply(.init(unitID: "A.JPG+A.ORF", status: .failed("late error")))
        XCTAssertEqual(state.status(of: "A.JPG+A.ORF"), .done(assetIdentifier: "x"), "finished units never go back")
        XCTAssertEqual(state.verifiedFileIDs, ["A.JPG", "A.ORF"])
        XCTAssertFalse(state.isComplete)
        state.apply(.init(unitID: "D.JPG", status: .alreadyImported))
        XCTAssertTrue(state.isComplete)
        XCTAssertEqual(state.verifiedFileIDs, ["A.JPG", "A.ORF"], "already-imported units are not deleted from the card")
    }

    func testJournalPersistsAndSurvivesTornLine() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = ImportJournal(directory: directory)
        let header = ImportSessionState.Header(sessionID: "s", sourceID: "card", sourceName: "Card", options: ImportOptions(),
                                               units: [["A"], ["B"]], unitNames: ["A", "B"], startedAt: Date(timeIntervalSince1970: 5))
        try journal.begin(header)
        try journal.record(.init(unitID: "A", status: .done(assetIdentifier: nil)))
        // A crash in the middle of writing a line.
        try JSONLines.append(Data(#"{"unitID":"B","sta"#.utf8), to: directory.appendingPathComponent("s/events.jsonl"))
        let loaded = try XCTUnwrap(ImportJournal(directory: directory).load())
        XCTAssertEqual(loaded.header, header)
        XCTAssertEqual(loaded.remaining(includingFailed: false), ["B"])
        journal.clear()
        XCTAssertNil(journal.load())
    }

    // MARK: Photos access model

    func testPhotoAccessCapabilities() {
        let addOnly = PhotoAccess.capabilities(mode: .addOnly, status: .authorized)
        XCTAssertFalse(addOnly.albums, "albums only when the user chose Full library")
        XCTAssertTrue(addOnly.readOwnAssets)
        let full = PhotoAccess.capabilities(mode: .fullLibrary, status: .authorized)
        XCTAssertTrue(full.fullLibrary)
        let limited = PhotoAccess.capabilities(mode: .fullLibrary, status: .limited)
        XCTAssertFalse(limited.albums, "Limited access cannot create or fetch user albums")
        XCTAssertFalse(limited.libraryIndex)
        XCTAssertTrue(limited.readOwnAssets)
        let none = PhotoAccess.capabilities(mode: .fullLibrary, status: .notDetermined, addOnlyStatus: .denied)
        XCTAssertFalse(none.add)
        XCTAssertEqual(PhotoAccess.unavailableFeatures(mode: .fullLibrary, status: .limited).count, 2)
        XCTAssertTrue(PhotoAccess.unavailableFeatures(mode: .addOnly, status: .limited).isEmpty)
        XCTAssertTrue(PhotoAccess.unavailableFeatures(mode: .fullLibrary, status: .authorized).isEmpty)
    }
}
