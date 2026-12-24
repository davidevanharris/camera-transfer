import XCTest
import ImageIO
import PDFKit
import UIKit
@testable import CameraTransfer

// Learn: reading synthetic EXIF, building the profile, bursts, merging and saving; the manual library
// (adding a synthetic PDF made here, matching its camera, searching it). All data is synthetic.

private func exif(make: String = "OM Digital Solutions", model: String = "TEST-1", date: String = "2026:05:01 07:42:10",
                  subsec: String? = "250", exposure: Double = 1.0 / 1000, fNumber: Double = 6.3, iso: Int = 3200,
                  focal: Double = 300, focal35: Int? = 600, program: Int = 4, metering: Int = 5, bias: Double = -0.7,
                  flash: Int = 16, whiteBalance: Int = 0, exposureMode: Int = 0, maxApertureAPEX: Double? = 4.97,
                  lens: String? = "Test 150-600mm", zoom: Double? = nil) -> [CFString: Any] {
    var exif: [CFString: Any] = [
        kCGImagePropertyExifDateTimeOriginal: date,
        kCGImagePropertyExifExposureTime: exposure,
        kCGImagePropertyExifFNumber: fNumber,
        kCGImagePropertyExifISOSpeedRatings: [iso],
        kCGImagePropertyExifFocalLength: focal,
        kCGImagePropertyExifExposureProgram: program,
        kCGImagePropertyExifMeteringMode: metering,
        kCGImagePropertyExifExposureBiasValue: bias,
        kCGImagePropertyExifFlash: flash,
        kCGImagePropertyExifWhiteBalance: whiteBalance,
        kCGImagePropertyExifExposureMode: exposureMode
    ]
    if let subsec { exif[kCGImagePropertyExifSubsecTimeOriginal] = subsec }
    if let focal35 { exif[kCGImagePropertyExifFocalLenIn35mmFilm] = focal35 }
    if let maxApertureAPEX { exif[kCGImagePropertyExifMaxApertureValue] = maxApertureAPEX }
    if let lens { exif[kCGImagePropertyExifLensModel] = lens }
    if let zoom { exif[kCGImagePropertyExifDigitalZoomRatio] = zoom }
    return [
        kCGImagePropertyExifDictionary: exif,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: make, kCGImagePropertyTIFFModel: model] as [CFString: Any]
    ]
}

