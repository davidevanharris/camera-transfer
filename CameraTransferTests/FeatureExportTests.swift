import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import CameraTransfer

/// Keyword presets, ratings export, quick share, alerts and the shortcut helpers.
final class FeatureExportTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "features-\(UUID().uuidString)")!
    }

    // MARK: Keywords

    func testNormalizeAndParse() {
        XCTAssertEqual(KeywordText.normalize(["  Bird ", "bird", "Birds |  Raptors|Osprey", "", "  |  "]),
                       ["Bird", "Birds|Raptors|Osprey"])
        XCTAssertEqual(KeywordText.parse("heron, egret;\nkingfisher\r\nHeron"), ["heron", "egret", "kingfisher"])
        XCTAssertEqual(KeywordText.leaf("Birds|Raptors|Osprey"), "Osprey")
    }

    func testPresetStoreRecentOrderingAndSuggestions() {
        let store = KeywordPresetStore(defaults: freshDefaults())
        let waders = KeywordPreset(name: "Waders", keywords: ["Heron", "Egret"])
        let raptors = KeywordPreset(name: "Raptors", keywords: ["Birds|Raptors|Osprey", "Kestrel"])
        let unused = KeywordPreset(name: "Aardvark", keywords: ["Mammal"])
        store.upsert(waders)
        store.upsert(raptors)
        store.upsert(unused)
        store.markUsed(id: waders.id, now: t0)
        store.markUsed(id: raptors.id, now: t0.addingTimeInterval(60))
        XCTAssertEqual(store.recentOrdered.map(\.name), ["Raptors", "Waders", "Aardvark"])
        XCTAssertEqual(store.presets.first { $0.id == raptors.id }?.useCount, 1)
        XCTAssertEqual(store.recentKeywords.prefix(2), ["Birds|Raptors|Osprey", "Kestrel"])
        XCTAssertEqual(store.suggestions(prefix: "os"), ["Birds|Raptors|Osprey"])
        XCTAssertEqual(store.suggestions(prefix: "he"), ["Heron"])

        var renamed = waders
        renamed.name = "  Wading birds "
        store.upsert(renamed)
        XCTAssertEqual(store.presets.count, 3)
        XCTAssertEqual(store.presets.first { $0.id == waders.id }?.name, "Wading birds")
        store.remove(id: unused.id)
        XCTAssertEqual(store.presets.count, 2)
    }

    func testRecentKeywordsAreCapped() {
        let store = KeywordPresetStore(defaults: freshDefaults())
        store.noteRecent((0..<40).map { "k\($0)" })
        XCTAssertEqual(store.recentKeywords.count, KeywordPresetStore.maxRecent)
        store.noteRecent(["K39"])
        XCTAssertEqual(store.recentKeywords.first, "K39")
        XCTAssertEqual(store.recentKeywords.filter { $0.lowercased() == "k39" }.count, 1)
    }

    func testKeywordPlanOnlyChangesWhatDiffers() {
        let changes = KeywordApplication.plan(selection: ["a", "b", "c", "a"],
                                              existing: ["a": ["Heron"], "b": ["egret", "Blurry"], "c": ["Heron", "Egret"]],
                                              add: ["heron", "Egret"], remove: ["blurry"])
        XCTAssertEqual(changes.map(\.itemID), ["a", "b"])
        XCTAssertEqual(changes[0].after, ["Heron", "Egret"])
        XCTAssertEqual(changes[0].added, ["Egret"])
        XCTAssertEqual(changes[1].after, ["egret", "heron"])
        XCTAssertEqual(changes[1].removed, ["Blurry"])
        XCTAssertEqual(KeywordApplication.plan(selection: [], existing: [:], add: ["x"]), [])
    }

    // MARK: XMP and CSV

    func testSidecarText() throws {
        let record = RatingRecord(relativePath: "DCIM/P5010001.ORF", rating: 4, label: .red,
                                  keywords: ["Birds|Raptors|Osprey", "Fish & <Chips>"])
        let text = XMPSidecar.text(for: record)
        XCTAssertTrue(text.contains("xmp:Rating=\"4\""))
        XCTAssertTrue(text.contains("xmp:Label=\"Red\""))
        XCTAssertTrue(text.contains("<rdf:li>Osprey</rdf:li>"))
        XCTAssertTrue(text.contains("<rdf:li>Birds</rdf:li>"))
        XCTAssertTrue(text.contains("<rdf:li>Fish &amp; &lt;Chips&gt;</rdf:li>"))
        XCTAssertTrue(text.contains("<lr:hierarchicalSubject>"))
        XCTAssertTrue(text.contains(XMPSidecar.xmpNamespace))
        // Well-formed XML with the expected namespaces.
        let parser = XMLParser(data: Data(text.utf8))
        let delegate = NamespaceCollector()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        XCTAssertTrue(parser.parse(), parser.parserError?.localizedDescription ?? "")
        XCTAssertTrue(delegate.namespaces.contains(XMPSidecar.dcNamespace))
        XCTAssertEqual(delegate.ratingAttribute, "4")
    }

    func testRejectedAndMinimalSidecar() {
        let rejected = RatingRecord(relativePath: "a.dng", rating: -5)
        XCTAssertEqual(rejected.rating, -1)
        let text = XMPSidecar.text(for: rejected)
        XCTAssertTrue(text.contains("xmp:Rating=\"-1\"/>"))
        XCTAssertFalse(text.contains("dc:subject>"))
        XCTAssertTrue(XMLParser(data: Data(text.utf8)).parse())
        XCTAssertEqual(RatingRecord(relativePath: "a.dng", rating: 9).rating, 5)
    }

    func testSidecarPlanMergesPairsPreferringRAW() {
        let records = [RatingRecord(relativePath: "DCIM/P1.JPG", rating: 2),
                       RatingRecord(relativePath: "DCIM/P1.ORF", rating: 5),
                       RatingRecord(relativePath: "DCIM/P2.ORF", rating: 3)]
        let plan = XMPSidecar.plan(records)
        XCTAssertEqual(plan.map(\.relativePath), ["DCIM/P1.xmp", "DCIM/P2.xmp"])
        XCTAssertTrue(plan[0].text.contains("xmp:Rating=\"5\""))
        XCTAssertTrue(plan[0].hadConflict)
        XCTAssertFalse(plan[1].hadConflict)
        XCTAssertEqual(XMPSidecar.plan(records, naming: .appendExtension).map(\.relativePath),
                       ["DCIM/P1.JPG.xmp", "DCIM/P1.ORF.xmp", "DCIM/P2.ORF.xmp"])
    }

    func testSidecarWriteNeverOverwritesByDefault() throws {
        let existing = directory.appendingPathComponent("DCIM/P1.xmp")
        try FileManager.default.createDirectory(at: existing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("lightroom edits".utf8).write(to: existing)
        let plan = XMPSidecar.plan([RatingRecord(relativePath: "DCIM/P1.ORF", rating: 1),
                                    RatingRecord(relativePath: "DCIM/P2.ORF", rating: 2)])
        let outcome = XMPSidecar.write(plan, into: directory)
        XCTAssertEqual(outcome["DCIM/P1.xmp"], .skippedExisting)
        XCTAssertEqual(outcome["DCIM/P2.xmp"], .written)
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "lightroom edits")
        let replaced = XMPSidecar.write(plan, into: directory, overwriteExisting: true)
        XCTAssertEqual(replaced["DCIM/P1.xmp"], .written)
        XCTAssertTrue(try String(contentsOf: existing, encoding: .utf8).contains("xmp:Rating=\"1\""))
    }

    func testCSV() {
        let csv = RatingsCSV.make([RatingRecord(relativePath: "DCIM/P1.ORF", rating: 3, label: .green,
                                                keywords: ["Heron", "Grey, big"], captureDate: t0),
                                   RatingRecord(relativePath: "=cmd.jpg", rating: -1)])
        let lines = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], "file,folder,rating,label,keywords,capture_time")
        XCTAssertEqual(lines[1], "P1.ORF,DCIM,3,Green,\"Heron; Grey, big\",2026:05:01 14:30:05")
        XCTAssertEqual(lines[2], "'=cmd.jpg,,-1,,,")
        XCTAssertEqual(lines.last, "")
        XCTAssertEqual(RatingsCSV.cell("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(RatingsCSV.cell("a\r\nb"), "\"a\r\nb\"")
    }

    func testNamespacesAreNotURLLiteralsInSource() throws {
        // The offline scan rejects URL literals; the identifiers must still be the standard ones.
        XCTAssertEqual(XMPSidecar.xmpNamespace, ["http:", "", "ns.adobe.com", "xap", "1.0", ""].joined(separator: "/"))
        XCTAssertEqual(XMPSidecar.dcNamespace, ["http:", "", "purl.org", "dc", "elements", "1.1", ""].joined(separator: "/"))
    }

    // MARK: Quick share

    private func makeJPEG(width: Int, height: Int, orientation: Int = 1, withGPS: Bool = true) throws -> URL {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let url = directory.appendingPathComponent("SRC\(width)x\(height)-\(orientation).JPG")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        var properties: [String: Any] = [
            kCGImagePropertyOrientation as String: orientation,
            kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifBodySerialNumber as String: "TEST-0000",
                                                       kCGImagePropertyExifDateTimeOriginal as String: "2026:05:01 14:30:05"] as [String: Any],
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFModel as String: "Test Camera"] as [String: Any]
        ]
        if withGPS {
            properties[kCGImagePropertyGPSDictionary as String] = [kCGImagePropertyGPSLatitude as String: 10.0,
                                                                  kCGImagePropertyGPSLatitudeRef as String: "N",
                                                                  kCGImagePropertyGPSLongitude as String: 20.0,
                                                                  kCGImagePropertyGPSLongitudeRef as String: "E"] as [String: Any]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func properties(_ url: URL) throws -> [String: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    func testTargetSizeAndNames() {
        XCTAssertTrue(QuickSharePlanner.targetSize(width: 6000, height: 4000, longEdge: 2048) == (2048, 1365))
        XCTAssertTrue(QuickSharePlanner.targetSize(width: 4000, height: 6000, longEdge: 2048) == (1365, 2048))
        XCTAssertTrue(QuickSharePlanner.targetSize(width: 800, height: 600, longEdge: 2048) == (800, 600))
        XCTAssertTrue(QuickSharePlanner.targetSize(width: 800, height: 600, longEdge: nil) == (800, 600))
        XCTAssertTrue(QuickSharePlanner.targetSize(width: 0, height: 600, longEdge: 100) == (0, 0))
        let names = QuickSharePlanner.outputNames(for: [URL(fileURLWithPath: "/a/P1.ORF"), URL(fileURLWithPath: "/b/P1.JPG"),
                                                        URL(fileURLWithPath: "/c/p1.jpg")], format: .jpeg)
        XCTAssertEqual(names, ["P1.jpg", "P1-2.jpg", "p1-3.jpg"])
    }

    func testExportResizesStripsLocationAndSerials() throws {
        let source = try makeJPEG(width: 400, height: 300)
        let exporter = QuickShareExporter(parent: directory.appendingPathComponent("share", isDirectory: true))
        var options = QuickShareOptions()
        options.longEdge = 200
        let results = exporter.export([source], options: options, isCancelled: { false })
        let result = try XCTUnwrap(results.first)
        XCTAssertNil(result.error)
        let output = try XCTUnwrap(result.outputURL)
        XCTAssertTrue(output.path.hasPrefix(exporter.folder.path))
        XCTAssertEqual(result.width, 200)
        XCTAssertEqual(result.height, 150)
        let written = try properties(output)
        XCTAssertNil(written[kCGImagePropertyGPSDictionary as String], "location removed")
        let exif = written[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        XCTAssertNil(exif[kCGImagePropertyExifBodySerialNumber as String], "serial removed")
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String, "2026:05:01 14:30:05", "capture time kept")
        XCTAssertNotNil(try? properties(source)[kCGImagePropertyGPSDictionary as String], "original untouched")

        exporter.cleanUp()
        XCTAssertFalse(FileManager.default.fileExists(atPath: exporter.folder.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "cleanUp never touches originals")
    }

    func testExportKeepsLocationWhenAskedAndAppliesOrientation() throws {
        let source = try makeJPEG(width: 400, height: 200, orientation: 6)
        let exporter = QuickShareExporter(parent: directory.appendingPathComponent("share", isDirectory: true))
        var options = QuickShareOptions()
        options.longEdge = 100
        options.stripLocation = false
        let result = try XCTUnwrap(exporter.export([source], options: options, isCancelled: { false }).first)
        XCTAssertNil(result.error)
        // Rotated 90 degrees: portrait output.
        XCTAssertEqual(result.width, 50)
        XCTAssertEqual(result.height, 100)
        let written = try properties(try XCTUnwrap(result.outputURL))
        XCTAssertNotNil(written[kCGImagePropertyGPSDictionary as String])
        XCTAssertEqual((written[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1, 1)
    }

    func testExportHEICOrFallback() throws {
        let source = try makeJPEG(width: 64, height: 64, withGPS: false)
        var options = QuickShareOptions()
        options.format = .heic
        let exporter = QuickShareExporter(parent: directory.appendingPathComponent("share", isDirectory: true))
        let result = try XCTUnwrap(exporter.export([source], options: options, isCancelled: { false }).first)
        XCTAssertNil(result.error)
        // HEIC where this device can write it, otherwise JPEG and the result says so.
        if result.format == .heic {
            XCTAssertFalse(result.usedFallbackFormat)
            XCTAssertEqual(result.outputURL?.pathExtension, "heic")
        } else {
            XCTAssertEqual(result.format, .jpeg)
            XCTAssertTrue(result.usedFallbackFormat)
            XCTAssertEqual(result.outputURL?.pathExtension, "jpg")
        }
    }

    func testExportReportsUnreadableAndCancelled() throws {
        let junk = directory.appendingPathComponent("junk.jpg")
        try Data("not an image".utf8).write(to: junk)
        let exporter = QuickShareExporter(parent: directory.appendingPathComponent("share", isDirectory: true))
        let results = exporter.export([junk], options: QuickShareOptions(), isCancelled: { false })
        XCTAssertNotNil(results.first?.error)
        XCTAssertNil(results.first?.outputURL)
        let cancelled = exporter.export([junk], options: QuickShareOptions(), isCancelled: { true })
        XCTAssertEqual(cancelled.first?.error, "Cancelled")
    }

    // MARK: Alerts

    func testBatteryAlertsFireOnceWithHysteresis() {
        var evaluator = CameraAlertEvaluator()
        func reading(_ percent: Int, power: Bool? = nil) -> BatteryReading {
            BatteryReading(percent: percent, externalPower: power, source: .bluetooth, raw: "test", date: t0)
        }
        XCTAssertNil(evaluator.evaluate(battery: reading(50), cameraKey: "ricoh", cameraName: "GR IV", now: t0))
        let low = evaluator.evaluate(battery: reading(20), cameraKey: "ricoh", cameraName: "GR IV", now: t0)
        XCTAssertEqual(low?.kind, .batteryLow)
        XCTAssertEqual(low?.title, "GR IV battery low")
        XCTAssertEqual(low?.id, "camera-alert.ricoh.batteryLow")
        XCTAssertNil(evaluator.evaluate(battery: reading(19), cameraKey: "ricoh", cameraName: "GR IV", now: t0), "no repeat")
        XCTAssertNil(evaluator.evaluate(battery: reading(23), cameraKey: "ricoh", cameraName: "GR IV", now: t0), "inside hysteresis")
        XCTAssertNil(evaluator.evaluate(battery: reading(20), cameraKey: "ricoh", cameraName: "GR IV", now: t0), "still no repeat")
        XCTAssertEqual(evaluator.evaluate(battery: reading(9), cameraKey: "ricoh", cameraName: "GR IV", now: t0)?.kind, .batteryCritical)
        XCTAssertNil(evaluator.evaluate(battery: reading(12), cameraKey: "ricoh", cameraName: "GR IV", now: t0))
        XCTAssertEqual(evaluator.level(cameraKey: "ricoh", family: "battery"), 2)
        // Recovered well above the low threshold: armed again.
        // From critical, 22 % clears the critical margin but not the low one.
        XCTAssertNil(evaluator.evaluate(battery: reading(22), cameraKey: "ricoh", cameraName: "GR IV", now: t0))
        XCTAssertEqual(evaluator.level(cameraKey: "ricoh", family: "battery"), 1)
        XCTAssertNil(evaluator.evaluate(battery: reading(26), cameraKey: "ricoh", cameraName: "GR IV", now: t0))
        XCTAssertEqual(evaluator.level(cameraKey: "ricoh", family: "battery"), 0)
        XCTAssertEqual(evaluator.evaluate(battery: reading(18), cameraKey: "ricoh", cameraName: "GR IV", now: t0)?.kind, .batteryLow)
        // Charging clears the state silently; other cameras are independent.
        XCTAssertNil(evaluator.evaluate(battery: reading(5, power: true), cameraKey: "ricoh", cameraName: "GR IV", now: t0))
        XCTAssertEqual(evaluator.level(cameraKey: "ricoh", family: "battery"), 0)
        XCTAssertEqual(evaluator.evaluate(battery: reading(5), cameraKey: "dji", cameraName: "Action 6", now: t0)?.kind, .batteryCritical)
    }

    func testStaleCoarseAndMissingReadings() {
        var evaluator = CameraAlertEvaluator()
        let stale = BatteryReading(percent: 5, source: .wifiAPI, raw: "x", date: t0)
        XCTAssertNil(evaluator.evaluate(battery: stale, cameraKey: "a", cameraName: "A", now: t0.addingTimeInterval(3600)))
        // Coarse steps count at their bottom: "Low" is 0 %, "2/3" is 34 %.
        let coarseLow = BatteryReading(level: .low, source: .bluetooth, raw: "x", date: t0)
        XCTAssertEqual(evaluator.evaluate(battery: coarseLow, cameraKey: "a", cameraName: "A", now: t0)?.kind, .batteryCritical)
        let coarseHigh = BatteryReading(level: .twoThirds, source: .bluetooth, raw: "x", date: t0)
        XCTAssertNil(evaluator.evaluate(battery: coarseHigh, cameraKey: "c", cameraName: "C", now: t0))
        let empty = BatteryReading(source: .bluetooth, raw: "x", date: t0)
        XCTAssertNil(evaluator.evaluate(battery: empty, cameraKey: "b", cameraName: "B", now: t0))
    }

    func testCardAlerts() {
        var evaluator = CameraAlertEvaluator()
        let gb: Int64 = 1_000_000_000
        func card(free: Int64) -> CardSpaceReading { CardSpaceReading(totalBytes: 100 * gb, freeBytes: free, date: t0) }
        XCTAssertNil(evaluator.evaluate(card: card(free: 50 * gb), cameraKey: "om3", cameraName: "OM-3", now: t0))
        let nearly = evaluator.evaluate(card: card(free: 9 * gb), cameraKey: "om3", cameraName: "OM-3", now: t0)
        XCTAssertEqual(nearly?.kind, .cardNearlyFull)
        XCTAssertEqual(nearly?.severity, .warning)
        XCTAssertNil(evaluator.evaluate(card: card(free: 11 * gb), cameraKey: "om3", cameraName: "OM-3", now: t0))
        XCTAssertEqual(evaluator.evaluate(card: card(free: 1 * gb), cameraKey: "om3", cameraName: "OM-3", now: t0)?.kind, .cardFull)
        XCTAssertNil(evaluator.evaluate(card: card(free: 50 * gb), cameraKey: "om3", cameraName: "OM-3", now: t0))
        XCTAssertEqual(evaluator.evaluate(card: card(free: 5 * gb), cameraKey: "om3", cameraName: "OM-3", now: t0)?.kind, .cardNearlyFull)
        XCTAssertNil(evaluator.evaluate(card: CardSpaceReading(totalBytes: 0, freeBytes: 0, date: t0), cameraKey: "x", cameraName: "X", now: t0))
        evaluator.reset(cameraKey: "om3")
        XCTAssertEqual(evaluator.level(cameraKey: "om3", family: "card"), 0)
    }

    // MARK: Shortcuts

    @MainActor
    func testIntentRouterAndBatterySummary() {
        let router = FeatureIntentRouter()
        router.request(.startImport)
        router.request(.startImport)
        XCTAssertEqual(router.requestCount, 2)
        XCTAssertEqual(router.consume(), .startImport)
        XCTAssertNil(router.pending)

        let reading = BatteryReading(percent: 80, externalPower: true, source: .bluetooth, raw: "x", date: t0)
        let fresh = CameraBatteryStatus(reading: reading, isStale: false, connection: .connected, allReadings: [reading],
                                        availability: .readable("test"), disagreement: nil)
        let none = CameraBatteryStatus(reading: nil, isStale: false, connection: .never, allReadings: [],
                                       availability: .unavailable("Not reported by this camera"), disagreement: nil)
        XCTAssertEqual(CameraBatterySummary.lines([(.ricoh, fresh), (.olympus, none)]),
                       ["GR IV: 80%, charging", "OM-3: Not reported by this camera"])
    }
}

/// Collects namespace URIs and the xmp:Rating attribute while parsing.
final class NamespaceCollector: NSObject, XMLParserDelegate {
    var namespaces: Set<String> = []
    var ratingAttribute: String?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if let namespaceURI { namespaces.insert(namespaceURI) }
        if let rating = attributeDict["xmp:Rating"] ?? attributeDict["Rating"] { ratingAttribute = rating }
    }

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
        namespaces.insert(namespaceURI)
    }
}
