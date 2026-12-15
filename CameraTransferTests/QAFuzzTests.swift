import XCTest
import ImageIO
@testable import CameraTransfer

/// Time-budgeted fuzzing of parsers of outside data not already covered by DeepFuzzTests (which the
/// qa-deep workflow runs with many more iterations): image metadata (EXIF/TIFF/maker data through
/// ImageIO into ImportMetadata, CameraBody and the library tools' camera reader), capture-time and
/// ISO 6709 text, card listings into import units, keyword and firmware text, the cull Taste file,
/// video editor project JSON (decoded, then laid out and planned for rendering), and the app's own
/// stores reading damaged files. Random, mutated, truncated and oversized inputs; the property is
/// "no crash, no hang" (each target has a time budget, QA_FUZZ_SECONDS) plus a few invariants.
final class QAFuzzTests: XCTestCase {
    override func setUp() async throws {
        try QA.requireDeep()
        executionTimeAllowance = 600
    }

    typealias Generator = DeepFuzzTests.Generator

    /// Runs `body` on mutated seeds (every 40th input oversized: a seed repeated to about 1 MB) until
    /// the time budget is spent. Reports iterations and the slowest single call.
    private func fuzz(_ name: String, seed: UInt64, seeds: [[UInt8]], body: ([UInt8]) -> Void) {
        var rng = Generator(state: seed)
        let deadline = Date().addingTimeInterval(QA.fuzzSeconds)
        var iterations = 0
        var slowest = 0.0
        var slowestSize = 0
        while Date() < deadline {
            let base = seeds[iterations % max(1, seeds.count)]
            var input = DeepFuzzTests.mutate(base, &rng)
            if iterations % 40 == 39, !base.isEmpty {
                input = Array([[UInt8]](repeating: base, count: max(1, 1_000_000 / base.count)).joined())
            }
            let started = Date()
            body(input)
            let took = Date().timeIntervalSince(started)
            if took > slowest { slowest = took; slowestSize = input.count }
            iterations += 1
        }
        QA.emit("fuzz", name, [("iterations", iterations), ("slowestCallSeconds", String(format: "%.3f", slowest)),
                               ("slowestInputBytes", slowestSize)])
        XCTAssertLessThan(slowest, 10, "\(name): one input took \(slowest) s (\(slowestSize) bytes): a near-hang")
    }

    private func text(_ bytes: [UInt8]) -> String { String(decoding: bytes, as: UTF8.self) }

    // MARK: Image metadata

