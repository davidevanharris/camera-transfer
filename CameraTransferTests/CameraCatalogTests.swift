import XCTest
@testable import CameraTransfer

final class CameraCatalogTests: XCTestCase {
    private func loadCatalog(file: StaticString = #filePath, line: UInt = #line) throws -> CameraCatalog {
        try XCTUnwrap(CameraCatalog.bundled(), "CameraCatalog.json must be bundled with the app", file: file, line: line)
    }

    // MARK: Data

    func testBundledJSONLoadsAndValidates() throws {
        let catalog = try loadCatalog()
        XCTAssertEqual(catalog.validationProblems(), [])
        XCTAssertGreaterThanOrEqual(catalog.brands.count, 10)
        let brandIDs = Set(catalog.brands.map(\.id))
        for id in ["sony", "canon", "nikon", "fujifilm", "panasonic", "omsystem", "ricoh", "dji", "gopro", "leica"] {
            XCTAssertTrue(brandIDs.contains(id), id)
        }
    }

    func testEveryAppCameraHasAnEntry() throws {
        let catalog = try loadCatalog()
        for camera in CameraModel.allCases {
            XCTAssertNotNil(catalog.model(for: camera), camera.rawValue)
        }
    }

    func testStrictRulesHold() throws {
        let catalog = try loadCatalog()
        var ids: Set<String> = []
        for (brand, model) in catalog.allModels {
            XCTAssertTrue(ids.insert(model.id).inserted, "unique \(model.id)")
            XCTAssertTrue(model.id.hasPrefix(brand.id) || brand.id == "omsystem" || brand.id == "ricoh", model.id)
            XCTAssertTrue(!model.exifModels.isEmpty || model.unverifiedFields.contains("exifModels"), model.id)
        }
        for brand in catalog.brands {
            for ext in brand.files.raw + brand.files.photo + brand.files.video + brand.files.sidecars {
                XCTAssertEqual(ext, ext.lowercased(), "\(brand.id) \(ext)")
            }
            for route in brand.routes where route.status != .unknown {
                XCTAssertFalse((route.source ?? "").isEmpty, "\(brand.id) \(route.family)")
            }
        }
    }

