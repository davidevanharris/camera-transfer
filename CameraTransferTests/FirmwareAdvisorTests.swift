import XCTest
@testable import CameraTransfer

final class FirmwareVersionTests: XCTestCase {
    private func parsed(_ text: String) -> String? { FirmwareVersion.parse(text)?.description }

    func testParsingTheWaysMakersWriteVersions() {
        XCTAssertEqual(parsed("1.11"), "1.11")
        XCTAssertEqual(parsed("Ver. 1.1"), "1.1")
        XCTAssertEqual(parsed("Ver.1.10"), "1.10")
        XCTAssertEqual(parsed("v01.02.03"), "1.2.3")
        XCTAssertEqual(parsed("ILCE-7CR v2.01"), "2.1")
        XCTAssertEqual(FirmwareVersion.parse("ILCE-7CR v2.01")?.parts, ["2", "01"])
        XCTAssertEqual(parsed("Digital Camera X-T5 Ver2.00"), "2.0")
        XCTAssertEqual(parsed("Firmware Version 1.8.1"), "1.8.1")
        XCTAssertEqual(parsed("E-M1MarkIII Version 1.3"), "1.3")
        XCTAssertEqual(parsed("OM-3 Ver 1.1 "), "1.1")
        XCTAssertEqual(parsed("Ver 2"), "2")
        XCTAssertEqual(parsed("H24.01.02.02.00"), "24.1.2.2.0")
        XCTAssertEqual(parsed("12"), "12")
        XCTAssertNil(parsed("RICOH GR IV"))
        XCTAssertNil(parsed(""))
        XCTAssertNil(parsed("Version"))
    }

    func testDecimalAndComponentComparison() throws {
        func cmp(_ a: String, _ b: String, _ scheme: FirmwareVersion.Scheme) throws -> Int {
            FirmwareVersion.compare(try XCTUnwrap(FirmwareVersion.parse(a)), try XCTUnwrap(FirmwareVersion.parse(b)), scheme: scheme)
        }
        XCTAssertEqual(try cmp("1.11", "1.21", .decimal), -1)
        XCTAssertEqual(try cmp("1.1", "1.10", .decimal), 0)
        XCTAssertEqual(try cmp("1.2", "1.11", .decimal), 1)
        XCTAssertEqual(try cmp("Ver. 1.1", "1.1", .decimal), 0)
        XCTAssertEqual(try cmp("2.01", "2.00", .decimal), 1)
        XCTAssertEqual(try cmp("1.2", "1.10", .components), -1)
        XCTAssertEqual(try cmp("v01.02.03", "1.2.3", .components), 0)
        XCTAssertEqual(try cmp("1.2", "1.2.1", .components), -1)
        XCTAssertEqual(try cmp("2", "1.99", .components), 1)
    }
}

final class FirmwareAdvisorTests: XCTestCase {
    private func loadCatalog() throws -> CameraCatalog { try XCTUnwrap(CameraCatalog.bundled()) }

    private func data(_ products: [FirmwareProduct], generated: String? = "2026-12-14") -> FirmwareCatalog {
        FirmwareCatalog(schemaVersion: 1, generated: generated, products: products)
    }

    private func gr(status: FirmwareCheckStatus = .ok, version: String? = "1.21") -> FirmwareProduct {
        FirmwareProduct(id: "ricoh-gr-iv", kind: "camera", brand: "Ricoh", name: "GR IV", catalogModelId: "ricoh-gr-iv",
                        exifLensModels: nil, pageURL: "https://www.ricoh-imaging.co.jp/english/support/digital/gr4_s.html",
                        userURL: nil, status: status, checked: version == nil ? nil : "2026-12-14", attempted: "2026-12-14",
                        latestVersion: version, releaseDate: version == nil ? nil : "2026-11-10", notesURL: nil, downloadURL: nil,
                        message: nil, hintNotesURL: nil, hintNotesDate: nil)
    }

    private let grReport = ReportedFirmware(kind: .camera, make: "RICOH IMAGING COMPANY, LTD.", model: "RICOH GR IV",
                                            version: FirmwareVersion.parse("1.11")!, source: .cameraWiFi)

    func testBundledFirmwareDataLoadsAndValidates() throws {
        let firmware = try XCTUnwrap(FirmwareCatalog.bundled(), "FirmwareVersions.json must be bundled")
        XCTAssertEqual(firmware.validationProblems(catalog: try loadCatalog()), [])
        for camera in [CameraModel.ricoh, .sony, .olympus, .om5, .djiAction6] {
            let entry = try XCTUnwrap(try loadCatalog().model(for: camera))
            XCTAssertNotNil(firmware.product(forCatalogModelID: entry.model.id), "tracked: \(camera.rawValue)")
        }
    }

    func testUpdateAvailableSuggestion() throws {
        let advice = FirmwareAdvisor.advice(for: grReport, catalog: try loadCatalog(), firmware: data([gr()]))
        XCTAssertEqual(advice.state, .updateAvailable)
        XCTAssertEqual(advice.message, "Firmware 1.21 is available for your GR IV (you have 1.11). Released 2026-11-10. Update from Ricoh's site: https://www.ricoh-imaging.co.jp/english/support/digital/gr4_s.html")
        XCTAssertEqual(advice.freshness, "Firmware data checked on 2026-12-14; newer versions may exist.")
        XCTAssertEqual(advice.officialURL, "https://www.ricoh-imaging.co.jp/english/support/digital/gr4_s.html")
    }