final class LearnExifTests: XCTestCase {
    func testReadsEveryStandardSetting() throws {
        let shot = try XCTUnwrap(LearnExifReader.shot(from: exif(), ref: .file("a.jpg"), format: .rawPlusJPEG, catalog: nil))
        XCTAssertEqual(shot.camera.family, .omSystem)
        XCTAssertEqual(shot.camera.name, "OM System TEST-1")
        XCTAssertEqual(shot.camera.key, "OM DIGITAL SOLUTIONS|TEST-1")
        XCTAssertEqual(shot.localHour, 7)
        XCTAssertNotNil(shot.date)
        XCTAssertEqual(shot.exposureTime ?? 0, 0.001, accuracy: 1e-9)
        XCTAssertEqual(shot.fNumber, 6.3)
        XCTAssertEqual(shot.iso, 3200)
        XCTAssertEqual(shot.focalLength35, 600)
        XCTAssertEqual(shot.cropFactor ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(shot.equivalentFocal, 600)
        XCTAssertEqual(shot.program, .shutterPriority)
        XCTAssertEqual(shot.metering, .pattern)
        XCTAssertEqual(shot.exposureBias, -0.7)
        XCTAssertEqual(shot.flashFired, false, "16 = did not fire, auto mode")
        XCTAssertEqual(shot.whiteBalanceManual, false)
        XCTAssertFalse(shot.bracketed)
        XCTAssertEqual(shot.maxAperture, 5.6, "APEX 4.97 is f/5.6")
        XCTAssertEqual(shot.lens, "Test 150-600mm")
        XCTAssertEqual(shot.format, .rawPlusJPEG)
    }

    func testFlashBracketAndManualWhiteBalance() throws {
        let shot = try XCTUnwrap(LearnExifReader.shot(from: exif(flash: 25, whiteBalance: 1, exposureMode: 2), ref: nil,
                                                      format: .jpeg, catalog: nil))
        XCTAssertEqual(shot.flashFired, true, "bit 0 set")
        XCTAssertEqual(shot.whiteBalanceManual, true)
        XCTAssertTrue(shot.bracketed)
    }

    func testPhonesNormalProgramCountsAsAuto() throws {
        let shot = try XCTUnwrap(LearnExifReader.shot(from: exif(make: "Apple", model: "iPhone Test", program: 2, zoom: 2.0),
                                                      ref: nil, format: .heif, catalog: nil))
        XCTAssertEqual(shot.camera.family, .iPhone)
        XCTAssertEqual(shot.camera.name, "iPhone Test")
        XCTAssertEqual(shot.program, .auto)
        XCTAssertEqual(shot.digitalZoom, 2.0)
    }

    func testNoCameraDetailsIsNoShot() {
        let properties: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifExposureTime: 0.01] as [CFString: Any]]
        XCTAssertNil(LearnExifReader.shot(from: properties, ref: nil, format: .jpeg, catalog: nil))
    }

    func testDamagedValuesAreIgnored() throws {
        let shot = try XCTUnwrap(LearnExifReader.shot(from: exif(exposure: -1, fNumber: 0, bias: 99, maxApertureAPEX: -3),
                                                      ref: nil, format: .jpeg, catalog: nil))
        XCTAssertNil(shot.exposureTime)
        XCTAssertNil(shot.fNumber)
        XCTAssertNil(shot.exposureBias)
        XCTAssertNil(shot.maxAperture)
    }

    func testReadsAJPEGFileHeaderAndItsFirstBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnExif-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("P1.JPG")
        try writeJPEG(to: url, properties: exif())
        let fromFile = try XCTUnwrap(LearnExifReader.shot(fileAt: url, ref: .file("P1.JPG"), format: .jpeg))
        XCTAssertEqual(fromFile.iso, 3200)
        XCTAssertEqual(fromFile.program, .shutterPriority)
        let data = try Data(contentsOf: url)
        let fromBytes = try XCTUnwrap(LearnExifReader.shot(fromData: data.prefix(64 * 1024), ref: nil, format: .jpeg))
        XCTAssertEqual(fromBytes.iso, 3200, "the details sit in the first bytes of a JPEG")
    }

    func testHourAndFormats() {
        XCTAssertEqual(LearnExifReader.hour(fromEXIF: "2026:05:01 23:59:59"), 23)
        XCTAssertNil(LearnExifReader.hour(fromEXIF: "garbage"))
        XCTAssertEqual(LearnFileFormat.from(extensions: ["ORF", "JPG"]), .rawPlusJPEG)
        XCTAssertEqual(LearnFileFormat.from(extensions: ["dng"]), .raw)
        XCTAssertEqual(LearnFileFormat.from(extensions: ["HEIC"]), .heif)
        XCTAssertEqual(LearnFileFormat.from(extensions: ["jpg"]), .jpeg)
    }

    func testSensorSizesAndText() {
        XCTAssertEqual(LearnSensorSize.from(cropFactor: 1), .fullFrame)
        XCTAssertEqual(LearnSensorSize.from(cropFactor: 1.53), .apsc)
        XCTAssertEqual(LearnSensorSize.from(cropFactor: 2), .microFourThirds)
        XCTAssertEqual(LearnSensorSize.from(cropFactor: 2.7), .oneInch)
        XCTAssertEqual(LearnSensorSize.from(cropFactor: 6), .small)
        XCTAssertLessThan(LearnSensorSize.microFourThirds.diffractionFNumber, LearnSensorSize.fullFrame.diffractionFNumber)
        XCTAssertEqual(LearnSensorSize.noiseStops(cropFactor: 2), 2, accuracy: 1e-9)
        XCTAssertEqual(LearnText.shutter(1.0 / 250), "1/250 s")
        XCTAssertEqual(LearnText.shutter(2), "2 s")
        XCTAssertEqual(LearnText.shutter(0.5), "0.5 s")
        XCTAssertEqual(LearnText.percent(0.256), "26%")
        XCTAssertEqual(LearnText.percent(0.001), "under 1%")
        XCTAssertEqual(LearnText.photos(1), "1 photo")
        XCTAssertEqual(LearnText.fNumber(5.6), "f/5.6")
        XCTAssertEqual(LearnText.fNumber(8), "f/8")
    }

    private func writeJPEG(to url: URL, properties: [CFString: Any]) throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        }
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}

