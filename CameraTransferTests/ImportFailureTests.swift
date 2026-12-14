import XCTest
@testable import CameraTransfer

final class ImportFailureClassifierTests: XCTestCase {
    private func classify(_ error: Error, _ phase: ImportPhase = .copying) -> ImportFailureCause {
        ImportFailureClassifier.classify(error, phase: phase, file: "DCIM/100TEST/IMG_0001.JPG", needed: 2_000, free: 1_000)
    }

    func testFileAndPOSIXErrors() {
        XCTAssertEqual(classify(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)),
                       .storageFull(needed: 2_000, free: 1_000))
        XCTAssertEqual(classify(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))), .storageFull(needed: 2_000, free: 1_000))
        XCTAssertEqual(classify(NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))), .readError(file: "DCIM/100TEST/IMG_0001.JPG"))
        XCTAssertEqual(classify(NSError(domain: NSPOSIXErrorDomain, code: Int(ENXIO))), .sourceDisconnected)
        XCTAssertEqual(classify(NSError(domain: NSPOSIXErrorDomain, code: Int(ENODEV))), .sourceDisconnected)
        XCTAssertEqual(classify(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)), .folderAccessLost)
        XCTAssertEqual(classify(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))), .folderAccessLost)
        XCTAssertEqual(classify(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)),
                       .readError(file: "DCIM/100TEST/IMG_0001.JPG"))
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
                              userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENXIO))])
        XCTAssertEqual(classify(wrapped), .sourceDisconnected, "looks through to the POSIX error")
    }

    func testAppErrors() {
        XCTAssertEqual(classify(ImportSourceError.notAvailable("Card")), .sourceDisconnected)
        XCTAssertEqual(classify(ImportSourceError.sizeMismatch(expected: 2, actual: 1)), .readError(file: "DCIM/100TEST/IMG_0001.JPG"))
        XCTAssertEqual(classify(CancellationError()), .cancelled)
        XCTAssertEqual(classify(PhotoExportError.accessDenied, .delivering), .photosPermission)
        XCTAssertEqual(classify(ImportDeliveryError.noAsset, .delivering), .photosBusy)
        XCTAssertEqual(ImportFailureClassifier.classify(NSError(domain: NSPOSIXErrorDomain, code: Int(EIO)), phase: .copying,
                                                        file: "x", suspendedBySystem: true), .suspended)
    }

    func testPhotosErrors() {
        let domain = ImportFailureClassifier.photosDomain
        XCTAssertEqual(classify(NSError(domain: domain, code: 3302), .delivering), .photosUnsupported)
        XCTAssertEqual(classify(NSError(domain: domain, code: 3311), .delivering), .photosPermission)
        XCTAssertEqual(classify(NSError(domain: domain, code: 3301), .delivering), .photosBusy)
        XCTAssertEqual(classify(NSError(domain: domain, code: 3305), .delivering), .storageFull(needed: 2_000, free: 1_000))
    }

    func testImageCaptureErrors() {
        XCTAssertEqual(classify(NSError(domain: "com.apple.ImageCaptureCore", code: -9923)), .sourceDisconnected)
        XCTAssertEqual(classify(NSError(domain: "com.apple.ImageCaptureCore", code: 1)), .readError(file: "DCIM/100TEST/IMG_0001.JPG"))
    }

    func testUnknownKeepsTheSystemError() {
        let cause = classify(NSError(domain: "SomeDomain", code: 42, userInfo: [NSLocalizedDescriptionKey: "Odd"]), .delivering)
        guard case .unknown(let detail) = cause else { return XCTFail("expected unknown, got \(cause)") }
        XCTAssertEqual(detail.domain, "SomeDomain")
        XCTAssertEqual(detail.code, 42)
        XCTAssertTrue(cause.summary.contains("SomeDomain 42"), "never just \"failed\"")
    }

    func testEveryCauseHasWordsAndANextStep() {
        let causes: [ImportFailureCause] = [.sourceDisconnected, .readError(file: "A.JPG"), .storageFull(needed: 1, free: 0),
                                            .storageFull(needed: nil, free: nil), .photosUnsupported, .photosPermission,
                                            .photosBusy, .suspended, .folderAccessLost, .duplicateCheckFailed, .cancelled,
                                            .unknown(ImportErrorDetail(domain: "D", code: 1, description: "x"))]
        for cause in causes {
            XCTAssertFalse(cause.summary.isEmpty)
            XCTAssertFalse(cause.nextStep.isEmpty)
            XCTAssertFalse(cause.title.isEmpty)
        }
        XCTAssertTrue(ImportFailureCause.storageFull(needed: nil, free: nil).stopsImport)
        XCTAssertFalse(ImportFailureCause.readError(file: "A").stopsImport)
    }
}

