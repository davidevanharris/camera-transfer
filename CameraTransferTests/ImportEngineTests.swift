import XCTest
@testable import CameraTransfer

/// Records what was delivered; can fail chosen units.
final class FakeDestination: ImportDestination {
    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    var delivered: [String] = []
    var failingUnitIDs: Set<String> = []
    var returnsNoAsset = false
    var deliveredBytes: [String: Int] = [:]

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        if failingUnitIDs.contains(unit.id) {
            throw NSError(domain: "Photos", code: 3300, userInfo: [NSLocalizedDescriptionKey: "Photos refused it"])
        }
        for (file, item) in zip(stagedFiles, unit.items) {
            let data = try Data(contentsOf: file)
            deliveredBytes[item.id] = data.count
        }
        delivered.append(unit.id)
        return ImportReceipt(assetIdentifier: returnsNoAsset ? nil : "asset-\(delivered.count)", files: [])
    }
}

final class ImportEngineTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString)", isDirectory: true)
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
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: ImporterTests.base.addingTimeInterval(TimeInterval(index * 10)),
                                  modified: ImporterTests.base)
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination, free: Int64? = nil, ledger: ImportLedger? = nil) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                     ledger: ledger ?? ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                     stagingRoot: directory.appendingPathComponent("staging"),
                     freeSpace: { free })
    }

    private func run(_ engine: ImportEngine, _ state: ImportSessionState, _ units: [ImportUnit], includeFailed: Bool = false,
                     cancel: @escaping () -> Bool = { false }) async -> (ImportRunSummary, ImportSessionState) {
        await engine.run(state: state, units: units, includeFailed: includeFailed, isCancelled: cancel, onProgress: { _, _ in })
    }

    func testImportsEverythingInCaptureOrderAndRecordsIt() async throws {
        let source = makeSource(["P1.JPG", "P1.ORF", "P2.JPG", "V.MP4"])
        let destination = FakeDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        XCTAssertEqual(units.count, 3)
        let state = try engine.begin(units: units, options: ImportOptions())
        let (summary, final) = await run(engine, state, units)
        XCTAssertEqual(summary.imported, 3)
        XCTAssertEqual(destination.delivered, units.map(\.id))
        XCTAssertEqual(destination.deliveredBytes["DCIM/100/P1.ORF"], 101, "originals copied unchanged")
        XCTAssertTrue(final.isComplete)
        XCTAssertEqual(engine.ledger.entries().count, 4, "one ledger entry per file")
        XCTAssertEqual(engine.journal.load()?.isComplete, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("staging/\(state.header.sessionID)").path),
                       "staging cleaned up")
        // A second run on the same card finds everything already imported.
        let checker = ImportedChecker(providers: [LedgerProvider(identities: engine.ledger.identities())])
        XCTAssertTrue(source.items.allSatisfy { checker.reason(for: $0) == .importedByImporter })
    }

    func testFailureIsRecordedAndTheNextItemContinuesThenRetry() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        source.failingIDs = ["DCIM/100/B.JPG"]
        let destination = FakeDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        let (summary, final) = await run(engine, state, units)
        XCTAssertEqual(summary.imported, 2)
        // The card stopped answering for B: B stays to do (counted once, not also as failed).
        XCTAssertEqual(summary.leftByDisconnect.map(\.name), ["B.JPG"])
        XCTAssertFalse(summary.leftByDisconnect[0].reason.isEmpty)
        XCTAssertTrue(summary.failed.isEmpty)
        XCTAssertEqual(destination.delivered, ["DCIM/100/A.JPG", "DCIM/100/C.JPG"])

        source.failingIDs = []
        let (retry, after) = await run(engine, final, units, includeFailed: true)
        XCTAssertEqual(retry.imported, 1)
        XCTAssertTrue(after.isComplete)
        XCTAssertEqual(source.copyCount["DCIM/100/A.JPG"], 1, "finished items are never copied again")
    }

    func testPhotosWithoutConfirmedAssetCountsAsFailure() async throws {
        let source = makeSource(["A.JPG"])
        let destination = FakeDestination()
        destination.returnsNoAsset = true
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, final) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.imported, 0)
        XCTAssertEqual(summary.failed.count, 1)
        XCTAssertTrue(final.verifiedFileIDs.isEmpty)
        XCTAssertTrue(engine.ledger.entries().isEmpty)
    }

    func testCancelThenResumeNeverReimports() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG", "D.JPG"])
        let destination = FakeDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        let flag = ImportCancelFlag()
        source.beforeCopy = { item in
            if item.filename == "C.JPG" { flag.set(true) }
        }
        let (first, _) = await run(engine, state, units, cancel: { flag.isSet })
        XCTAssertTrue(first.cancelled)
        XCTAssertEqual(first.imported, 2)

        // The app is killed: a fresh engine loads the journal from disk.
        source.beforeCopy = nil
        flag.set(false)
        let reloaded = try XCTUnwrap(engine.journal.load())
        XCTAssertEqual(reloaded.remaining(includingFailed: false), ["DCIM/100/C.JPG", "DCIM/100/D.JPG"])
        let resumedEngine = makeEngine(source, destination)
        let (second, final) = await run(resumedEngine, reloaded, units)
        XCTAssertEqual(second.imported, 2)
        XCTAssertTrue(final.isComplete)
        XCTAssertEqual(destination.delivered, units.map(\.id), "each item delivered exactly once")
        XCTAssertEqual(source.copyCount["DCIM/100/A.JPG"], 1)
        XCTAssertEqual(source.copyCount["DCIM/100/B.JPG"], 1)
    }

    func testCrashAfterLedgerBeforeJournalIsNotImportedTwice() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let destination = FakeDestination()
        let ledger = ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl"))
        try ledger.append([ImportLedger.Entry(identity: source.items[0].identity, importedAt: Date(), destination: .photos, assetIdentifier: "x")])
        let engine = makeEngine(source, destination, ledger: ledger)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, final) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.skippedAlreadyImported, 1)
        XCTAssertEqual(summary.imported, 1)
        XCTAssertNil(source.copyCount["DCIM/100/A.JPG"])
        XCTAssertTrue(final.isComplete)
    }

    func testADeviceWithRoomForNoItemStopsInsteadOfSkippingEveryOne() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let destination = FakeDestination()
        // Room for nothing beyond the margin: the device is full. Every item used to be "skipped" in turn
        // (and Resume did not take skipped items); now the import stops, says so, and keeps them to do.
        let engine = makeEngine(source, destination, free: ImportSpace.margin + 150)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, final) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.imported, 0)
        XCTAssertEqual(summary.stopReason, .storageFull)
        XCTAssertTrue(summary.skippedForSpace.isEmpty)
        XCTAssertEqual(final.remaining(includingFailed: false).count, 2, "both stay to do for Resume")
        XCTAssertTrue(source.copyCount.isEmpty)
    }

    func testDeleteOnlyVerifiedFilesAndReportFailures() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        source.failingIDs = ["DCIM/100/B.JPG"]
        source.undeletableIDs = ["DCIM/100/C.JPG"]
        let destination = FakeDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        var options = ImportOptions()
        options.deleteAfterImport = true
        let (_, final) = await run(engine, try engine.begin(units: units, options: options), units)
        let report = await engine.deleteVerified(state: final, items: source.items)
        XCTAssertEqual(report.deleted, ["DCIM/100/A.JPG"])
        XCTAssertEqual(report.failed.map { $0.0 }, ["C.JPG"])
        XCTAssertNotNil(source.files["DCIM/100/B.JPG"], "a failed import is never deleted")
    }

    func testFolderDestinationFilesByCameraAndDate() async throws {
        let root = directory.appendingPathComponent("Documents")
        let destination = FolderImportDestination(kind: .appFolder, root: root)
        var item = ImportItem(id: "x", filename: "R0001.DNG", relativePath: "DCIM/R0001.DNG", kind: .raw, size: 3,
                              captureDate: ImporterTests.base, cameraModelName: "RICOH GR IV")
        item.cameraModelName = "RICOH GR IV"
        let staged = directory.appendingPathComponent("staged.dng")
        try Data("abc".utf8).write(to: staged)
        let unit = ImportUnit(items: [item])
        let receipt = try await destination.deliver(unit, stagedFiles: [staged], camera: ImportEngine.camera(for: unit))
        XCTAssertEqual(receipt.files.first?.path, root.appendingPathComponent("Ricoh GR IV/Imported/2025-10-09/R0001.DNG").path)
        let other = FolderImportDestination.folder(root: root, camera: nil, date: ImporterTests.base)
        XCTAssertTrue(other.path.hasSuffix("Other camera/Imported/2025-10-09"))
    }

    func testChunkedCopyVerifiesAndCleansUpOnCancel() throws {
        let source = directory.appendingPathComponent("big.bin")
        try Data(repeating: 7, count: 300_000).write(to: source)
        let target = directory.appendingPathComponent("out/big.bin")
        var reported: Int64 = 0
        try ChunkedFileCopier.copy(from: source, to: target, expectedSize: 300_000, chunkSize: 65_536,
                                   isCancelled: { false }, progress: { reported = $0 })
        XCTAssertEqual(reported, 300_000)
        XCTAssertEqual(try Data(contentsOf: target).count, 300_000)

        var chunks = 0
        let cancelled = directory.appendingPathComponent("out/cancelled.bin")
        XCTAssertThrowsError(try ChunkedFileCopier.copy(from: source, to: cancelled, expectedSize: 300_000, chunkSize: 65_536,
                                                        isCancelled: { chunks += 1; return chunks > 2 }))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("out").path)
        XCTAssertEqual(leftovers, ["big.bin"], "no partial file left behind")

        XCTAssertThrowsError(try ChunkedFileCopier.copy(from: source, to: cancelled, expectedSize: 1, isCancelled: { false })) { error in
            guard case ImportSourceError.sizeMismatch = error else { return XCTFail("expected a size mismatch") }
        }
    }
}