final class LearnProfileBuilderTests: XCTestCase {
    func testAggregatesFromSyntheticEXIF() throws {
        var builder = LearnProfileBuilder()
        let samples = [exif(exposure: 1.0 / 250), exif(exposure: 1.0 / 2000, program: 3), exif(exposure: 1.0 / 30, iso: 200, bias: 0)]
        for properties in samples {
            builder.add(try XCTUnwrap(LearnExifReader.shot(from: properties, ref: nil, format: .jpeg, catalog: nil)))
        }
        let profile = builder.finish(updated: nil)
        let camera = try XCTUnwrap(profile.cameras.first)
        XCTAssertEqual(profile.photosRead, 3)
        XCTAssertEqual(camera.photos, 3)
        XCTAssertEqual(camera.shutter[LearnBins.index(1.0 / 250, edges: LearnBins.shutter)], 1)
        XCTAssertEqual(camera.shutter[1], 1, "1/2000 s")
        XCTAssertEqual(camera.programCount(.shutterPriority), 2)
        XCTAssertEqual(camera.programCount(.aperturePriority), 1)
        XCTAssertEqual(camera[.biasUsed], 2)
        XCTAssertEqual(camera[.withBias], 3)
        XCTAssertEqual(camera[.longLens], 3, "600 mm equivalent")
        XCTAssertEqual(camera[.longLensSlow], 2, "1/250 s and 1/30 s")
        XCTAssertEqual(camera[.dimSlow], 1)
        XCTAssertEqual(camera[.dimBaseISO], 1)
        XCTAssertEqual(camera[.jpegOnly], 3)
        XCTAssertEqual(camera.hours[7], 3)
        XCTAssertEqual(camera[.goldenHours], 3)
        XCTAssertEqual(camera.maxFocal, 600)
        XCTAssertEqual(camera.cropFactor ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(camera.sensor, .microFourThirds)
        XCTAssertEqual(camera.lenses, ["Test 150-600mm": 3])
        XCTAssertEqual(camera.fastestExposure ?? 0, 1.0 / 2000, accuracy: 1e-12)
        XCTAssertEqual(camera[.analyzed], 0, "no Cull analysis: no Cull counts")
    }

    func testCullSignalsAndDecisionsAreCounted() throws {
        let profile = learnProfile(10) { index, shot in
            shot.focalLength35 = 400
            shot.exposureTime = 1.0 / 200
            shot.exposureBias = 0
            shot.decision = index < 4 ? .keep : (index < 8 ? .reject : .undecided)
            analysed(&shot) {
                $0.blurred = index < 3
                $0.subjectFound = true
                $0.tinySubject = index < 5
                $0.missedFocus = index < 2
                $0.clippedHighlights = index == 9
                $0.animal = true
            }
        }
        XCTAssertEqual(profile[.analyzed], 10)
        XCTAssertEqual(profile[.longLensSlowAnalyzed], 10)
        XCTAssertEqual(profile[.longLensSlowBlurred], 3)
        XCTAssertEqual(profile[.tiny], 5)
        XCTAssertEqual(profile[.tinyMissedFocus], 2)
        XCTAssertEqual(profile[.tinyLongLens], 5)
        XCTAssertEqual(profile[.clippedNoBias], 1)
        XCTAssertEqual(profile[.animalFrames], 10)
        XCTAssertEqual(profile[.decided], 8)
        XCTAssertEqual(profile[.kept], 4)
        XCTAssertEqual(profile.examples(.longLensSlowBlurred).count, 3)
        XCTAssertEqual(profile.examples(.tiny).count, 5)
    }

    func testBurstsFromCaptureTimes() {
        // Runs of 25, then 3, then a single frame.
        var dates: [Date] = []
        let base = Date(timeIntervalSince1970: 1_790_000_000)
        for index in 0..<25 { dates.append(base.addingTimeInterval(Double(index) * 0.1)) }
        for index in 0..<3 { dates.append(base.addingTimeInterval(100 + Double(index) * 0.2)) }
        dates.append(base.addingTimeInterval(200))
        let profile = learnProfile(dates.count) { index, shot in
            shot.date = dates[index]
            shot.decision = index == 0 ? .keep : .reject
        }
        XCTAssertEqual(profile[.bursts], 2)
        XCTAssertEqual(profile[.burstFrames], 28)
        XCTAssertEqual(profile.maxBurst, 25)
        XCTAssertEqual(profile[.longBursts], 1)
        XCTAssertEqual(profile[.longBurstDecided], 25)
        XCTAssertEqual(profile[.longBurstKept], 1)
        XCTAssertEqual(profile.burstLengths[LearnBins.index(25, edges: LearnBins.burst)], 1)
        XCTAssertEqual(profile.burstLengths[0], 1, "2–3 frames")
    }

    func testMergingEqualsBuildingTogether() throws {
        func shots(_ range: Range<Int>) -> [LearnShot] {
            range.map { index in
                var shot = LearnShot(ref: .file("T/\(index)"), camera: learnOM)
                shot.exposureTime = index % 2 == 0 ? 1.0 / 500 : 1.0 / 60
                shot.iso = index % 3 == 0 ? 6400 : 400
                shot.localHour = index % 24
                shot.program = .aperturePriority
                return shot
            }
        }
        var all = LearnProfileBuilder()
        shots(0..<40).forEach { all.add($0) }
        var first = LearnProfileBuilder()
        shots(0..<15).forEach { first.add($0) }
        var second = LearnProfileBuilder()
        shots(15..<40).forEach { second.add($0) }
        let together = all.finish(updated: nil)
        let merged = first.finish(updated: nil).merged(with: second.finish(updated: nil))
        let a = try XCTUnwrap(together.cameras.first)
        let b = try XCTUnwrap(merged.cameras.first)
        XCTAssertEqual(a.photos, b.photos)
        XCTAssertEqual(a.shutter, b.shutter)
        XCTAssertEqual(a.iso, b.iso)
        XCTAssertEqual(a.hours, b.hours)
        XCTAssertEqual(a.counts, b.counts)
        XCTAssertEqual(a.programs, b.programs)
        XCTAssertEqual(merged.photosRead, 40)
    }

    func testProfileIsSavedAsCountsOnly() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnStore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LearnStore(directory: directory)
        let profile = learnProfile(30) { index, shot in shot.iso = 100 * (index + 1); shot.exposureTime = 0.01 }
        var whole = LearnProfile()
        whole.cameras = [profile]
        whole.photosRead = 30
        store.update { $0.photos = whole }
        store.markRead(["A/L0/001", "B/L0/001"])
        let reloaded = LearnStore(directory: directory)
        XCTAssertEqual(reloaded.load().photos, whole)
        XCTAssertTrue(reloaded.hasRead("A/L0/001"))
        XCTAssertFalse(reloaded.hasRead("C/L0/001"))
        XCTAssertEqual(reloaded.readCount, 2)
        let saved = try String(contentsOf: directory.appendingPathComponent("profile.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains("A/L0/001"), "identifiers are kept only as fingerprints")
        reloaded.reset()
        XCTAssertEqual(LearnStore(directory: directory).load().photos.photosRead, 0)
        XCTAssertEqual(LearnStore(directory: directory).readCount, 0)
    }

    /// A profile saved by an older version still loads; the library is then read again from the start
    /// (fingerprints and counted shots too), so the newer counts fill.
    func testOlderProfileLoadsAndIsReadAgain() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnStore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertGreaterThan(LearnProfile.currentVersion, 1)
        let old = LearnStore(directory: directory)
        var whole = LearnProfile()
        whole.version = 1
        whole.cameras = [learnProfile(12) { _, shot in shot.iso = 400 }]
        whole.photosRead = 12
        old.update { $0.photos = whole; $0.libraryPhotoCount = 50 }
        old.markRead(["A/L0/001"])
        old.markCountedShots([7])
        // The saved file is a version 1 profile, and it decodes.
        let data = try Data(contentsOf: directory.appendingPathComponent("profile.json"))
        let decoded = try JSONDecoder().decode(LearnStore.State.self, from: data)
        XCTAssertEqual(decoded.photos.version, 1)
        XCTAssertEqual(decoded.photos.photosRead, 12)
        // A new run: asked first whether a photo was read, it starts again.
        let reloaded = LearnStore(directory: directory)
        XCTAssertFalse(reloaded.hasRead("A/L0/001"), "read again from the start")
        XCTAssertEqual(reloaded.readCount, 0)
        XCTAssertEqual(reloaded.countedShotCount, 0)
        XCTAssertEqual(reloaded.load().photos.version, LearnProfile.currentVersion)
        XCTAssertEqual(reloaded.load().photos.photosRead, 0)
        XCTAssertTrue(reloaded.load().photos.cameras.isEmpty)
        // Saved again, it stays.
        reloaded.update { $0.photos.photosRead = 3 }
        XCTAssertEqual(LearnStore(directory: directory).load().photos.photosRead, 3)
    }

    func testFilesKeptInThisAppAreReadWithTheirVideos() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LearnFiles-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("Test Camera/100TEST")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 24)).image { _ in }
        for index in 0..<3 {
            let url = folder.appendingPathComponent("P\(index).JPG")
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), exif(iso: 800 * (index + 1)) as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
        }
        // A RAW beside the first JPEG makes it one RAW+JPEG shot.
        try Data([0x49, 0x49]).write(to: folder.appendingPathComponent("P0.ORF"))
        try Data([0]).write(to: folder.appendingPathComponent("V1.MP4"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnFilesCull-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = LearnScanner.readAppFiles(root: root, analyses: CullAnalysisCache(directory: directory),
                                                decisions: CullDecisionStore(directory: directory))
        let camera = try XCTUnwrap(profile.cameras.first)
        XCTAssertEqual(camera.photos, 3)
        XCTAssertEqual(camera.photosInApp, 3)
        XCTAssertEqual(camera.videos, 1)
        XCTAssertEqual(camera[.rawPlusJPEG], 1)
        XCTAssertEqual(camera[.jpegOnly], 2)
    }
}