final class ImportFailureEngineTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("failure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index), count: 100 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                  size: Int64(data.count), captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination, log: ImportLog? = nil) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                     ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                     log: log ?? ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                     stagingRoot: directory.appendingPathComponent("staging"),
                     freeSpace: { nil })
    }

    private func run(_ engine: ImportEngine, _ state: ImportSessionState, _ units: [ImportUnit]) async -> (ImportRunSummary, ImportSessionState) {
        await engine.run(state: state, units: units, isCancelled: { false }, onProgress: { _, _ in })
    }

    func testReadErrorSkipsTheFileAndContinues() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        source.errorsByID["DCIM/100/B.JPG"] = NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        let log = ImportLog(fileURL: directory.appendingPathComponent("log.txt"))
        let engine = makeEngine(source, FakeDestination(), log: log)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, _) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.imported, 2)
        XCTAssertNil(summary.stopCause)
        XCTAssertEqual(summary.failed.first?.cause, .readError(file: "DCIM/100/B.JPG"))
        XCTAssertEqual(summary.failed.first?.detail?.domain, NSPOSIXErrorDomain)
        XCTAssertEqual(summary.mainCause, .readError(file: "DCIM/100/B.JPG"))
        let logged = log.lines().joined(separator: "\n")
        XCTAssertTrue(logged.contains("DCIM/100/B.JPG"), "the log names the file")
        XCTAssertTrue(logged.contains("\(NSPOSIXErrorDomain) \(EIO)"), "the log has the error domain and code")
    }

    func testOutOfSpaceStopsAndResumeContinuesWithoutReimporting() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        source.errorsByID["DCIM/100/B.JPG"] = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        let destination = FakeDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, state) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(summary.stopCause, .storageFull(needed: 101, free: nil))
        XCTAssertEqual(state.remaining(includingFailed: false).count, 2, "B and C stay to do")

        source.errorsByID = [:]
        let (resumed, final) = await run(engine, state, units)
        XCTAssertEqual(resumed.imported, 2)
        XCTAssertTrue(final.isComplete)
        XCTAssertEqual(source.copyCount["DCIM/100/A.JPG"], 1, "A is never imported again")
        XCTAssertEqual(destination.delivered.count, 3)
    }

    func testThreeDisconnectsInARowStopTheImport() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG", "D.JPG", "E.JPG"])
        source.failingIDs = ["DCIM/100/B.JPG", "DCIM/100/C.JPG", "DCIM/100/D.JPG", "DCIM/100/E.JPG"]
        let engine = makeEngine(source, FakeDestination())
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, state) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(summary.stopCause, .sourceDisconnected)
        XCTAssertNil(source.copyCount["DCIM/100/E.JPG"], "stopped before trying the rest")
        XCTAssertEqual(state.remaining(includingFailed: false).count, 4, "everything not imported stays to do for Resume")
    }

    func testHistoryEntryAndStore() throws {
        let store = ImportHistoryStore(fileURL: directory.appendingPathComponent("history.json"))
        var summary = ImportRunSummary()
        summary.imported = 3
        summary.failed = [ImportFailure(unitID: "x", name: "X.JPG", reason: "Input/output error",
                                        cause: .readError(file: "DCIM/X.JPG"),
                                        detail: ImportErrorDetail(domain: NSPOSIXErrorDomain, code: 5, description: "Input/output error"))]
        let header = ImportSessionState.Header(sessionID: "s1", sourceID: "card", sourceName: "SD_CARD", options: ImportOptions(),
                                               units: [["x"]], unitNames: ["X.JPG"], startedAt: Date())
        let entry = ImportHistoryEntry(state: ImportSessionState(header: header), summary: summary,
                                       destination: "Photos library (no album)")
        XCTAssertEqual(entry.outcome, .finishedWithProblems)
        XCTAssertEqual(entry.notImported, 1)
        XCTAssertEqual(entry.cause, .readError(file: "DCIM/X.JPG"))
        XCTAssertTrue(entry.reportText().contains("Went to: Photos library (no album)"))
        XCTAssertTrue(entry.reportText().contains("(\(NSPOSIXErrorDomain) 5)"))

        store.record(entry)
        for index in 0..<(ImportHistoryStore.limit + 5) {
            var other = entry
            other.id = "older-\(index)"
            other.endedAt = Date(timeIntervalSince1970: TimeInterval(index))
            store.record(other)
        }
        let all = store.entries()
        XCTAssertEqual(all.count, ImportHistoryStore.limit)
        XCTAssertEqual(all.first?.id, "s1", "newest first")
        XCTAssertEqual(all.first?.cause, .readError(file: "DCIM/X.JPG"), "causes survive the round trip")
    }
}