    func testUpToDateAndNewer() throws {
        var report = grReport
        report.version = try XCTUnwrap(FirmwareVersion.parse("Ver. 1.21"))
        XCTAssertEqual(FirmwareAdvisor.advice(for: report, catalog: try loadCatalog(), firmware: data([gr()])).state, .upToDate)
        report.version = try XCTUnwrap(FirmwareVersion.parse("1.3"))
        XCTAssertEqual(FirmwareAdvisor.advice(for: report, catalog: try loadCatalog(), firmware: data([gr()])).state, .newerThanKnown)
    }

    func testNoGuessWithoutData() throws {
        let manual = FirmwareAdvisor.advice(for: grReport, catalog: try loadCatalog(), firmware: data([gr(status: .manual, version: nil)]))
        XCTAssertEqual(manual.state, .noData)
        XCTAssertTrue(manual.message.contains("checked by hand"), manual.message)
        let failed = FirmwareAdvisor.advice(for: grReport, catalog: try loadCatalog(), firmware: data([gr(status: .parseFailed, version: nil)]))
        XCTAssertEqual(failed.state, .noData)
        // A failed fetch keeps the last good version, with its date.
        var kept = gr(status: .fetchFailed)
        kept.checked = "2026-12-07"
        let stale = FirmwareAdvisor.advice(for: grReport, catalog: try loadCatalog(), firmware: data([kept]))
        XCTAssertEqual(stale.state, .updateAvailable)
        XCTAssertEqual(stale.freshness, "Firmware data checked on 2026-12-07; newer versions may exist. The check on 2026-12-14 could not reach the page.")
    }

    func testUnknownProduct() throws {
        let report = ReportedFirmware(kind: .camera, make: "Apple", model: "iPhone", version: FirmwareVersion.parse("1.0")!, source: .exif)
        XCTAssertEqual(FirmwareAdvisor.advice(for: report, catalog: try loadCatalog(), firmware: data([gr()])).state, .unknownProduct)
    }

    func testLensMatchesByEXIFLensModel() throws {
        let lens = FirmwareProduct(id: "mzuiko-12-40", kind: "lens", brand: "OM System", name: "M.Zuiko 12-40mm F2.8 PRO",
                                   catalogModelId: nil, exifLensModels: ["OLYMPUS M.12-40mm F2.8"], pageURL: "https://example.org/lens",
                                   userURL: nil, status: .ok, checked: "2026-12-14", attempted: "2026-12-14", latestVersion: "1.3",
                                   releaseDate: nil, notesURL: nil, downloadURL: nil, message: nil, hintNotesURL: nil, hintNotesDate: nil)
        let report = ReportedFirmware(kind: .lens, make: nil, model: "olympus m.12-40mm f2.8", version: FirmwareVersion.parse("1.2")!, source: .other("maker note"))
        let advice = FirmwareAdvisor.advice(for: report, catalog: try loadCatalog(), firmware: data([lens]))
        XCTAssertEqual(advice.state, .updateAvailable)
        XCTAssertTrue(advice.message.hasPrefix("Firmware 1.3 is available for your M.Zuiko 12-40mm F2.8 PRO (you have 1.2)."), advice.message)
        XCTAssertTrue(advice.message.contains("OM System's site"), advice.message)
    }

    func testReadingFirmwareFromEXIF() throws {
        let sony = try XCTUnwrap(ReportedFirmware.fromEXIF(["{TIFF}": ["Make": "SONY", "Model": "ILCE-7CR", "Software": "ILCE-7CR v2.01"]]))
        XCTAssertEqual(sony.version.description, "2.1")
        XCTAssertEqual(sony.model, "ILCE-7CR")
        XCTAssertEqual(sony.source, .exif)
        XCTAssertNil(ReportedFirmware.fromEXIF(["{TIFF}": ["Make": "SONY", "Model": "ILCE-7CR", "Software": "Adobe Photoshop Lightroom Classic 13.2 (Macintosh)"]]),
                     "editors' Software values are not firmware")
        let aux = ReportedFirmware.fromEXIF(["{TIFF}": ["Make": "OM Digital Solutions", "Model": "OM-3"], "{ExifAux}": ["Firmware": "Version 1.1"]])
        XCTAssertEqual(aux?.version.description, "1.1")
        XCTAssertNil(ReportedFirmware.fromEXIF(["{TIFF}": ["Software": "1.0"]]), "no camera named")
    }

    func testReadingFirmwareFromTheCameraOverWiFi() throws {
        let info = CameraDeviceInfo(model: "RICOH GR IV", firmware: "1.11")
        let reported = try XCTUnwrap(ReportedFirmware.fromDeviceInfo(info, make: "RICOH IMAGING COMPANY, LTD."))
        XCTAssertEqual(reported.source, .cameraWiFi)
        let advice = FirmwareAdvisor.advice(for: reported, catalog: try loadCatalog(), firmware: data([gr()]))
        XCTAssertEqual(advice.state, .updateAvailable)
        XCTAssertNil(ReportedFirmware.fromDeviceInfo(CameraDeviceInfo(model: "OM-3")), "the OM client reports no firmware")
    }

    func testTestedFirmwareNote() throws {
        XCTAssertEqual(FirmwareAdvisor.testedFirmwareNote(for: .ricoh, catalog: try loadCatalog()),
                       "This app was last tested with firmware 1.11 on the GR IV.")
        XCTAssertEqual(FirmwareAdvisor.testedFirmwareNote(for: .olympus, catalog: try loadCatalog()),
                       "No firmware test is recorded for the OM-3 yet.")
    }

    func testValidationRejectsAGuessedVersion() throws {
        var guessed = gr(status: .manual, version: "1.30")
        guessed.checked = nil
        let problems = data([guessed]).validationProblems(catalog: try loadCatalog())
        XCTAssertTrue(problems.contains { $0.contains("a version without a successful check") }, "\(problems)")
    }
}