/// A synthetic manual: a title page naming the camera, then pages with headings.
func makeLearnTestPDF(title: String, pages: [String], to url: URL) throws {
    let bounds = CGRect(x: 0, y: 0, width: 300, height: 400)
    let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
        let font: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14)]
        context.beginPage()
        (title as NSString).draw(at: CGPoint(x: 20, y: 40), withAttributes: font)
        for text in pages {
            context.beginPage()
            (text as NSString).draw(in: CGRect(x: 20, y: 40, width: 260, height: 300), withAttributes: font)
        }
    }
    try data.write(to: url)
}

final class LearnManualTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnManuals-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let yourBody = LearnCamera(key: "TEST MAKER|TEST-1 MARK II", name: "Test Maker TEST-1 Mark II", family: .omSystem)
    private let otherBody = LearnCamera(key: "TEST MAKER|TEST-1", name: "Test Maker TEST-1", family: .omSystem)

    func testAddMatchesTheCameraAndKeepsACopy() throws {
        let source = directory.appendingPathComponent("picked.pdf")
        try makeLearnTestPDF(title: "TEST-1 Mark II Instruction Manual",
                             pages: ["Getting started", "Exposure compensation and metering", "Pro Capture takes frames before the full press"],
                             to: source)
        let library = LearnManualLibrary(directory: directory.appendingPathComponent("Manuals"))
        let added = try library.add(from: source, yourCameras: [otherBody, yourBody], catalog: nil)
        XCTAssertEqual(added.suggestion, yourBody, "the longest matching name wins")
        XCTAssertNil(added.manual.cameraKey, "not assigned until you confirm")
        XCTAssertEqual(added.manual.pageCount, 4)
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.fileURL(of: added.manual).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "the picked file is not moved")

        library.assign(added.manual.id, to: yourBody)
        library.setLastPage(added.manual.id, page: 3)
        XCTAssertTrue(library.toggleBookmark(added.manual.id, page: 2))
        XCTAssertTrue(library.toggleBookmark(added.manual.id, page: 1))
        XCTAssertFalse(library.toggleBookmark(added.manual.id, page: 2))

        let reloaded = LearnManualLibrary(directory: directory.appendingPathComponent("Manuals"))
        let manual = try XCTUnwrap(reloaded.manual(for: yourBody))
        XCTAssertEqual(manual.lastPage, 3)
        XCTAssertEqual(manual.bookmarks, [1])
        XCTAssertNil(reloaded.manual(for: LearnCamera(key: "X|Y", name: "Other", family: .other)))

        reloaded.remove(manual.id)
        XCTAssertTrue(reloaded.manuals().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reloaded.fileURL(of: manual).path), "the app's copy is removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "the file in Files is not touched")
    }

    func testSearchFindsThePage() throws {
        let source = directory.appendingPathComponent("manual.pdf")
        try makeLearnTestPDF(title: "Test manual", pages: ["ISO settings", "Snap Focus distance", "More about snap focus"], to: source)
        let document = try XCTUnwrap(PDFDocument(url: source))
        let hits = LearnManualSearch.search(document, for: "snap focus")
        XCTAssertEqual(hits.map(\.page), [2, 3], "case-insensitive, every page")
        XCTAssertTrue(hits[0].snippet.localizedCaseInsensitiveContains("snap focus"))
        XCTAssertEqual(LearnManualSearch.firstPage(document, for: "ISO"), 1)
        XCTAssertTrue(LearnManualSearch.search(document, for: "   ").isEmpty)
        XCTAssertTrue(LearnManualSearch.search(document, for: "live composite").isEmpty)
    }

    func testNotAPDFIsRefused() throws {
        let source = directory.appendingPathComponent("not.pdf")
        try Data("hello".utf8).write(to: source)
        let library = LearnManualLibrary(directory: directory.appendingPathComponent("Manuals"))
        XCTAssertThrowsError(try library.add(from: source, catalog: nil)) { error in
            XCTAssertEqual(error as? LearnManualError, .notPDF)
        }
        XCTAssertTrue(library.manuals().isEmpty)
    }

    func testMatcher() {
        let candidates = LearnManualMatcher.candidates(yourCameras: [otherBody, yourBody], catalog: nil)
        XCTAssertEqual(LearnManualMatcher.suggest(text: "Manual for the TEST-1", candidates: candidates), otherBody)
        XCTAssertEqual(LearnManualMatcher.suggest(text: "TEST-1 MARK II manual", candidates: candidates), yourBody)
        XCTAssertNil(LearnManualMatcher.suggest(text: "A cookbook", candidates: candidates))
        XCTAssertNil(LearnManualMatcher.suggest(text: "CONTEST-12", candidates: candidates), "whole words only")
        XCTAssertEqual(LearnManualMatcher.normalized("OM-1 Mark II"), "OM 1 MARK II")
    }

    func testCatalogCamerasAreSuggestedToo() throws {
        guard let catalog = CameraCatalog.shared, let pair = catalog.allModels.first(where: { $0.model.name.count >= 4 }) else {
            throw XCTSkip("catalog not bundled in this test host")
        }
        let (brand, model) = (pair.brand, pair.model)
        let candidates = LearnManualMatcher.candidates(yourCameras: [], catalog: catalog)
        let found = LearnManualMatcher.suggest(text: "\(brand.name) \(model.name) user guide", candidates: candidates)
        XCTAssertEqual(found?.name.hasSuffix(model.name), true)
    }
}