    func testOnlyImplementedRoutesAreSupported() throws {
        // Every supported-in-app route cites an app source file that exists.
        let catalog = try loadCatalog()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for brand in catalog.brands {
            for route in brand.routes where route.status == .supportedInApp {
                let source = try XCTUnwrap(route.source)
                XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(source).path), "\(brand.id): \(source)")
            }
        }
        let wireless = catalog.brands.flatMap { brand in
            brand.routes.filter { $0.status == .supportedInApp && ($0.route == .wifiAPI || $0.route == .bluetooth || $0.route == .ftpPush) }
                .flatMap { $0.models ?? [] }
        }
        XCTAssertEqual(Set(wireless), ["sony-ilce-7cr", "omsystem-om-3", "omsystem-om-5", "ricoh-gr-iv", "dji-osmo-action-6"])
    }

    func testValidationCatchesMistakes() throws {
        var broken = try loadCatalog()
        broken.brands[0].files.raw.append("ARW")
        broken.brands[0].routes.append(CatalogRoute(route: .wifiAPI, family: "X", status: .protocolDocumented, source: nil, models: nil, notes: nil))
        broken.brands[0].models.append(broken.brands[0].models[0])
        let problems = broken.validationProblems()
        XCTAssertTrue(problems.contains { $0.contains("\"ARW\" must be lower-case") }, "\(problems)")
        XCTAssertTrue(problems.contains { $0.contains("without a source") }, "\(problems)")
        XCTAssertTrue(problems.contains { $0.contains("duplicate model id") }, "\(problems)")
    }

    // MARK: EXIF lookups (a sample per brand)

    func testLookupByEXIF() throws {
        let catalog = try loadCatalog()
        let samples: [(String?, String?, String)] = [
            ("SONY", "ILCE-7CR", "sony-ilce-7cr"),
            ("SONY", "ILCE-7M4", "sony-ilce-7m4"),
            ("Canon", "Canon EOS R5m2", "canon-eos-r5m2"),
            ("Canon", "Canon EOS R5", "canon-eos-r5"),
            ("Canon", "EOS R6 Mark III", "canon-eos-r6m3"),
            ("NIKON CORPORATION", "NIKON Z 8", "nikon-z8"),
            ("NIKON CORPORATION", "NIKON Z6_3", "nikon-z6-3"),
            ("FUJIFILM", "X-T5", "fujifilm-x-t5"),
            ("FUJIFILM", "GFX100 II", "fujifilm-gfx100-2"),
            ("Panasonic", "DC-S5M2", "panasonic-dc-s5m2"),
            ("OM Digital Solutions", "OM-3", "omsystem-om-3"),
            ("OM Digital Solutions", "OM-5", "omsystem-om-5"),
            ("OLYMPUS CORPORATION", "E-M1MarkIII", "olympus-e-m1-3"),
            ("RICOH IMAGING COMPANY, LTD.", "RICOH GR IV", "ricoh-gr-iv"),
            ("RICOH IMAGING COMPANY, LTD.", "RICOH GR IIIx HDF", "ricoh-gr-3x"),
            ("RICOH IMAGING COMPANY, LTD.", "PENTAX K-3 Mark III", "pentax-k-3-3"),
            ("GoPro", "HERO12 Black", "gopro-hero12-black"),
            ("LEICA CAMERA AG", "LEICA Q3", "leica-q3"),
            ("Hasselblad", "X2D II 100C", "hasselblad-x2d-2-100c"),
            ("SIGMA", "SIGMA fp L", "sigma-fp-l"),
            (nil, "ILCE-7CR", "sony-ilce-7cr"),
            ("  sony\0", " ilce-7cr ", "sony-ilce-7cr")
        ]
        for (make, model, expected) in samples {
            XCTAssertEqual(catalog.match(make: make, model: model)?.modelID, expected, "\(make ?? "nil") \(model ?? "nil")")
        }
        // Make known, model not: brand only.
        XCTAssertEqual(catalog.match(make: "DJI", model: "SomethingNew"), CatalogMatch(brandID: "dji", modelID: nil))
        XCTAssertEqual(catalog.match(make: "NIKON", model: nil)?.brandID, "nikon")
        XCTAssertEqual(catalog.match(make: "OLYMPUS IMAGING CORP.", model: "E-M5MarkIII")?.modelID, "olympus-e-m5-3")
        XCTAssertNil(catalog.match(make: "Apple", model: "iPhone 17 Pro"))
        XCTAssertNil(catalog.match(make: nil, model: nil))
    }

    // MARK: Folders and extensions

    func testLookupByFolderAndExtension() throws {
        let catalog = try loadCatalog()
        XCTAssertEqual(catalog.brands(forDCIMFolder: "DCIM/100MSDCF").map(\.id), ["sony"])
        XCTAssertEqual(catalog.brands(forDCIMFolder: "100OMSYS").map(\.id), ["omsystem"])
        XCTAssertEqual(catalog.brands(forDCIMFolder: "101OLYMP").map(\.id), ["omsystem"])
        XCTAssertEqual(catalog.brands(forDCIMFolder: "100RICOH").map(\.id), ["ricoh"])
        XCTAssertEqual(catalog.brands(forDCIMFolder: "DCIM/DJI_001").map(\.id), ["dji"])
        XCTAssertEqual(catalog.brands(forDCIMFolder: "100GOPRO").map(\.id), ["gopro"])
        XCTAssertEqual(catalog.brands(forDCIMFolder: "100_FUJI").map(\.id), ["fujifilm"])
        XCTAssertEqual(catalog.brands(forDCIMFolder: "100_PANA").map(\.id), ["panasonic"])
        XCTAssertEqual(catalog.brands(forDCIMFolder: "100CANON").map(\.id), ["canon"])
        XCTAssertEqual(catalog.brands(forDCIMFolder: "MISC"), [])

        XCTAssertEqual(catalog.brands(forExtension: "ARW").map(\.id), ["sony"])
        XCTAssertEqual(catalog.brands(forExtension: ".cr3").map(\.id), ["canon"])
        XCTAssertEqual(catalog.brands(forExtension: "P1010001.ORI").map(\.id), ["omsystem"])
        XCTAssertEqual(catalog.brands(forExtension: "GOPR0001.GPR").map(\.id), ["gopro"])
        XCTAssertTrue(Set(catalog.brands(forExtension: "dng").map(\.id)).isSuperset(of: ["ricoh", "dji", "leica"]))

        XCTAssertEqual(catalog.kind(ofExtension: "GX010001.LRV"), .sidecar)
        XCTAssertEqual(catalog.kind(ofExtension: "DJI_0001.LRF"), .sidecar)
        XCTAssertEqual(catalog.kind(ofExtension: "C0001.XML"), .sidecar)
        XCTAssertEqual(catalog.kind(ofExtension: "DSC00001.HIF"), .photo)
        XCTAssertEqual(catalog.kind(ofExtension: "x.mp4"), .video)
        XCTAssertNil(catalog.kind(ofExtension: "notes.txt"))
    }

    func testIdentifyPrefersEXIFThenFolderThenRAWExtension() throws {
        let catalog = try loadCatalog()
        XCTAssertEqual(catalog.identify(make: "SONY", model: "ILCE-7CR", relativePath: "DCIM/100OMSYS/x.jpg")?.evidence, .exifModel)
        let byFolder = catalog.identify(make: nil, model: nil, relativePath: "DCIM/100RICOH/R0000001.JPG")
        XCTAssertEqual(byFolder?.match.brandID, "ricoh")
        XCTAssertEqual(byFolder?.evidence, .dcimFolder)
        let byExtension = catalog.identify(make: nil, model: nil, relativePath: "Imports/DSC00001.ARW")
        XCTAssertEqual(byExtension?.match.brandID, "sony")
        XCTAssertEqual(byExtension?.evidence, .fileExtension)
        XCTAssertNil(catalog.identify(make: nil, model: nil, relativePath: "Imports/IMG_0001.DNG"), "DNG is written by many brands")
        XCTAssertNil(catalog.identify(make: nil, model: nil, relativePath: "Imports/IMG_0001.JPG"))
    }

    // MARK: Capabilities

    func testCapabilitySummaries() throws {
        let catalog = try loadCatalog()
        let gr = catalog.capabilitySummary(forModelID: "ricoh-gr-iv")
        XCTAssertTrue(gr.hasPrefix("Ricoh GR IV: this app can import from it by card reader, USB, Wi-Fi or Bluetooth"), gr)
        XCTAssertTrue(gr.contains("Last tested with firmware 1.11."), gr)

        let sony = catalog.capabilitySummary(forModelID: "sony-ilce-7cr")
        XCTAssertTrue(sony.contains("FTP from the camera"), sony)
        XCTAssertTrue(sony.contains("Officially documented but not built into the app yet: Sony Camera Remote SDK"), sony)
        XCTAssertFalse(sony.contains("Camera FTP Transfer\";"), sony)

        let gopro = catalog.capabilitySummary(forModelID: "gopro-hero13-black")
        XCTAssertTrue(gopro.hasPrefix("GoPro HERO13 Black: this app can import from it by card reader or USB"), gopro)
        XCTAssertTrue(gopro.contains("Open GoPro"), gopro)

        let a74 = catalog.routes(forModelID: "sony-ilce-7m4")
        XCTAssertEqual(a74.first { $0.route == .ftpPush }?.status, .protocolDocumented, "documented FTP, not claimed as supported")
        XCTAssertEqual(catalog.routes(forModelID: "sony-ilce-7cr").first { $0.route == .ftpPush }?.status, .supportedInApp)
        XCTAssertNil(catalog.routes(forModelID: "sony-ilce-6700").first { $0.route == .ftpPush })

        XCTAssertEqual(catalog.capabilitySummary(forModelID: "nope"), "This camera is not in the app's catalog yet.")
    }

    // MARK: Importer file types

    func testExtensionGapReport() throws {
        let catalog = try loadCatalog()
        let gaps = catalog.extensionGaps(photo: ["jpg"], raw: ["arw"], video: ["mp4"], sidecar: ["lrv"])
        let byExt = Dictionary(gaps.map { ($0.ext + "/" + $0.catalogKind.rawValue, $0) }, uniquingKeysWith: { a, _ in a })
        XCTAssertNil(byExt["arw/raw"])
        XCTAssertEqual(byExt["cr3/raw"]?.importerKind, nil)
        XCTAssertEqual(byExt["cr3/raw"]?.brandIDs, ["canon"])
        XCTAssertEqual(byExt["hif/photo"]?.importerKind, nil)
        XCTAssertNil(byExt["lrv/sidecar"])

        // Against the importer as it is today: these RAW types are not recognised (reported, not fixed here).
        let current = Set(catalog.extensionGapsInCurrentImporter().filter { $0.catalogKind == .raw }.map(\.ext))
        XCTAssertTrue(current.isSuperset(of: ["gpr", "pef", "3fr"]), "\(current)")
        XCTAssertFalse(current.contains("arw"))
    }

    // MARK: Grouping and pairing

    func testGroupCardByCamera() throws {
        let catalog = try loadCatalog()
        let files = [
            CatalogFileInfo(relativePath: "DCIM/100MSDCF/DSC00001.ARW", make: "SONY", model: "ILCE-7CR"),
            CatalogFileInfo(relativePath: "DCIM/100MSDCF/DSC00001.JPG", make: "SONY", model: "ILCE-7CR"),
            CatalogFileInfo(relativePath: "DCIM/100MSDCF/DSC00002.HIF"),
            CatalogFileInfo(relativePath: "DCIM/100OMSYS/P1010001.ORF", make: "OM Digital Solutions", model: "OM-3"),
            CatalogFileInfo(relativePath: "DCIM/DJI_001/DJI_20260101120000_0001_D.MP4"),
            CatalogFileInfo(relativePath: "MISC/readme.txt")
        ]
        let groups = catalog.groupByCamera(files)
        XCTAssertEqual(groups.map(\.title), ["Sony Alpha 7CR", "OM System OM-3", "DJI (model unknown)", "Unknown camera"])
        XCTAssertEqual(groups[0].relativePaths.count, 3)
        XCTAssertEqual(groups[0].evidence, .sameFolder, "the HIF without EXIF joins its folder's camera")
        XCTAssertEqual(groups[2].evidence, .dcimFolder)
        XCTAssertNil(groups[3].match)
    }

    func testPairingRulesPerBrand() throws {
        let catalog = try loadCatalog()
        let shots = catalog.shots([
            "DCIM/100MSDCF/DSC00001.ARW", "DCIM/100MSDCF/DSC00001.HIF",              // Sony ARW + HEIF
            "DCIM/100CANON/IMG_0001.CR3", "DCIM/100CANON/IMG_0001.HIF",              // Canon CR3 + HEIF
            "DCIM/100GOPRO/GOPR0001.GPR", "DCIM/100GOPRO/GOPR0001.JPG",              // GoPro GPR + JPG
            "DCIM/100GOPRO/GX010002.MP4", "DCIM/100GOPRO/GX010002.LRV", "DCIM/100GOPRO/GX010002.THM",
            "DCIM/DJI_001/DJI_0003.DNG", "DCIM/DJI_001/DJI_0003.JPG",                // DJI DNG + JPG
            "DCIM/100OMSYS/P1010004.ORF", "DCIM/100OMSYS/P1010004.ORI", "DCIM/100OMSYS/P1010004.JPG", // OM high res
            "DCIM/100LEICA/L1000005.DNG", "DCIM/100LEICA/L1000005.JPG",              // Leica DNG + JPG
            "DCIM/101MSDCF/DSC00001.JPG"                                               // same counter, other folder
        ])
        XCTAssertEqual(shots.count, 8)
        let sony = try XCTUnwrap(shots.first)
        XCTAssertEqual(sony.raws, ["DCIM/100MSDCF/DSC00001.ARW"])
        XCTAssertEqual(sony.renditions, ["DCIM/100MSDCF/DSC00001.HIF"])
        XCTAssertEqual(shots[1].raws.count + shots[1].renditions.count, 2)
        XCTAssertEqual(shots[2].raws, ["DCIM/100GOPRO/GOPR0001.GPR"])
        let video = shots[3]
        XCTAssertEqual(video.videos, ["DCIM/100GOPRO/GX010002.MP4"])
        XCTAssertEqual(Set(video.sidecars), ["DCIM/100GOPRO/GX010002.LRV", "DCIM/100GOPRO/GX010002.THM"])
        XCTAssertEqual(shots[4].raws, ["DCIM/DJI_001/DJI_0003.DNG"])
        let om = shots[5]
        XCTAssertEqual(om.raws.count, 2)
        XCTAssertEqual(om.preferredRAW, "DCIM/100OMSYS/P1010004.ORF")
        XCTAssertEqual(shots[6].renditions, ["DCIM/100LEICA/L1000005.JPG"])
        XCTAssertEqual(shots[7].raws, [])
    }
}
