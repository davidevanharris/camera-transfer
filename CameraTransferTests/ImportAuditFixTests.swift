import XCTest
@testable import CameraTransfer

/// Regression tests for the import audit (findings by number). Synthetic data and in-memory fakes
/// only: no camera, card reader or drone is involved.
final class ImportAuditFixTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("auditfix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    private func makeSource(_ names: [String], id: String = "memory") -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index + 1), count: 200 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)),
                                  modified: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(id: id, items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"),
                                  freeSpace: { nil })
        engine.inFlightRecheckDelays = [0.01, 0.01]
        return engine
    }

    private func run(_ engine: ImportEngine, _ state: ImportSessionState, _ units: [ImportUnit],
                     includeFailed: Bool = false, stagedOnly: Bool = false) async -> (ImportRunSummary, ImportSessionState) {
        await engine.run(state: state, units: units, includeFailed: includeFailed, mode: .pipelined,
                         stagedOnly: stagedOnly, isCancelled: { false }, onProgress: { _, _ in })
    }

    private let morning = Date(timeIntervalSince1970: 1_700_000_000)

    @MainActor
    private func waitUntilIdle(_ model: ImporterModel) async {
        for _ in 0..<500 where model.isImporting || model.isScanning {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func stagedURL(_ state: ImportSessionState, unitID: String, engine: ImportEngine) throws -> URL {
        let record = try XCTUnwrap(state.stagedRecords[unitID]?.files.first)
        return engine.stagingRoot
            .appendingPathComponent(ImportJournal.folderName(state.header.sessionID), isDirectory: true)
            .appendingPathComponent(record.stagedPath)
    }

    // MARK: Finding 1: files left out of the import, end to end

    /// JPEG Only on a card of pairs: the engine imports the JPEGs and the old verdict said "safe";
    /// the RAWs that never became units are counted and the Done line says so.
    func testAJPEGOnlyRunLeavesTheRAWsCountedAsNotImported() async throws {
        let source = makeSource(["A.JPG", "A.ARW", "B.JPG", "B.ARW"])
        var options = ImportOptions()
        options.what = .jpegOnly
        let units = ImportPlanner.units(for: source.items, options: options)
        XCTAssertEqual(units.count, 2)
        let engine = makeEngine(source, FakeBatchDestination())
        let begun = try engine.begin(units: units, options: options)
        let (_, after) = await run(engine, begun, units)
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [after], forCard: "memory"), .safe)
        let notImported = CardRemovalSafety.filesNotInAnyImport(listed: source.items, sessions: [after], forCard: "memory", reasons: [:])
        XCTAssertEqual(notImported, 2)
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 2
        input.added = 2
        input.newlyAdded = 2
        input.notImported = notImported
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertNil(block.cardDoneLine)
        XCTAssertEqual(block.cardKeepLine, "This import is copied. 2 other files on the card were not imported. Check before formatting.")
    }

    // MARK: Finding 4: a re-copy never takes the old staged copy away first

    /// A staged copy that is no longer complete, and a card that cannot be read: the old code
    /// deleted the folder and kept the record, so the card counted as "off the card" with nothing on
    /// this device. Now the record goes and the unit is only on the card.
    func testAnIncompleteStagedCopyAndAFailedReReadLeaveTheUnitOnlyOnTheCard() async throws {
        let source = makeSource(["A.JPG"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let unitID = units[0].id
        destination.failingUnitIDs = [unitID]
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, first) = await run(engine, begun, units)
        XCTAssertNotNil(first.stagedRecords[unitID], "Photos refused it: the copy is kept")
        // The copy on this device is cut short.
        let url = try stagedURL(first, unitID: unitID, engine: engine)
        try Data([1, 2, 3]).write(to: url)
        source.errorsByID[units[0].items[0].id] = NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        destination.failingUnitIDs = []
        let (_, second) = await run(engine, first, units, includeFailed: true)
        XCTAssertNil(second.stagedRecords[unitID], "an incomplete copy is no copy")
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [second], forCard: "memory"), .keep(1))
        XCTAssertFalse(ImportCardStage.isOffTheCard(unitID, state: second))
        // Read back from the journal the same way.
        let reloaded = try XCTUnwrap(ImportJournal(directory: directory.appendingPathComponent("journal"))
            .load(sessionID: begun.header.sessionID))
        XCTAssertNil(reloaded.stagedRecords[unitID])
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [reloaded], forCard: "memory"), .keep(1))
    }

    /// A complete staged copy that must be copied again (delete-after-import needs a checksum) and a
    /// card that cannot be read: the old copy stays where its record says.
    func testACompleteStagedCopySurvivesAFailedReCopy() async throws {
        let source = makeSource(["A.JPG"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let unitID = units[0].id
        destination.failingUnitIDs = [unitID]
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, first) = await run(engine, begun, units)
        let url = try stagedURL(first, unitID: unitID, engine: engine)
        let bytes = try Data(contentsOf: url)
        var state = first
        state.header.options.deleteAfterImport = true
        source.errorsByID[units[0].items[0].id] = NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        destination.failingUnitIDs = []
        let (_, second) = await run(engine, state, units, includeFailed: true)
        XCTAssertNotNil(second.stagedRecords[unitID])
        XCTAssertEqual(try Data(contentsOf: url), bytes, "the kept copy is still there, unchanged")
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [second], forCard: "memory"), .safe,
                       "the copy on this device is real")
    }

    func testASuccessfulReCopyReplacesTheOldFolderAndLeavesNoScratchFolders() async throws {
        let source = makeSource(["A.JPG"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let unitID = units[0].id
        destination.failingUnitIDs = [unitID]
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, first) = await run(engine, begun, units)
        let url = try stagedURL(first, unitID: unitID, engine: engine)
        try Data([9]).write(to: url)
        destination.failingUnitIDs = [unitID]
        let (_, second) = await run(engine, first, units, includeFailed: true)
        let again = try stagedURL(second, unitID: unitID, engine: engine)
        XCTAssertEqual(try Data(contentsOf: again), source.files[units[0].items[0].id], "copied again in full")
        let folder = again.deletingLastPathComponent()
        let siblings = try FileManager.default.contentsOfDirectory(atPath: folder.deletingLastPathComponent().path)
        XCTAssertFalse(siblings.contains { $0.hasSuffix(".new") || $0.hasSuffix(".old") }, "\(siblings)")
    }

    func testTheStagingSwapPutsTheOldFolderBackWhenTheNewOneIsMissing() throws {
        let target = directory.appendingPathComponent("3", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try Data([1]).write(to: target.appendingPathComponent("A.JPG"))
        XCTAssertThrowsError(try ImportStagingSwap.replace(target, with: directory.appendingPathComponent("3.new")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent("A.JPG").path))
    }

    // MARK: Finding 8: a camera listing cut at 5 minutes

    func testAListingCutShortIsKnownAsIncomplete() {
        XCTAssertNil(DeviceListing.cutShortPercent(catalogComplete: true, percent: 40))
        XCTAssertNil(DeviceListing.cutShortPercent(catalogComplete: false, percent: 100))
        XCTAssertEqual(DeviceListing.cutShortPercent(catalogComplete: false, percent: 62), 62)
        XCTAssertEqual(DeviceListing.cutShortPercent(catalogComplete: false, percent: -3), 0)
    }

    func testNoLineSaysTheCardCanBeRemovedWhileItsListingIsIncomplete() throws {
        var input = ImportStatusInput(cardName: "Camera")
        input.stage = .ended
        input.total = 10
        input.added = 10
        input.newlyAdded = 10
        input.incompleteListing = 62
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertNil(block.cardDoneLine)
        XCTAssertEqual(block.cardKeepLine, "Only 62% of the card could be read. Keep the card and check it before formatting.")
        let note = try XCTUnwrap(ImportNotificationWording.content(card: "Camera", block: block, input: input))
        XCTAssertEqual(note.body, "10 photos added to Photos. Only 62% of the card could be read. Keep the card and check it before formatting.")
        let text = ImportCardStage.message(notCopied: 0, keepForDelete: false, incompleteListing: 62)
        XCTAssertFalse(text.contains("remove"), text)
        var running = ImportStatusInput(cardName: "Camera")
        running.stage = .running
        running.cardFinished = true
        running.total = 4
        running.incompleteListing = 62
        XCTAssertNil(try XCTUnwrap(ImportStatusWording.block(running)).cardDoneLine)
    }

    @MainActor
    func testTheModelReadsAnIncompleteListingFromTheConnectedCard() async {
        let source = makeSource(["A.JPG"], id: "slow-camera")
        source.incompleteListingPercent = 40
        let model = ImporterModel()
        model.useExtraSource(source)
        await waitUntilIdle(model)
        XCTAssertEqual(model.cardListingIncomplete(forSource: "slow-camera"), 40)
        source.incompleteListingPercent = nil
        XCTAssertNil(model.cardListingIncomplete(forSource: "slow-camera"))
        XCTAssertNil(model.cardListingIncomplete(forSource: "not-connected"))
    }


}