/// Learn's wording follows the app's rules: plain, honest about being offline.
@MainActor
final class LearnWordingTests: XCTestCase {
    func testWording() {
        XCTAssertTrue(LearnWording.noManualsMessage.contains("never goes online"))
        XCTAssertEqual(LearnWording.summary(photos: 1240, cameras: 3), "1,240 photos from 3 cameras")
        XCTAssertEqual(LearnWording.reading(LearnScanProgress(done: 340, total: 1500)), "Reading photo details: 340 of 1,500")
        var result = LearnScanResult()
        result.photosAllowed = true
        result.photosRead = 1200
        result.skippedInCloud = 30
        result.remaining = 800
        XCTAssertEqual(LearnWording.result(result),
                       "Read 1,200 photos from Photos · 30 only in iCloud left out (this app never downloads) · 800 still to read.")
        XCTAssertEqual(SettingsCatalog.search("manual").first?.id, "learn")
    }

    func testSampleProfileGivesTipsInEveryKind() {
        let set = LearnTipEngine.evaluate(LearnSamples.sampleProfile())
        XCTAssertEqual(set.next.count, 3)
        XCTAssertFalse(set.goingWell.isEmpty)
    }
}

/// The manual reader never leaves the app: web links are taken out, the text menu keeps Copy only, and a
/// tapped link is handled (ignored) by the reader instead of PDFKit opening it.
@MainActor
final class LearnReaderOfflineTests: XCTestCase {
    func testWebLinksAreRemovedAndPageLinksKept() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LearnLinks-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try makeLearnTestPDF(title: "Test manual", pages: ["One", "Two"], to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(document.page(at: 1))
        var components = URLComponents()
        components.scheme = "https"
        components.host = "manual.invalid"
        let web = try XCTUnwrap(components.url)
        let byURL = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
        byURL.url = web
        let byAction = PDFAnnotation(bounds: CGRect(x: 10, y: 40, width: 50, height: 20), forType: .link, withProperties: nil)
        byAction.action = PDFActionURL(url: web)
        let toPage = PDFAnnotation(bounds: CGRect(x: 10, y: 70, width: 50, height: 20), forType: .link, withProperties: nil)
        toPage.action = PDFActionGoTo(destination: PDFDestination(page: try XCTUnwrap(document.page(at: 2)), at: .zero))
        [byURL, byAction, toPage].forEach(page.addAnnotation)
        XCTAssertEqual(LearnPDFLinks.removeWebLinks(from: document), 2)
        XCTAssertEqual(page.annotations.count, 1)
        XCTAssertTrue(page.annotations.first?.action is PDFActionGoTo, "links to other pages stay")
    }

