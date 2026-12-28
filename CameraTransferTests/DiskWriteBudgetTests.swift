import XCTest
import CoreGraphics
@testable import CameraTransfer

/// The kernel's count of bytes this process wrote to files (its logical-writes ledger: what iOS weighs against an
/// app's daily disk-writes limit, the "file backed memory dirtied" of a disk-writes report).
@_silgen_name("proc_pid_rusage")
private func diskWriteMeterRusage(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32

enum DiskWriteMeter {
    static func bytesWritten() -> UInt64 {
        var info = rusage_info_v4()
        let result = withUnsafeMutableBytes(of: &info) { diskWriteMeterRusage(getpid(), RUSAGE_INFO_V4, $0.baseAddress!) }
        return result == 0 ? info.ri_logical_writes : 0
    }

    static func measure(_ body: () throws -> Void) rethrows -> Int {
        let before = bytesWritten()
        try body()
        return Int(bytesWritten() &- before)
    }

    static func measure(_ body: () async throws -> Void) async rethrows -> Int {
        let before = bytesWritten()
        try await body()
        return Int(bytesWritten() &- before)
    }

    static func kb(_ bytes: Int) -> String { String(format: "%.1f KB", Double(bytes) / 1024) }
}

/// What the app writes to storage per imported photo, per analysed frame and per mark, against budgets, so a
/// store that rewrites a whole growing file for every item (N items x file size) cannot come back. Each test
/// prints a "DISKIO" line with what it measured.
final class DiskWriteBudgetTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("diskio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The meter must see a plain write, else nothing below means anything.
        let probe = directory.appendingPathComponent("probe")
        let written = try DiskWriteMeter.measure { try Data(count: 1_048_576).write(to: probe) }
        try XCTSkipIf(written < 1_000_000, "this system does not count file writes per process (\(written) bytes seen)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Import

    private func pairSource(units: Int, rawBytes: Int, jpegBytes: Int) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<units {
            for (ext, bytes) in [("ORF", rawBytes), ("JPG", jpegBytes)] {
                let name = String(format: "P%05d.%@", index, ext)
                let data = Data(repeating: UInt8(truncatingIfNeeded: index), count: bytes)
                let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                      kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                      captureDate: base.addingTimeInterval(TimeInterval(index)), modified: base)
                items.append(item)
                files[item.id] = data
            }
        }
        return InMemoryImportSource(items: items, files: files)
    }

    /// Everything the import engine writes beyond the photos' own bytes (journal, ledger, log, staging
    /// bookkeeping) stays a few KB per RAW+JPEG pair.
    func testImportWritesLittleBeyondThePhotosThemselves() async throws {
        let units = 120
        let rawBytes = 256 * 1024, jpegBytes = 96 * 1024
        let source = pairSource(units: units, rawBytes: rawBytes, jpegBytes: jpegBytes)
        let engine = ImportEngine(source: source, destination: FakeDestination(),
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"),
                                  freeSpace: { nil })
        let planned = ImportPlanner.units(for: source.items, options: ImportOptions())
        XCTAssertEqual(planned.count, units)
        let state = try engine.begin(units: planned, options: ImportOptions())
        var imported = 0
        let written = await DiskWriteMeter.measure {
            let (summary, _) = await engine.run(state: state, units: planned, includeFailed: false, isCancelled: { false },
                                                onProgress: { _, _ in })
            imported = summary.imported
        }
        XCTAssertEqual(imported, units)
        let content = units * (rawBytes + jpegBytes)
        let overheadPerUnit = (written - content) / units
        print("DISKIO import units=\(units) content=\(DiskWriteMeter.kb(content)) written=\(DiskWriteMeter.kb(written)) "
              + "overheadPerUnit=\(DiskWriteMeter.kb(overheadPerUnit))")
        XCTAssertGreaterThanOrEqual(written, content, "each photo is copied off the card once")
        XCTAssertLessThan(written, content + content / 10 + units * 16 * 1024,
                          "the photos are written once, and their bookkeeping is a few KB each")
    }

    // MARK: Photos links

    private func link(_ index: Int) -> PhotoLink {
        PhotoLink(localIdentifier: String(format: "%08X-0000-4000-8000-%012X/L0/001", index, index),
                  camera: .olympus, originalFilename: String(format: "P%07d.JPG", index),
                  captureTime: CaptureTime(date: Date(timeIntervalSince1970: 1_800_000_000 + Double(index)), isApproximate: false),
                  state: .paired, createdWithReadWrite: true, rawFilename: String(format: "P%07d.ORF", index), cameraSerial: nil)
    }

    /// The import records the photos of each Photos change block in the link file. With tens of thousands of
    /// photos added over time, rewriting the whole file per block was megabytes per 20 photos.
    func testAddingABlockOfLinksDoesNotRewriteTheWholeFile() throws {
        let url = directory.appendingPathComponent("PhotoLinks/links.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PhotoLinkStore.encode((0..<20_000).map(link)).write(to: url)
        let fileBytes = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        let store = PhotoLinkStore(fileURL: url)
        XCTAssertEqual(store.allLinks().count, 20_000)
        let blocks = 30
        let written = DiskWriteMeter.measure {
            for block in 0..<blocks {
                for offset in 0..<20 { store.add(link(100_000 + block * 20 + offset), save: false) }
                store.flush()
            }
        }
        let perBlock = written / blocks
        print("DISKIO links file=\(DiskWriteMeter.kb(fileBytes)) perBlockOf20=\(DiskWriteMeter.kb(perBlock))")
        XCTAssertLessThan(perBlock, 64 * 1024, "a block of 20 links writes about its own size, not the whole file")
        // Nothing is lost: a fresh store (a relaunch) reads every link once.
        let reopened = PhotoLinkStore(fileURL: url).allLinks()
        XCTAssertEqual(reopened.count, 20_000 + blocks * 20)
        XCTAssertEqual(Set(reopened.map(\.id)).count, reopened.count)
    }

    // MARK: Marks

    /// A mark in Cull used to rewrite every decision ever made (decisions.json) and every mark's time (the results
    /// sync ledger) for each swipe.
    func testAMarkDoesNotRewriteEveryDecisionEverMade() throws {
        let cull = directory.appendingPathComponent("cull")
        let seed = CullDecisionStore(directory: cull)
        var many: [CullContentID: CullDecision] = [:]
        for index in 0..<20_000 { many[.photosAsset(String(format: "%08X-0000-4000-8000-%012X/L0/001", index, index))] = .keep }
        seed.set(many)
        seed.flush()
        let ledger = ResultsDecisionLedger(directory: directory.appendingPathComponent("sync"), device: "device-a")
        ledger.recordLocal(Array(many.keys))
        ledger.flush()

        let store = CullDecisionStore(directory: cull)
        ledger.observe(store)
        XCTAssertEqual(store.count, 20_000)
        let marks = 200
        let written = DiskWriteMeter.measure {
            for index in 0..<marks {
                store.set(index % 2 == 0 ? .keep : .reject, for: [.photosAsset("NEW-\(index)/L0/001")])
                store.waitForWrites()
                ledger.flush()
            }
        }
        let perMark = written / marks
        print("DISKIO marks decisions=20000 perMark=\(DiskWriteMeter.kb(perMark))")
        XCTAssertLessThan(perMark, 16 * 1024, "a mark writes about its own size")
        // Every mark is kept: a relaunch reads them all back.
        store.waitForWrites()
        ledger.flush()
        let reopened = CullDecisionStore(directory: cull)
        XCTAssertEqual(reopened.count, 20_000 + marks)
        XCTAssertEqual(reopened.decision(for: .photosAsset("NEW-1/L0/001")), .reject)
        let reopenedLedger = ResultsDecisionLedger(directory: directory.appendingPathComponent("sync"), device: "device-a")
        XCTAssertNotNil(reopenedLedger.stamp(for: .photosAsset("NEW-\(marks - 1)/L0/001")))
        XCTAssertEqual(reopenedLedger.allStamps().count, 20_000 + marks)
    }

    // MARK: Results sync

    /// A merge that brings nothing new (every time the app comes back, and whenever iCloud says something
    /// changed) must not rewrite the inbox of other devices' results.
    func testAMergeThatBringsNothingNewLeavesTheInboxAlone() async throws {
        let device = SimulatedDevice("device-b")
        defer { try? FileManager.default.removeItem(at: device.folder) }
        var other = ResultsDocument(device: "device-a")
        // Analyses of photos this device does not have: they wait in the inbox.
        for index in 0..<2_000 {
            var analysis = FrameAnalysis()
            analysis.subjectSharpness = Double(index)
            let entry = try XCTUnwrap(ResultsAnalysisCodec.entry(analysis, by: "device-a"))
            let photo = try XCTUnwrap(ResultsPhotoKey.photos(sharedIdentifier: "shared-\(index)"))
            other.analyses[ResultsAnalysisEntry.slot(photo: photo, detector: "")] = entry
        }
        _ = device.engine.importNow([other])
        let inbox = device.inbox.fileURL
        XCTAssertTrue(FileManager.default.fileExists(atPath: inbox.path))
        let written = DiskWriteMeter.measure {
            for _ in 0..<10 { _ = device.engine.importNow([other]) }
        }
        print("DISKIO resultsMerge nothingNew perMerge=\(DiskWriteMeter.kb(written / 10))")
        XCTAssertLessThan(written / 10, 4 * 1024, "nothing new, nothing written")
    }

    // MARK: Analysis

    /// One frame's analysis writes its result line, not more.
    func testAnalysisWritesAboutOneResultPerFrame() async throws {
        let folder = try MemoryStressPhotos.folder(count: 40, longEdge: 2400)
        let source = FileCullSource(folder: folder, metadataCache: CullMetadataCache(directory: directory.appendingPathComponent("meta")))
        defer { source.close() }
        let items = try await source.loadItems { _ in }
        let cache = CullAnalysisCache(directory: directory.appendingPathComponent("cull"))
        let pipeline = CullPipeline(source: source, analyzer: VisionFrameAnalyzer(), cache: cache, config: CullConfig())
        // Models are loaded by a first frame (once per launch), not counted per frame.
        let warmUp = CullPipeline(source: source, analyzer: VisionFrameAnalyzer(),
                                  cache: CullAnalysisCache(directory: directory.appendingPathComponent("warm")), config: CullConfig())
        let loadsBefore = CoreMLLoadCounter.shared.count
        let warmWritten = await DiskWriteMeter.measure { await warmUp.run(items: Array(items.prefix(1))) { _ in } }
        let loadsAfterWarmUp = CoreMLLoadCounter.shared.count
        let written = await DiskWriteMeter.measure {
            await pipeline.run(items: items) { _ in }
            cache.flush()
        }
        let loadsDuringRun = CoreMLLoadCounter.shared.count - loadsAfterWarmUp
        let perFrame = written / max(1, items.count)
        print("DISKIO analysis frames=\(items.count) firstFrame=\(DiskWriteMeter.kb(warmWritten)) perFrame=\(DiskWriteMeter.kb(perFrame)) "
              + "modelLoadsFirstFrame=\(loadsAfterWarmUp - loadsBefore) modelLoadsDuringRun=\(loadsDuringRun) "
              + "cacheFile=\(DiskWriteMeter.kb(Int(cache.byteSize)))")
        XCTAssertEqual(cache.count, items.count)
        XCTAssertEqual(loadsDuringRun, 0, "models are loaded once per launch, never per frame or per run")
        XCTAssertLessThan(perFrame, 32 * 1024)
    }

    /// What loading each bundled model costs in writes (Core ML may write its compiled form on load), and that
    /// loading it again in the same launch is not done.
    func testModelLoadWrites() throws {
        guard case .compiled? = SubjectDetectorSlot.animalModel.locate() else { throw XCTSkip("no animal model in this build") }
        let location = try XCTUnwrap(SubjectDetectorSlot.animalModel.locate())
        let first = try DiskWriteMeter.measure { _ = try CoreMLSubjectDetector.loadRunner(location, slot: .animalModel) }
        let second = try DiskWriteMeter.measure { _ = try CoreMLSubjectDetector.loadRunner(location, slot: .animalModel) }
        let grey = try XCTUnwrap(AssessmentModels.greyImage())
        let nimaFirst = DiskWriteMeter.measure { _ = AssessmentModel(info: .nimaAesthetic).score(grey) }
        let nimaSecond = DiskWriteMeter.measure { _ = AssessmentModel(info: .nimaAesthetic).score(grey) }
        print("DISKIO modelLoad animal first=\(DiskWriteMeter.kb(first)) again=\(DiskWriteMeter.kb(second)) "
              + "nima first=\(DiskWriteMeter.kb(nimaFirst)) again=\(DiskWriteMeter.kb(nimaSecond))")
    }

    // MARK: Library Analysis

    /// Library Analysis keeps one row per photo in SQLite (WAL). Bytes per photo (its start mark and its result).
    func testLibraryAnalysisWritesPerPhoto() throws {
        let store = LibraryAnalysisStore(directory: directory.appendingPathComponent("la"))
        let photos = 400
        let written = DiskWriteMeter.measure {
            for index in 0..<photos {
                let stub = LAAssetStub(id: String(format: "%08X-0000-4000-8000-%012X/L0/001", index, index),
                                       modified: 1_800_000_000, created: 1_800_000_000 + Double(index))
                let attempts = store.markStarted(stub)
                var record = LARecord(stub: stub, status: .done)
                record.attempts = attempts
                store.save(record)
            }
        }
        print("DISKIO libraryAnalysis photos=\(photos) perPhoto=\(DiskWriteMeter.kb(written / photos))")
        XCTAssertLessThan(written / photos, 64 * 1024)
    }

    // MARK: Analysis cache

    func testAnalysisCacheWritesAboutTheResultItself() throws {
        let cache = CullAnalysisCache(directory: directory.appendingPathComponent("cull"), timer: { _, _ in })
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = 0.5
        let line = try CullAnalysisCache.makeEncoder().encode(analysis)
        let frames = 2_000
        let written = DiskWriteMeter.measure {
            for index in 0..<frames { cache.store(analysis, forKey: "F|frame-\(index)") }
            cache.flush()
        }
        print("DISKIO analysisCache frames=\(frames) perFrame=\(DiskWriteMeter.kb(written / frames)) resultLine=\(line.count) B")
        XCTAssertLessThan(written / frames, line.count * 2 + 256)
    }
}