    func testFuzzImageMetadataReaders() {
        let date = Date(timeIntervalSince1970: 1_780_000_000)
        let seeds = [[UInt8](DeepTestMedia.jpeg(index: 3, date: date, width: 64, height: 48)), [UInt8](DeepTestMedia.dng(index: 4, date: date))]
        fuzz("imageMetadata", seed: 101, seeds: seeds) { bytes in
            let data = Data(bytes)
            _ = LTCameraReader.model(in: data)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return }
            _ = ImportMetadata.parse(properties)
            _ = CameraBody.parse(properties)
        }
    }

    // MARK: Text parsers

    func testFuzzTextParsers() {
        let seeds: [[UInt8]] = ["2026:12:15 10:11:12", "2026:12:15 10:11:12.345+01:00", "+48.8577+002.295+035.000/", "-33.8688+151.2093/",
                                "bird, sunset; \"wild life\"\nfamily", "1.10.2 build 7", "Ver.2.00", "192.168.0.1", "2026-03"].map { Array($0.utf8) }
        fuzz("textParsers", seed: 102, seeds: seeds) { bytes in
            let value = text(bytes)
            _ = CaptureTimeReader.parseEXIF(value)
            _ = ClipMetadata.parseISO6709(value)
            _ = KeywordText.parse(value)
            _ = FirmwareVersion.parse(value)
            _ = NetworkPolicy.parseIPv4(value)
            _ = LTShardKey.parse(value)
            _ = ImportMediaKind.classify(value)
        }
    }

    // MARK: Card listings into import units

    func testFuzzCardListingsBecomeUnitsWithoutLosingOrDoublingFiles() {
        var rng = Generator(state: 103)
        let deadline = Date().addingTimeInterval(QA.fuzzSeconds)
        var listings = 0, doubled = 0
        let stems = ["IMG_0001", "P1010001", "R0000123", "DJI_0001", "_DSC0001", "img_0001", "IMG_0001 ", "..", "", "\u{00E9}T\u{00C9}"]
        let extensions = ["JPG", "jpg", "ORF", "ORI", "DNG", "ARW", "MOV", "MP4", "HEIC", "XMP", "THM", "", "JPG.JPG", "ORF "]
        while Date() < deadline {
            var items: [ImportItem] = []
            var seen: Set<String> = []
            for index in 0..<Int.random(in: 0...300, using: &rng) {
                let stem = Bool.random(using: &rng) ? stems.randomElement(using: &rng)! : text(DeepFuzzTests.mutate(Array("IMG_0001".utf8), &rng))
                let name = stem + "." + extensions.randomElement(using: &rng)!
                let folder = ["DCIM/100OMSYS", "DCIM/100OMSYS/", "DCIM/../DCIM", "", "PRIVATE/M4ROOT/CLIP"].randomElement(using: &rng)!
                let path = folder.isEmpty ? name : folder + "/" + name
                guard let kind = ImportMediaKind.classify(name), seen.insert(path).inserted else { continue }
                let date: Date? = Bool.random(using: &rng) ? Date(timeIntervalSince1970: 1_780_000_000 + Double(index % 7)) : nil
                items.append(ImportItem(id: path, filename: name, relativePath: path, kind: kind, size: Int64.random(in: 0...50_000_000, using: &rng),
                                        captureDate: date))
            }
            var options = ImportOptions()
            options.rawJPEG = Bool.random(using: &rng) ? .pairAsOne : options.rawJPEG
            let units = ImportPlanner.units(for: items, options: options)
            let ids = units.flatMap { $0.items.map(\.id) }
            if Set(ids).count != ids.count { doubled += 1 }
            _ = ImportPlanner.totals(items)
            listings += 1
        }
        QA.emit("fuzz", "cardListings", [("listings", listings), ("listingsWithAFileInTwoUnits", doubled)])
        XCTAssertEqual(doubled, 0, "a file is never in two import units")
    }

    /// Hardening finding (low): a relative path from the journal or ledger with ".." components maps to
    /// a URL outside the card root (the delete-from-card path rebuilds card URLs from recorded paths).
    func testRecordedCardPathsNeverLeaveTheCardRoot() {
        let root = URL(fileURLWithPath: "/private/var/mobile/QA/CARD", isDirectory: true)
        let paths = ["DCIM/100OMSYS/P1.ORF", "DCIM/../../outside.txt", "../x", "DCIM/./100/../../../etc", "/DCIM/100/P1.JPG"]
        var outside: [String] = []
        for path in paths {
            let url = CardImport.url(forRelativePath: path, root: root).standardizedFileURL
            if !url.path.hasPrefix(root.standardizedFileURL.path + "/") { outside.append(path) }
        }
        QA.emit("fuzz", "cardPaths", [("outside", outside.joined(separator: ","))])
        XCTExpectFailure("QA finding (low, hardening): CardImport.url(forRelativePath:) follows \"..\" out of the card root", options: .nonStrict())
        XCTAssertEqual(outside, [], "recorded paths stay inside the card")
    }

    // MARK: Cull Taste file

    func testFuzzTasteFile() throws {
        var data = Data(#"{"taste":1}"#.utf8)
        data.append(0x0A)
        let example = TasteExample.pair(kind: .animal, decision: .keptOverPick, chosen: ["sharpness": 0.9, "eyes": 1],
                                        passed: ["sharpness": 0.3, "eyes": 0], scoreDifference: 0.2,
                                        date: Date(timeIntervalSince1970: 1_780_000_000), id: "qa")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        for _ in 0..<5 {
            data.append(try encoder.encode(example))
            data.append(0x0A)
        }
        fuzz("tasteFile", seed: 104, seeds: [[UInt8](data)]) { bytes in
            _ = TasteStore.parse(Data(bytes))
        }
    }

    // MARK: Video editor project JSON (the "recipe"), decoded, laid out and planned

    func testFuzzVideoEditorProjectJSON() throws {
        var project = EditorProject(title: "QA fuzz")
        var first = EditorClip.video(.file("/tmp/qa-a.mov"), range: EditorTimeRange(start: .zero, duration: EditorTime(seconds: 3)),
                                     mediaDuration: EditorTime(seconds: 3))
        first.speed = 2
        first.transitionToNext = EditorTransition(kind: .crossDissolve, duration: EditorTime(seconds: 0.5))
        first.audio.keyframes = [EditorVolumeKeyframe(time: .zero, gain: 1), EditorVolumeKeyframe(time: EditorTime(seconds: 1), gain: 0.2)]
        let second = EditorClip.titleClip(EditorTitle(text: "Fuzz"), duration: EditorTime(seconds: 2))
        let third = EditorClip.photo(.file("/tmp/qa-b.png"), duration: EditorTime(seconds: 1.5))
        project.clips = [first, second, third, EditorClip.gap(duration: EditorTime(seconds: 1))]
        project.audio = [EditorAudioItem(role: .music, media: .file("/tmp/qa-m.wav"), sourceRange: EditorTimeRange(start: .zero, duration: EditorTime(seconds: 8)),
                                         mediaDuration: EditorTime(seconds: 8), anchor: .absolute(.zero), duckUnderSpeech: true)]
        project.markers = [EditorMarker(anchor: EditorAnchor(clipID: first.id, offset: EditorTime(seconds: 1)), name: "m")]
        project.captions.segments = [EditorCaption(anchor: .absolute(.zero), duration: EditorTime(seconds: 2), text: "caption")]
        let seed = [UInt8](try EditorProjectCoding.encode(project))
        var decoded = 0, planned = 0
        fuzz("editorProject", seed: 105, seeds: [seed]) { bytes in
            guard let fuzzed = try? EditorProjectCoding.decode(Data(bytes)) else { return }
            decoded += 1
            _ = fuzzed.layout.duration
            _ = EditorRenderPlanner.plan(fuzzed)
            _ = try? EditorProjectCoding.encode(fuzzed)
            planned += 1
        }
        QA.emit("fuzz", "editorProjectDecoded", [("decoded", decoded), ("planned", planned)])
    }

    // MARK: The app's stores reading damaged files

    func testStoresSurviveDamagedFiles() throws {
        var rng = Generator(state: 106)
        let deadline = Date().addingTimeInterval(QA.fuzzSeconds)
        var rounds = 0
        // Library tools index.
        let ltFolder = try QA.temporaryFolder("lt-damaged")
        defer { try? FileManager.default.removeItem(at: ltFolder) }
        let lt = LTIndexStore(directory: ltFolder)
        let month = "2026-01"
        lt.saveAssets([LTAsset(id: "A/L0/001", kind: .photo, created: 1_767_225_600, width: 10, height: 10, name: "IMG_1.JPG")], month: month)
        lt.savePrints(["A/L0/001": Data(repeating: 7, count: 768)], month: month)
        var manifest = LTIndexStore.Manifest()
        manifest.counts[month] = 1
        manifest.complete = true
        lt.saveManifest(manifest)
        let ltFiles = (FileManager.default.enumerator(at: ltFolder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { !$0.hasDirectoryPath }
        let ltOriginals = ltFiles.map { (try? Data(contentsOf: $0)) ?? Data() }
        // History, transcripts and video editor projects.
        let historyURL = try QA.temporaryFolder("history-damaged").appendingPathComponent("import-history.json")
        let history = ImportHistoryStore(fileURL: historyURL)
        history.record(ImportHistoryEntry(id: "h", sourceName: "QA", startedAt: Date(timeIntervalSince1970: 1_780_000_000),
                                          endedAt: Date(timeIntervalSince1970: 1_780_000_100), outcome: .finished, destination: "Photos",
                                          imported: 1, alreadyImported: 0, notImported: 0, remaining: 0, cause: nil, problems: []))
        let historyOriginal = try Data(contentsOf: historyURL)
        let projects = EditorProjectStore(root: try QA.temporaryFolder("projects-damaged"))
        var project = EditorProject(title: "QA damaged")
        project.clips = [EditorClip.titleClip(EditorTitle(text: "T"), duration: EditorTime(seconds: 1))]
        try projects.save(project)
        try projects.save(project)
        let projectFile = projects.folder(project.id).appendingPathComponent("project.json")
        let projectOriginal = try Data(contentsOf: projectFile)
        var projectRecovered = 0
        while Date() < deadline {
            for (index, file) in ltFiles.enumerated() {
                try Data(DeepFuzzTests.mutate([UInt8](ltOriginals[index]), &rng)).write(to: file)
            }
            let reader = LTIndexStore(directory: ltFolder)
            let current = reader.manifest()
            for key in current.months { _ = reader.assets(key); _ = reader.prints(key); _ = reader.subjects(key) }
            _ = try? LTDuplicateScan.run(scope: .whole, settings: LTDuplicateSettings(), store: reader)
            _ = try? LTHealthScan.accumulate(store: reader, now: 1_800_000_000).report()
            try Data(DeepFuzzTests.mutate([UInt8](historyOriginal), &rng)).write(to: historyURL)
            _ = ImportHistoryStore(fileURL: historyURL).entries()
            try Data(DeepFuzzTests.mutate([UInt8](projectOriginal), &rng)).write(to: projectFile)
            do {
                _ = try projects.load(project.id)
                projectRecovered += 1
            } catch EditorProjectError.newerVersion(_) {
                projectRecovered += 1
            } catch {
            }
            rounds += 1
        }
        QA.emit("fuzz", "damagedStores", [("rounds", rounds), ("projectStillOpened", projectRecovered)])
        XCTAssertEqual(projectRecovered, rounds, "a damaged project.json falls back to the copy from before the last save")
    }
}