    func testTextMenuKeepsOnlyCopy() {
        XCTAssertEqual(LearnOfflinePDFView.allowedActions, ["copy:", "selectAll:"])
        let view = LearnOfflinePDFView()
        for name in ["_define:", "_share:", "_translate:", "_lookup:", "_searchWeb:", "paste:", "cut:"] {
            XCTAssertFalse(view.canPerformAction(NSSelectorFromString(name), withSender: nil), name)
        }
    }

    func testTappedLinksAreHandledByTheReader() {
        XCTAssertTrue(LearnPDFView.Coordinator.instancesRespond(to: #selector(PDFViewDelegate.pdfViewWillClick(onLink:with:))),
                      "without it PDFKit opens the address outside the app")
    }
}

/// A RAW and a JPEG of one shot count once.
final class LearnRAWPairTests: XCTestCase {
    func testPhotosItemsOfOneShotAreOneUnitReadThroughTheJPEG() {
        let base = Date(timeIntervalSince1970: 1_790_000_000)
        let infos = [
            CullPhotosAssetInfo(identifier: "raw", filename: "P1010001.ORF", creationDate: base, hasAlternateRAW: false),
            CullPhotosAssetInfo(identifier: "jpeg", filename: "P1010001.JPG", creationDate: base.addingTimeInterval(0.2), hasAlternateRAW: false),
            CullPhotosAssetInfo(identifier: "other", filename: "P1010002.JPG", creationDate: base.addingTimeInterval(5), hasAlternateRAW: false),
            CullPhotosAssetInfo(identifier: "same-name-later", filename: "P1010001.ORF", creationDate: base.addingTimeInterval(600), hasAlternateRAW: false),
            CullPhotosAssetInfo(identifier: "one-item", filename: "P1010003.JPG", creationDate: base, hasAlternateRAW: true)
        ]
        let units = LearnScanner.pairUnits(infos)
        XCTAssertEqual(units.count, 4, "RAW + JPEG of one shot: one unit")
        let pair = units.first { $0.members.count == 2 }
        XCTAssertEqual(pair.map { infos[$0.primary].identifier }, "jpeg", "the JPEG is read")
        XCTAssertEqual(Set(pair?.members.map { infos[$0].identifier } ?? []), ["raw", "jpeg"])
        XCTAssertEqual(units.reduce(0) { $0 + $1.members.count }, infos.count, "every item is marked read")
    }

