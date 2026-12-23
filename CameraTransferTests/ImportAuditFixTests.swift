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
        XCTAssertEqual(block.cardKeepLine, "Everything in this import is copied. 2 other files on the card were not imported. Check before formatting.")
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

    /// A RAW+JPEG pair whose JPEG copy here is cut short: the record goes (only on the card), but the
    /// good RAW copy may be the only one left (the card may be formatted by now). It is moved to
    /// "Recovered imports", never deleted with the staging folder at the end of the run.
    func testTheGoodHalfOfAnIncompleteStagedPairIsRecoveredNotDeleted() async throws {
        let source = makeSource(["A.JPG", "A.ARW"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        XCTAssertEqual(units.count, 1, "one pair")
        let unitID = units[0].id
        destination.failingUnitIDs = [unitID]
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, first) = await run(engine, begun, units)
        let record = try XCTUnwrap(first.stagedRecords[unitID])
        XCTAssertEqual(record.files.count, 2)
        let folder = engine.stagingRoot.appendingPathComponent(ImportJournal.folderName(begun.header.sessionID), isDirectory: true)
        let jpeg = try XCTUnwrap(record.files.first { $0.filename == "A.JPG" })
        let raw = try XCTUnwrap(record.files.first { $0.filename == "A.ARW" })
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent(jpeg.stagedPath))
        let rawBytes = try Data(contentsOf: folder.appendingPathComponent(raw.stagedPath))
        // The card was formatted: nothing can be read from it.
        for item in units[0].items { source.errorsByID[item.id] = NSError(domain: NSPOSIXErrorDomain, code: Int(EIO)) }
        destination.failingUnitIDs = []
        let (_, second) = await run(engine, first, units, includeFailed: true)
        XCTAssertNil(second.stagedRecords[unitID], "an incomplete copy is no copy")
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [second], forCard: "memory"), .keep(1))
        let recovered = directory
            .appendingPathComponent(ImportStagingJanitor.recoveredFolderName, isDirectory: true)
            .appendingPathComponent(folder.lastPathComponent, isDirectory: true)
            .appendingPathComponent("A.ARW")
        XCTAssertEqual(try Data(contentsOf: recovered), rawBytes, "the good RAW copy is kept, in Recovered imports")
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

    /// Review item 8: the app ended between "move old aside" and "move new in". The next run puts the
    /// recorded copy back from "<folder>.old", reuses it (no second card read) and leaves no scratch folders.
    func testASwapCutShortByTheAppEndingIsPutBack() async throws {
        let source = makeSource(["A.JPG"])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let unitID = units[0].id
        destination.failingUnitIDs = [unitID]
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, first) = await run(engine, begun, units)
        let folder = try stagedURL(first, unitID: unitID, engine: engine).deletingLastPathComponent()
        let parent = folder.deletingLastPathComponent()
        let fileManager = FileManager.default
        try fileManager.moveItem(at: folder, to: parent.appendingPathComponent(folder.lastPathComponent + ".old"))
        let unrecorded = parent.appendingPathComponent(folder.lastPathComponent + ".new")
        try fileManager.createDirectory(at: unrecorded, withIntermediateDirectories: true)
        try Data([7]).write(to: unrecorded.appendingPathComponent("A.JPG"))
        XCTAssertEqual(source.copyCount[units[0].items[0].id], 1)

        let (_, second) = await run(engine, first, units, includeFailed: true)
        XCTAssertEqual(source.copyCount[units[0].items[0].id], 1, "the recorded copy was reused, not read again")
        if second.stagedRecords[unitID] != nil {
            let again = try stagedURL(second, unitID: unitID, engine: engine)
            XCTAssertEqual(try Data(contentsOf: again), source.files[units[0].items[0].id])
        }
        let siblings = (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? []
        XCTAssertFalse(siblings.contains { $0.hasSuffix(".new") || $0.hasSuffix(".old") }, "\(siblings)")
    }

    func testFinishInterruptedLeavesACompleteSwapAlone() throws {
        let target = directory.appendingPathComponent("4", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let aside = directory.appendingPathComponent("4.old", isDirectory: true)
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        XCTAssertFalse(ImportStagingSwap.finishInterrupted(target), "the folder is there: nothing to put back")
        XCTAssertFalse(ImportStagingSwap.finishInterrupted(directory.appendingPathComponent("5", isDirectory: true)), "no .old")
    }

    func testTheStagingSwapPutsTheOldFolderBackWhenTheNewOneIsMissing() throws {
        let target = directory.appendingPathComponent("3", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try Data([1]).write(to: target.appendingPathComponent("A.JPG"))
        XCTAssertThrowsError(try ImportStagingSwap.replace(target, with: directory.appendingPathComponent("3.new")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent("A.JPG").path))
    }

    // MARK: Finding 3: resume checks it is the same card and the same files

    private func resumeSession(names: [String], sizes: [Int64]?, volume: String? = nil, sourceID: String = "card") -> ImportSessionState {
        let ids = names.map { "DCIM/100MSDCF/" + $0 }
        let header = ImportSessionState.Header(sessionID: "resume-\(names.count)", sourceID: sourceID, sourceName: "CARD_A",
                                               options: ImportOptions(), units: ids.map { [$0] }, unitNames: names,
                                               startedAt: Date(timeIntervalSince1970: 0), sourceVolume: volume, unitBytes: sizes)
        return ImportSessionState(header: header)
    }

    private func listing(_ names: [String], sizes: [Int64]) -> [String: ImportItem] {
        var result: [String: ImportItem] = [:]
        for (name, size) in zip(names, sizes) {
            let id = "DCIM/100MSDCF/" + name
            result[id] = ImportItem(id: id, filename: name, relativePath: id, kind: .raw, size: size)
        }
        return result
    }

    func testAFileWithTheSamePathButAnotherSizeIsNotTakenForTheSessionsFile() {
        let state = resumeSession(names: ["DSC00001.ARW", "DSC00002.ARW"], sizes: [24_000_000, 25_000_000])
        let otherCard = listing(["DSC00001.ARW", "DSC00002.ARW"], sizes: [24_000_000, 26_000_000])
        let built = ImportResumeUnits.build(state: state, listed: otherCard, cardIsOpen: true)
        XCTAssertEqual(built.units.map(\.id), ["DCIM/100MSDCF/DSC00001.ARW"])
        XCTAssertEqual(built.unlisted, ["DCIM/100MSDCF/DSC00002.ARW"], "stays to do, on the card it came from")
        let plan = ImportResumePlan.make(state: state, built: built)
        XCTAssertEqual(plan.missing, 1)
    }

    func testTheSameFilesStillResume() {
        let state = resumeSession(names: ["DSC00001.ARW"], sizes: [24_000_000])
        let built = ImportResumeUnits.build(state: state, listed: listing(["DSC00001.ARW"], sizes: [24_000_000]), cardIsOpen: true)
        XCTAssertEqual(built.units.count, 1)
        XCTAssertTrue(built.unlisted.isEmpty)
        // Older records without sizes keep working as before.
        let old = resumeSession(names: ["DSC00001.ARW"], sizes: nil)
        XCTAssertEqual(ImportResumeUnits.build(state: old, listed: listing(["DSC00001.ARW"], sizes: [5]), cardIsOpen: true).units.count, 1)
    }

    func testAStagedCopyIsUsedWhenTheCardsFileHasAnotherSize() {
        var state = resumeSession(names: ["DSC00001.ARW"], sizes: nil)
        let id = "DCIM/100MSDCF/DSC00001.ARW"
        let original = ImportItem(id: id, filename: "DSC00001.ARW", relativePath: id, kind: .raw, size: 100)
        state.apply(.init(unitID: id, status: .staged(StagedUnitRecord(files: [StagedFileRecord(item: original, stagedPath: "0/DSC00001.ARW", sha256: nil)]))))
        let built = ImportResumeUnits.build(state: state, listed: listing(["DSC00001.ARW"], sizes: [999]), cardIsOpen: true)
        XCTAssertEqual(built.units.first?.items.first?.size, 100, "the staged copy, not the other card's file")
    }

    func testADifferentCardIsOnlyKnownWhenBothIdentitiesAreKnown() {
        XCTAssertTrue(ImportResumeUnits.isDifferentCard(recorded: "uuid:A", current: "uuid:B"))
        XCTAssertFalse(ImportResumeUnits.isDifferentCard(recorded: "uuid:A", current: "uuid:A"))
        XCTAssertFalse(ImportResumeUnits.isDifferentCard(recorded: nil, current: "uuid:B"))
        XCTAssertFalse(ImportResumeUnits.isDifferentCard(recorded: "uuid:A", current: nil))
        XCTAssertFalse(ImportResumeUnits.isDifferentCard(recorded: "", current: "uuid:B"))
    }

    @MainActor
    func testResumeRefusesAnotherCardWithTheSameSourceID() async {
        let names = ["DSC00001.ARW"]
        let model = ImporterModel()
        let source = InMemoryImportSource(id: "card", displayName: "CARD_B", items: Array(listing(names, sizes: [10]).values), files: [:])
        source.volumeIdentity = "uuid:B"
        model.useExtraSource(source)
        for _ in 0..<200 where model.isScanning { try? await Task.sleep(nanoseconds: 20_000_000) }
        let state = resumeSession(names: names, sizes: [10], volume: "uuid:A")
        model.resume(state)
        XCTAssertFalse(model.isImporting, "another card's files are never imported as this session's")
        XCTAssertEqual(model.resumeNote, "This doesn\u{2019}t look like the card this import came from. Connect CARD_A, then tap Resume.")
        XCTAssertEqual(model.pendingResume?.header.sessionID, state.header.sessionID, "Resume stays offered")
    }

    // MARK: Finding 2: a wrapped file counter is not "the same photo"

    private func identity(_ path: String, at date: Date, size: Int64 = 24_000_000) -> ContentIdentity {
        ContentIdentity(filename: "DSC00001.ARW", size: size, captureDate: date, path: path, modified: nil)
    }

    func testALedgerMatchAtAWholeHourNeedsTheSamePath() {
        let imported = identity("DCIM/100MSDCF/DSC00001.ARW", at: morning)
        // The counter wrapped: same name and size, another folder, three hours later to the second.
        let wrapped = identity("DCIM/101MSDCF/DSC00001.ARW", at: morning.addingTimeInterval(3 * 3600))
        XCTAssertFalse(imported.matches(wrapped), "a different photo is never taken for one imported before")
        XCTAssertFalse(LedgerProvider(identities: [imported]).importedReason(for: ImportItem(
            id: "x", filename: "DSC00001.ARW", relativePath: "DCIM/101MSDCF/DSC00001.ARW", kind: .raw, size: 24_000_000,
            captureDate: morning.addingTimeInterval(3 * 3600))) != nil)
    }

    func testTheSameFileReadAgainInAnotherTimeZoneIsStillRecognised() {
        let imported = identity("DCIM/100MSDCF/DSC00001.ARW", at: morning)
        XCTAssertTrue(imported.matches(identity("DCIM/100MSDCF/DSC00001.ARW", at: morning.addingTimeInterval(3600))),
                      "same path, clock read one hour apart: the same file")
        XCTAssertTrue(imported.matches(identity("DCIM/100MSDCF/DSC00001.ARW", at: morning)))
        XCTAssertTrue(imported.matches(identity("DCIM/105MSDCF/DSC00001.ARW", at: morning.addingTimeInterval(1))),
                      "the same second in another folder still matches (a re-inserted card read through another path)")
    }

    private func libraryRecord(_ name: String, created: Date) -> LibraryAssetRecord {
        LibraryAssetRecord(id: UUID().uuidString, filenames: [name], created: Int64(created.timeIntervalSince1970), width: 0, height: 0)
    }

    private func cardItem(_ name: String, at date: Date) -> ImportItem {
        ImportItem(id: name, filename: name, relativePath: "DCIM/100/" + name, kind: .raw, size: 1, captureDate: date)
    }

    /// The card's photos are in Photos with a 9-hour offset (camera clock in local time). One photo
    /// after the counter wrapped has a same-name item in Photos at a 3-hour offset by chance.
    func testAPhotosNameMatchAtAnotherOffsetThanTheCardsIsNotAlreadyInPhotos() {
        var records: [LibraryAssetRecord] = []
        var items: [ImportItem] = []
        for index in 0..<20 {
            let name = String(format: "DSC%05d.ARW", index + 2)
            let shot = morning.addingTimeInterval(TimeInterval(index * 60))
            records.append(libraryRecord(name, created: shot.addingTimeInterval(-9 * 3600)))
            items.append(cardItem(name, at: shot))
        }
        let wrapped = cardItem("DSC00001.ARW", at: morning.addingTimeInterval(5_000))
        records.append(libraryRecord("DSC00001.ARW", created: wrapped.captureDate!.addingTimeInterval(3 * 3600)))
        items.append(wrapped)
        let provider = LibraryIndexProvider(records: records)
        XCTAssertNotNil(provider.importedReason(for: wrapped), "the old rule took it for one in Photos")
        let card = provider.restricted(to: items)
        XCTAssertEqual(card.allowedHourOffsets, [-9])
        XCTAssertNil(card.importedReason(for: wrapped), "a random offset is not the card's")
        XCTAssertEqual(items.filter { card.importedReason(for: $0) != nil }.count, 20, "the real ones still are")
    }

    func testACardInOneTimeZoneWithoutOffsetAndASecondTripAreBothRecognised() {
        var records: [LibraryAssetRecord] = []
        var items: [ImportItem] = []
        for index in 0..<10 {
            let name = "A\(index).JPG"
            let shot = morning.addingTimeInterval(TimeInterval(index * 60))
            records.append(libraryRecord(name, created: shot))
            items.append(cardItem(name, at: shot))
        }
        for index in 0..<4 {
            let name = "B\(index).JPG"
            let shot = morning.addingTimeInterval(TimeInterval(86_400 * 30 + index * 60))
            records.append(libraryRecord(name, created: shot.addingTimeInterval(3600)))
            items.append(cardItem(name, at: shot))
        }
        let card = LibraryIndexProvider(records: records).restricted(to: items)
        XCTAssertEqual(card.allowedHourOffsets, [0, 1])
        XCTAssertEqual(items.filter { card.importedReason(for: $0) != nil }.count, 14)
    }

    // MARK: Finding 7: stable ids for a camera's files on two card slots

    func testTheSamePathOnTwoSlotsGetsTwoStableIDsInEitherOrder() {
        let path = "DCIM/100MSDCF/DSC00001.ARW"
        var first = DeviceItemIDs()
        let a1 = first.assign(path: path, storage: "SLOT 1", handle: "11")
        let b1 = first.assign(path: path, storage: "SLOT 2", handle: "22")
        var second = DeviceItemIDs()
        let b2 = second.assign(path: path, storage: "SLOT 2", handle: "98")
        let a2 = second.assign(path: path, storage: "SLOT 1", handle: "99")
        XCTAssertEqual(a1, "SLOT 1/" + path)
        XCTAssertEqual(b1, "SLOT 2/" + path)
        XCTAssertEqual(a1, a2, "slot 1's file keeps its id whatever the listing order and handles")
        XCTAssertEqual(b1, b2)
        XCTAssertNil(first.resolve(path), "an old id that could be either slot's file resolves to neither")
        XCTAssertEqual(first.resolve(a1), a1)
    }

    func testAnOlderRecordsIDStillResolvesWhenOnlyOneFileHasThatPath() {
        var ids = DeviceItemIDs()
        let id = ids.assign(path: "DCIM/100MSDCF/DSC00001.ARW", storage: "CARD", handle: "1")
        XCTAssertEqual(ids.resolve("DCIM/100MSDCF/DSC00001.ARW"), id)
        XCTAssertNil(ids.resolve("DCIM/100MSDCF/DSC00001.ARW#7"), "the second-file form was never stable")
        var plain = DeviceItemIDs()
        XCTAssertEqual(plain.assign(path: "DCIM/100/IMG_1.JPG", storage: "", handle: "1"), "DCIM/100/IMG_1.JPG",
                       "a card with nothing above DCIM keeps the ids it always had")
    }

    func testSplittingAFilesFolders() {
        XCTAssertEqual(DeviceItemIDs.split(["SLOT1", "DCIM", "100", "A.JPG"]).storage, "SLOT1")
        XCTAssertEqual(DeviceItemIDs.split(["SLOT1", "DCIM", "100", "A.JPG"]).path, "DCIM/100/A.JPG")
        XCTAssertEqual(DeviceItemIDs.split(["DCIM", "100", "A.JPG"]).storage, "")
        XCTAssertEqual(DeviceItemIDs.split(["PRIVATE", "M4ROOT", "C0001.MP4"]).path, "PRIVATE/M4ROOT/C0001.MP4")
    }

    /// Only the size is compared: the camera framework may fill in or change a file's date after the
    /// listing, and a file refused for that would fail as "unknown" on every copy.
    func testACameraFileMustStillHaveTheListedSizeButItsDateMayChange() {
        let item = ImportItem(id: "x", filename: "DSC00001.ARW", relativePath: "DCIM/100/DSC00001.ARW", kind: .raw,
                              size: 24_000_000, captureDate: morning)
        XCTAssertTrue(DeviceFileMatch.matches(item, size: 24_000_000))
        XCTAssertFalse(DeviceFileMatch.matches(item, size: 24_000_001))
        let unknownSize = ImportItem(id: "y", filename: "DSC00002.ARW", relativePath: "DCIM/100/DSC00002.ARW", kind: .raw, size: 0)
        XCTAssertTrue(DeviceFileMatch.matches(unknownSize, size: 24_000_000), "no listed size: nothing to compare")
    }

    func testAnOlderSessionsUnitsAreFoundUnderTheNewIDs() {
        let old = "DCIM/100MSDCF/DSC00001.ARW"
        let header = ImportSessionState.Header(sessionID: "old", sourceID: "device:1", sourceName: "CAMERA", options: ImportOptions(),
                                               units: [[old]], unitNames: ["DSC00001.ARW"], startedAt: Date(timeIntervalSince1970: 0),
                                               unitBytes: [10])
        let state = ImportSessionState(header: header)
        let listedItem = ImportItem(id: "SLOT 1/" + old, filename: "DSC00001.ARW", relativePath: old, kind: .raw, size: 10)
        let built = ImportResumeUnits.build(state: state, listed: [listedItem.id: listedItem], cardIsOpen: true)
        XCTAssertEqual(built.units.first?.id, old, "the unit keeps the id its journal knows")
        XCTAssertTrue(built.unlisted.isEmpty)
        XCTAssertEqual(CardRemovalSafety.filesNotInAnyImport(listed: [listedItem], sessions: [state], forCard: "device:1", reasons: [:]), 0)
        // Two slots with that path: neither is taken for the old record's file.
        let other = ImportItem(id: "SLOT 2/" + old, filename: "DSC00001.ARW", relativePath: old, kind: .raw, size: 10)
        let ambiguous = ImportResumeUnits.build(state: state, listed: [listedItem.id: listedItem, other.id: other], cardIsOpen: true)
        XCTAssertTrue(ambiguous.units.isEmpty)
        XCTAssertEqual(ambiguous.unlisted, [old])
    }

    /// A file rewritten on the card since the import began (another size): that unit fails with a clear
    /// reason and the rest of the resume goes on; the run is not stopped as "card disconnected".
    func testAFileThatChangedOnTheCardFailsAloneInsteadOfStoppingAsDisconnected() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let engine = makeEngine(source, FakeBatchDestination())
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        // The camera rewrote A (rated in camera): it is listed again with another size.
        var listed = Dictionary(uniqueKeysWithValues: source.items.map { ($0.id, $0) })
        let a = try XCTUnwrap(source.items.first { $0.filename == "A.JPG" })
        listed[a.id] = ImportItem(id: a.id, filename: a.filename, relativePath: a.relativePath, kind: a.kind,
                                  size: a.size + 512, captureDate: a.captureDate, modified: a.modified)
        let built = ImportResumeUnits.build(state: begun, listed: listed, cardIsOpen: true)
        let changed = ImportResumeUnits.changedOnCard(state: begun, listed: listed, cardIsOpen: true)
        let unitA = try XCTUnwrap(units.first { $0.name.hasPrefix("A") }).id
        XCTAssertEqual(changed, [unitA])
        XCTAssertEqual(built.units.count, 1, "A is not read as this import's file")
        XCTAssertFalse(ImportResumeUnits.changedOnCard(state: begun, listed: listed, cardIsOpen: false).contains(unitA),
                       "nothing is said about a card that is not open")

        let (summary, after) = await engine.run(state: begun, units: built.units, mode: .pipelined, unlistedStayOnCard: true,
                                                changedOnCard: changed, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertNil(summary.stopCause, "not \"card disconnected\": the card is there")
        XCTAssertEqual(summary.failed.map(\.reason), [ImportResumeUnits.changedOnCardReason])
        XCTAssertEqual(summary.leftOnCard, 0)
        if case .failed(let reason) = after.status(of: unitA) {
            XCTAssertEqual(reason, ImportResumeUnits.changedOnCardReason)
        } else {
            XCTFail("A should have failed, not \(after.status(of: unitA))")
        }
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [after], forCard: "memory"), .keep(1), "A is still only on the card")
    }

    // MARK: Finding 5: an import paused in the background

    /// A session whose units are all copied here and wait for Photos (no card needed).
    private func stagedSession(_ source: InMemoryImportSource, engine: ImportEngine) async throws -> (ImportSessionState, [ImportUnit]) {
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let failing = FakeBatchDestination()
        failing.failingUnitIDs = Set(units.map(\.id))
        let refusing = ImportEngine(source: source, destination: failing, journal: engine.journal, ledger: engine.ledger,
                                    log: engine.log, stagingRoot: engine.stagingRoot, freeSpace: { nil })
        let begun = try refusing.begin(units: units, options: ImportOptions())
        let (_, failed) = await run(refusing, begun, units)
        var state = failed
        for unit in units {
            let record = try XCTUnwrap(state.stagedRecords[unit.id])
            let event = ImportSessionState.Event(unitID: unit.id, status: .staged(record))
            state.apply(event)
            try engine.journal.record(event, sessionID: state.header.sessionID)
        }
        return (state, units)
    }

    /// A run that only adds copies already here took no background time at all, so iOS suspended
    /// the app with no clean pause. Now every run holds one from its start.
    @MainActor
    func testARunThatOnlyAddsCopiesHoldsBackgroundTimeFromItsStart() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let engine = makeEngine(source, FakeBatchDestination())
        let (state, _) = try await stagedSession(source, engine: engine)
        let model = ImporterModel()
        model.engineFactory = { [unowned self] source, _ in self.makeEngine(source, FakeBatchDestination()) }
        var names: [String] = []
        let activity = ImportBackgroundActivity()
        activity.beginTask = { name, _ in
            names.append(name)
            return UIBackgroundTaskIdentifier(rawValue: names.count)
        }
        activity.endTask = { _ in }
        model.background = activity
        model.continueStaged(state)
        XCTAssertEqual(names.first, "Import Adding to Photos", "taken as the run starts, before any item")
        await waitUntilIdle(model)
        XCTAssertNotNil(model.summary)
    }

    /// The item hooks hop to the main actor: one that arrives after the run finished must not open a
    /// background task that nothing ends (its expiry would pause an import that is over).
    @MainActor
    func testABackgroundTaskAskedForAfterTheRunFinishedIsNotStarted() {
        let activity = ImportBackgroundActivity()
        var begun: [String] = []
        var ended: [UIBackgroundTaskIdentifier] = []
        activity.beginTask = { name, _ in
            begun.append(name)
            return UIBackgroundTaskIdentifier(rawValue: begun.count)
        }
        activity.endTask = { ended.append($0) }
        activity.start(title: "Importing from Card A", subtitle: "2 items", totalBytes: 100)
        activity.beginItem("A.JPG")
        activity.finish(success: true)
        XCTAssertEqual(ended.count, 1)
        activity.beginItem("B.JPG")
        XCTAssertEqual(begun, ["Import A.JPG"], "nothing begun after the run finished")
        activity.start(title: "Importing from Card A", subtitle: "1 item", totalBytes: 50)
        activity.beginItem("C.JPG")
        XCTAssertEqual(begun.last, "Import C.JPG", "the next run takes background time again")
        activity.finish(success: true)
    }

    /// After a pause in the background a camera's old file list is stale (iOS closed its session):
    /// it is read again before the import goes on, and the person is told it continues.
    @MainActor
    func testAfterABackgroundPauseACameraIsReadAgainAndTheImportSaysItContinues() async throws {
        let source = makeSource(["A.JPG", "B.JPG"], id: "camera")
        source.needsListingAfterSuspension = true
        let engine = makeEngine(source, FakeBatchDestination())
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let model = ImporterModel()
        model.engineFactory = { [unowned self] source, _ in self.makeEngine(source, FakeBatchDestination()) }
        model.useExtraSource(source)
        await waitUntilIdle(model)
        XCTAssertEqual(source.listCount, 1)
        model.unfinishedSessions = [begun]
        model.continueAfterBackgroundPause(begun)
        await waitUntilIdle(model)
        XCTAssertEqual(source.listCount, 2, "the camera is read again first")
        XCTAssertNotNil(model.summary, "then the import went on by itself")
        XCTAssertEqual(model.message, "Import paused when the app was in the background. Continuing.")
    }

    func testTheSystemProgressCountsCopyingAsWellAsAdding() {
        var snapshot = ImportProgressSnapshot()
        snapshot.bytesTotal = 1_000
        snapshot.cardBytesDone = 600
        snapshot.bytesDone = 0
        XCTAssertEqual(ImportBackgroundProgress.bytes(snapshot), 300, "a long video being read moves the bar")
        snapshot.cardBytesDone = 1_000
        snapshot.bytesDone = 1_000
        XCTAssertEqual(ImportBackgroundProgress.bytes(snapshot), 1_000)
        snapshot.cardBytesDone = 5_000
        XCTAssertEqual(ImportBackgroundProgress.bytes(snapshot), 1_000, "never above the run's bytes")
    }

    // MARK: Finding 6: a device that is gone is "not available", not a read error

    func testAFailedDownloadFromAClosedOrGoneDeviceIsNotAvailable() {
        XCTAssertEqual(DeviceCopyRecovery.afterFailure(connected: false, changed: false, sessionOpen: false, stalled: false), .notAvailable)
        XCTAssertEqual(DeviceCopyRecovery.afterFailure(connected: true, changed: false, sessionOpen: false, stalled: false), .listAgainAndRetry,
                       "the session closed (the app was suspended): read the card again")
        XCTAssertEqual(DeviceCopyRecovery.afterFailure(connected: true, changed: true, sessionOpen: true, stalled: false), .listAgainAndRetry)
        XCTAssertEqual(DeviceCopyRecovery.afterFailure(connected: true, changed: false, sessionOpen: true, stalled: true), .listAgainAndRetry)
        XCTAssertEqual(DeviceCopyRecovery.afterFailure(connected: true, changed: false, sessionOpen: true, stalled: false), .fail,
                       "a real read error of one file stays a failure of that file")
        XCTAssertTrue(DeviceCopyRecovery.retryFailedMeansGone(sessionOpen: false))
        XCTAssertFalse(DeviceCopyRecovery.retryFailedMeansGone(sessionOpen: true),
                       "a second stall with the camera still open fails that file; the rest of the card goes on")
        XCTAssertEqual(ImportFailureClassifier.classify(ImportSourceError.notAvailable("Camera"), phase: .copying, file: "A", needed: nil, free: nil),
                       .sourceDisconnected, "so the run pauses and resumes instead of failing every file")
    }

    // MARK: Finding 9: a camera that stops answering

    func testADownloadWithNoProgressIsGivenUpOn() async {
        let stalled = StallFlag()
        let started = Date()
        do {
            let _: Void = try await StallGuard.run(limit: 0.3, poll: 0.05, onStall: { stalled.set() }) { _, _ in
                // The camera never answers.
            }
            XCTFail("waited for ever")
        } catch {
            XCTAssertTrue(error is DeviceDownloadStall, "\(error)")
        }
        XCTAssertTrue(stalled.value, "the download is cancelled")
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testADownloadThatKeepsMovingIsNotCutOff() async throws {
        let value: Int = try await StallGuard.run(limit: 0.3, poll: 0.05, onStall: {}) { progressed, finish in
            Task {
                for _ in 0..<8 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    progressed()
                }
                finish(.success(7))
                finish(.success(8))
            }
        }
        XCTAssertEqual(value, 7, "the first answer wins; a second is ignored")
    }

    /// A camera that reports progress rarely (or never): the copy growing on this device keeps the
    /// download alive, so a long video is not cut off as a stall.
    func testACopyGrowingOnDiskCountsAsProgress() async throws {
        let size = GrowingSize()
        let value: Int = try await StallGuard.run(limit: 0.3, poll: 0.05, growth: { size.next() }, onStall: {}) { _, finish in
            Task {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                finish(.success(1))
            }
        }
        XCTAssertEqual(value, 1, "no reported progress for 1 s, but the file kept growing")

        let still = StallFlag()
        do {
            let _: Void = try await StallGuard.run(limit: 0.3, poll: 0.05, growth: { 100 }, onStall: { still.set() }) { _, _ in }
            XCTFail("a copy that stopped growing is still a stall")
        } catch {
            XCTAssertTrue(error is DeviceDownloadStall, "\(error)")
        }
        XCTAssertTrue(still.value)
    }

    func testAnAnswerBeforeTheWaitStartsAndALateAnswerAfterAStallAreSafe() async throws {
        let now: String = try await StallGuard.run(limit: 5, onStall: {}) { _, finish in finish(.success("at once")) }
        XCTAssertEqual(now, "at once")
        var late: ((Result<Int, Error>) -> Void)?
        do {
            let _: Int = try await StallGuard.run(limit: 0.2, poll: 0.05, onStall: {}) { _, finish in late = finish }
            XCTFail("no stall")
        } catch {}
        late?(.success(1))
    }

    // MARK: Finding 12: a queued import is in the journal from the moment it is queued

    @MainActor
    func testAQueuedImportIsRecordedAndStartsAsThatSameSession() async throws {
        let source = makeSource(["Q1.JPG", "Q2.JPG"], id: "card-b")
        let model = ImporterModel()
        model.engineFactory = { [unowned self] source, _ in self.makeEngine(source, FakeBatchDestination()) }
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        model.queueImport(source: source, sourceName: "CARD_B", units: units, options: ImportOptions())
        let queued = try XCTUnwrap(model.queuedImports.first?.state)
        let journal = ImportJournal(directory: directory.appendingPathComponent("journal"))
        let recorded = try XCTUnwrap(journal.load(sessionID: queued.header.sessionID),
                                     "if the app ends now, the import of card B is still known")
        XCTAssertEqual(recorded.remaining(includingFailed: false).count, 2)
        model.startNextQueued()
        XCTAssertEqual(model.session?.header.sessionID, queued.header.sessionID, "no second session for the same import")
        await waitUntilIdle(model)
        XCTAssertTrue(try XCTUnwrap(journal.load(sessionID: queued.header.sessionID)).isComplete)
    }

    @MainActor
    func testRemovingAQueuedImportThatNeverStartedRemovesItsEmptyRecord() throws {
        let source = makeSource(["Q1.JPG"], id: "card-c")
        let model = ImporterModel()
        model.engineFactory = { [unowned self] source, _ in self.makeEngine(source, FakeBatchDestination()) }
        model.queueImport(source: source, sourceName: "CARD_C", units: ImportPlanner.units(for: source.items, options: ImportOptions()),
                          options: ImportOptions())
        let queued = try XCTUnwrap(model.queuedImports.first)
        model.removeQueued(queued.id)
        XCTAssertTrue(model.queuedImports.isEmpty)
        XCTAssertNil(ImportJournal(directory: directory.appendingPathComponent("journal")).load(sessionID: queued.state!.header.sessionID))
    }

    // MARK: Finding 11: progress never above 100 %, and it goes on after a resume

    /// A pair whose RAW check was deferred (counted then) and that Photos turns out not to hold was
    /// counted a second time as it failed: more units done than the run had.
    func testAPairThatFailsAfterItsDeferredRAWCheckIsCountedOnce() async throws {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<3 {
            for ext in ["JPG", "DNG"] {
                let name = String(format: "R_%04d.\(ext)", index)
                let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                      kind: ImportMediaKind.classify(name) ?? .photo, size: 64,
                                      captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
                items.append(item)
                files[item.id] = Data(repeating: UInt8(index + 1), count: 64)
            }
        }
        let source = InMemoryImportSource(items: items, files: files)
        let photos = DeferringPhotos()
        let engine = makeEngine(source, photos)
        engine.rawRecheckDelay = 0
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        photos.rawMissing = [units[1].id]
        photos.goneUnitIDs = [units[1].id]
        let state = try engine.begin(units: units, options: ImportOptions())
        let seen = SnapshotLog()
        let (summary, _) = await engine.run(state: state, units: units, mode: .pipelined, isCancelled: { false },
                                            onProgress: { snapshot, _ in seen.add(snapshot) })
        XCTAssertEqual(summary.failed.count, 1)
        for snapshot in seen.all {
            XCTAssertLessThanOrEqual(snapshot.unitsDone, snapshot.unitsTotal, "never more done than there is")
            XCTAssertLessThanOrEqual(snapshot.bytesDone, snapshot.bytesTotal)
        }
        XCTAssertEqual(seen.all.last?.unitsDone, 3)
    }

    func testTheSystemBarGoesOnFromWhatWasDoneBefore() {
        // 600 of 1,000 bytes were done before this run; 100 of the remaining 400 are done now.
        XCTAssertEqual(ImportBackgroundActivity.fraction(done: 100, before: 600, total: 1_000), 0.7, accuracy: 0.0001)
        XCTAssertEqual(ImportBackgroundActivity.fraction(done: 0, before: 600, total: 1_000), 0.6, accuracy: 0.0001,
                       "a resume starts where the last run ended, not at 0")
        XCTAssertEqual(ImportBackgroundActivity.fraction(done: 5_000, before: 600, total: 1_000), 1)
    }

    // MARK: Finding 14: a drain wait's timer never wakes a later wait

    func testAFinishedDrainWaitDoesNotWakeTheNextOne() async {
        let queue = StagedUnitQueue()
        let item = ImportItem(id: "a", filename: "A.JPG", relativePath: "A.JPG", kind: .photo, size: 1)
        let staged = StagedImportUnit(unit: ImportUnit(items: [item]), files: [], record: StagedUnitRecord(files: []),
                                      directory: directory)
        for round in 0..<20 {
            queue.push(staged)
            let first = Task { await queue.waitForDrain(timeout: 30) }
            try? await Task.sleep(nanoseconds: 5_000_000)
            _ = await queue.take(maxUnits: 1, maxBytes: .max)
            await first.value
            queue.push(staged)
            let started = Date()
            await queue.waitForDrain(timeout: 0.3)
            XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), 0.25, "round \(round): woken by an earlier wait's timer")
            _ = await queue.take(maxUnits: 1, maxBytes: .max)
        }
    }

    // MARK: Finding 15: the same file listed twice in one run

    func testTheSameFileListedTwiceInOneRunIsAddedOnce() async throws {
        let data = Data(repeating: 7, count: 300)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let items = ["SLOT 1", "SLOT 2"].map { slot in
            ImportItem(id: slot + "/DCIM/100/A.JPG", filename: "A.JPG", relativePath: "DCIM/100/A.JPG", kind: .photo,
                       size: 300, captureDate: date)
        }
        let source = InMemoryImportSource(items: items, files: Dictionary(uniqueKeysWithValues: items.map { ($0.id, data) }))
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: items, options: ImportOptions())
        XCTAssertEqual(units.count, 2)
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (summary, after) = await engine.run(state: begun, units: units, mode: .oneAtATime, isCancelled: { false },
                                                onProgress: { _, _ in })
        XCTAssertEqual(destination.delivered.count, 1, "one photo in Photos, not two")
        XCTAssertEqual(summary.skippedAlreadyImported, 1)
        XCTAssertTrue(after.isComplete)
    }

    // MARK: Finding 16: a file listed with no size

    func testAnEmptyCopyOfAFileListedWithNoSizeIsNotImported() async throws {
        let empty = ImportItem(id: "DCIM/100/E.JPG", filename: "E.JPG", relativePath: "DCIM/100/E.JPG", kind: .photo, size: 0)
        let unsized = ImportItem(id: "DCIM/100/U.JPG", filename: "U.JPG", relativePath: "DCIM/100/U.JPG", kind: .photo, size: 0)
        let source = InMemoryImportSource(items: [empty, unsized], files: [empty.id: Data(), unsized.id: Data(repeating: 1, count: 50)])
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, after) = await run(engine, begun, units)
        XCTAssertEqual(destination.delivered, [unsized.id], "only a copy with bytes in it goes to Photos")
        if case .failed = after.status(of: empty.id) {} else { XCTFail("an empty copy is a failed copy: \(after.status(of: empty.id))") }
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [after], forCard: "memory"), .keep(1))
    }

    // MARK: Finding 13: a photo a later session imported is no longer "only on the card"

    private func cardSession(_ id: String, unit: String, bytes: Int64?, date: Date?, status: ImportUnitStatus?) -> ImportSessionState {
        let header = ImportSessionState.Header(sessionID: id, sourceID: "card-1", sourceName: "CARD_A", options: ImportOptions(),
                                               units: [[unit]], unitNames: [unit], startedAt: Date(timeIntervalSince1970: 9),
                                               unitBytes: bytes.map { [$0] }, unitCaptureDates: [date])
        var state = ImportSessionState(header: header)
        if let status { state.apply(.init(unitID: unit, status: status)) }
        return state
    }

    func testAFailureOfAnEarlierSessionIsClearedByTheSameFileImportedLater() {
        let first = cardSession("A", unit: "DCIM/100/X.JPG", bytes: 500, date: morning, status: .failed("Input/output error"))
        let later = cardSession("B", unit: "DCIM/100/X.JPG", bytes: 500, date: morning, status: .done(assetIdentifier: "x"))
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [first], forCard: "card-1"), .keep(1))
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [first, later], forCard: "card-1"), .safe)
        XCTAssertTrue(MissingPhotos.list(sessions: [first, later], forCard: "card-1").isEmpty)
    }

    func testAnotherFileAtTheSamePathDoesNotClearIt() {
        let first = cardSession("A", unit: "DCIM/100/X.JPG", bytes: 500, date: morning, status: .failed("Input/output error"))
        let reused = cardSession("B", unit: "DCIM/100/X.JPG", bytes: 500, date: morning.addingTimeInterval(86_400),
                                 status: .done(assetIdentifier: "x"))
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [first, reused], forCard: "card-1"), .keep(1),
                       "a card formatted and used again: another photo with the same name")
        XCTAssertEqual(MissingPhotos.list(sessions: [first, reused], forCard: "card-1").count, 1)
        let unknown = cardSession("C", unit: "DCIM/100/X.JPG", bytes: nil, date: nil, status: .done(assetIdentifier: "y"))
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [first, unknown], forCard: "card-1"), .keep(1),
                       "without size and time recorded, nothing is cleared")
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

    // MARK: LibraryIndex: an incremental update without a second copy of the index

    func testTheIndexMergeReplacesDeletesAndAddsEachRecordOnce() {
        func record(_ id: String, _ name: String) -> LibraryAssetRecord {
            LibraryAssetRecord(id: id, filenames: [name], created: 1, width: 1, height: 1)
        }
        let existing = [record("a", "A.JPG"), record("b", "B.JPG"), record("c", "C.JPG"), record("a", "A.JPG")]
        let merged = LibraryIndexMerge.merge(existing: existing, deleted: ["b"],
                                             updated: [record("c", "C2.JPG"), record("d", "D.JPG"), record("b", "B2.JPG")])
        XCTAssertEqual(merged.map(\.id), ["a", "c", "d"])
        XCTAssertEqual(merged.first { $0.id == "c" }?.filenames, ["C2.JPG"])
    }
}

private final class SnapshotLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [ImportProgressSnapshot] = []
    func add(_ snapshot: ImportProgressSnapshot) { lock.lock(); storage.append(snapshot); lock.unlock() }
    var all: [ImportProgressSnapshot] { lock.lock(); defer { lock.unlock() }; return storage }
}

private final class GrowingSize: @unchecked Sendable {
    private let lock = NSLock()
    private var size: Int64 = 0
    func next() -> Int64 { lock.lock(); defer { lock.unlock() }; size += 1_000; return size }
}

private final class StallFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.lock(); flag = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