    func testHalvesReadInDifferentBatchesCountOnce() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnHalves-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LearnStore(directory: directory)
        let base = Date(timeIntervalSince1970: 1_790_000_000.4)
        let jpeg = CullPhotosAssetInfo(identifier: "jpeg", filename: "P1010001.JPG", creationDate: base, hasAlternateRAW: false)
        let raw = CullPhotosAssetInfo(identifier: "raw", filename: "P1010001.ORF", creationDate: base.addingTimeInterval(0.8),
                                      hasAlternateRAW: false)
        let sameNameLater = CullPhotosAssetInfo(identifier: "later", filename: "P1010001.ORF",
                                                creationDate: base.addingTimeInterval(600), hasAlternateRAW: false)
        let other = CullPhotosAssetInfo(identifier: "other", filename: "P1010002.ORF", creationDate: base, hasAlternateRAW: false)

        // Tonight's batch reads the JPEG and counts it (as the scanner does after reading a shot).
        let first = LearnScanner.unitsToRead([jpeg], store: store)
        XCTAssertEqual(first.units.count, 1)
        XCTAssertTrue(first.otherHalves.isEmpty)
        store.markCountedShots(first.units.flatMap { $0.members.compactMap { LearnScanner.shotKey([jpeg][$0]) } })

        // Tomorrow's batch, from a fresh store on the same folder (the app was closed in between).
        let later = LearnStore(directory: directory)
        let second = LearnScanner.unitsToRead([raw, sameNameLater, other], store: later)
        XCTAssertEqual(second.otherHalves, ["raw"], "the RAW of a JPEG counted last night is not counted again")
        XCTAssertEqual(Set(second.units.map { [raw, sameNameLater, other][$0.primary].identifier }), ["later", "other"],
                       "another shot with the same name, or another name, still counts")
        // An item that holds both halves never matches.
        let oneItem = CullPhotosAssetInfo(identifier: "one", filename: "P1010001.JPG", creationDate: base, hasAlternateRAW: true)
        XCTAssertNil(LearnScanner.shotKey(oneItem))
        XCTAssertTrue(LearnScanner.unitsToRead([oneItem], store: later).otherHalves.isEmpty)
    }

    func testCountedShotsAreBoundedAndForgottenOnReset() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnHalves-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LearnStore(directory: directory)
        let limit = LearnStore.countedShotLimit
        store.markCountedShots((0..<UInt64(limit)).map { $0 })
        store.markCountedShots([UInt64(limit), UInt64(limit) + 1])
        XCTAssertEqual(store.countedShotCount, limit)
        XCTAssertFalse(store.hasCountedShot(0), "the oldest are forgotten first")
        XCTAssertFalse(store.hasCountedShot(1))
        XCTAssertTrue(store.hasCountedShot(2))
        XCTAssertTrue(LearnStore(directory: directory).hasCountedShot(UInt64(limit) + 1), "kept on disk")
        store.reset()
        XCTAssertEqual(store.countedShotCount, 0)
        XCTAssertEqual(LearnStore(directory: directory).countedShotCount, 0)
    }

    func testFilesOfOneShotCountOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LearnPair-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("Cam/100TEST")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { _ in }
        let url = folder.appendingPathComponent("P1.JPG")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), exif() as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        try Data([0x49, 0x49]).write(to: folder.appendingPathComponent("P1.ORF"))
        let cull = FileManager.default.temporaryDirectory.appendingPathComponent("LearnPairCull-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cull) }
        let profile = LearnScanner.readAppFiles(root: root, analyses: CullAnalysisCache(directory: cull),
                                                decisions: CullDecisionStore(directory: cull))
        XCTAssertEqual(profile.photosRead, 1)
        XCTAssertEqual(profile.cameras.first?[.rawPlusJPEG], 1)
    }
}
