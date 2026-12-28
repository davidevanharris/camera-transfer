import XCTest
@testable import CameraTransfer

/// One true set of numbers, and no card needed once everything is copied. Synthetic data only.
/// - Photos already copied to the device never depend on the card's listing.
/// - Every count comes from the journal and never goes backwards across an interruption.
private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [(Int, ImportJournalCounts)] = []
    func add(_ sequence: Int, _ counts: ImportJournalCounts) { lock.lock(); all.append((sequence, counts)); lock.unlock() }
    /// In the order of the snapshots' numbers (callbacks of two stages may arrive in either order).
    var counts: [ImportJournalCounts] { lock.lock(); defer { lock.unlock() }; return all.sorted { $0.0 < $1.0 }.map(\.1) }
}

final class ImportTruthTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("truth-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var journalDirectory: URL { directory.appendingPathComponent("journal") }

    private func makeSource(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index % 200), count: 100 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: ImporterTests.base.addingTimeInterval(TimeInterval(index * 10)),
                                  modified: ImporterTests.base)
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: journalDirectory),
                     ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                     stagingRoot: directory.appendingPathComponent("staging"),
                     freeSpace: { nil })
    }

    private let names = (1...8).map { "P\($0).JPG" }

    /// A session whose every unit is copied off the card but not in Photos (Photos refused them), then
    /// put back to "to do" in the journal: what a run leaves when it ends after the card was read.
    private func allStagedSession() async throws -> (engine: ImportEngine, state: ImportSessionState, units: [ImportUnit], source: InMemoryImportSource) {
        let source = makeSource(names)
        let destination = FakeDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        destination.failingUnitIDs = Set(units.map(\.id))
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, failed) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { _, _ in })
        var state = failed
        for unit in units {
            let record = try XCTUnwrap(state.stagedRecords[unit.id])
            let event = ImportSessionState.Event(unitID: unit.id, status: .staged(record))
            state.apply(event)
            try engine.journal.record(event, sessionID: state.header.sessionID)
        }
        return (engine, state, units, source)
    }

    // MARK: Counts

    func testCountsComeFromTheJournalWithFixedDefinitions() async throws {
        let (_, state, units, _) = try await allStagedSession()
        var counts = ImportJournalCounts(state)
        XCTAssertEqual(counts.total, units.count)
        XCTAssertEqual(counts.copied, units.count, "staged copies are off the card")
        XCTAssertEqual(counts.added, 0)
        XCTAssertEqual(counts.stillToDo, units.count)
        XCTAssertEqual(counts.needCard, 0, "a copied photo never needs the card")
        XCTAssertEqual(counts.stagedToAdd, units.count)
        XCTAssertEqual(counts.totalBytes, units.reduce(0) { $0 + $1.totalSize })
        XCTAssertEqual(counts.addedBytes, 0)

        var after = state
        after.apply(.init(unitID: units[0].id, status: .done(assetIdentifier: "a"), confirmed: true))
        after.apply(.init(unitID: units[1].id, status: .rawCheckPending(assetIdentifier: "b")))
        counts = ImportJournalCounts(after)
        XCTAssertEqual(counts.added, 2, "done and RAW-check-pending are both in Photos")
        XCTAssertEqual(counts.confirmed, 1, "only the read-back one is confirmed")
        XCTAssertEqual(counts.totalBytes, ImportJournalCounts(state).totalBytes, "the size of the import never changes")
        XCTAssertEqual(counts.addedBytes, units[0].totalSize + units[1].totalSize)
    }

    // MARK: Card gone, everything copied

    func testListingMissingOrEmptyNeverStopsAnImportWhoseCopiesAreAllHere() async throws {
        let (engine, state, units, source) = try await allStagedSession()
        let copiesBefore = source.copyCount
        // The card is gone: its listing gives nothing, and the card itself cannot be read.
        source.isReachable = false
        source.failingIDs = Set(source.items.map(\.id))
        let destination = FakeDestination()
        let cardless = makeEngine(source, destination)
        let seen = Seen()
        let (summary, final) = await cardless.run(state: state, units: [], mode: .pipelined, unlistedStayOnCard: true,
                                                  isCancelled: { false },
                                                  onProgress: { snapshot, journal in seen.add(snapshot.sequence, ImportJournalCounts(journal)) })
        let counts = seen.counts
        XCTAssertEqual(summary.leftOnCard, 0, "nothing is left on the card")
        XCTAssertNil(summary.stopCause)
        XCTAssertNil(summary.stopReason)
        XCTAssertEqual(summary.imported, units.count)
        XCTAssertTrue(final.isComplete)
        XCTAssertEqual(Set(destination.delivered), Set(units.map(\.id)))
        XCTAssertEqual(destination.delivered.count, units.count, "no duplicates")
        XCTAssertEqual(source.copyCount, copiesBefore, "the card was not read at all")
        XCTAssertEqual(counts.map(\.added), counts.map(\.added).sorted(), "the count in Photos never goes back")
        XCTAssertEqual(counts.last?.added, units.count)
        XCTAssertEqual(ImportJournalCounts(final).confirmed, units.count)
        _ = engine
    }

    func testRelaunchWithAllCopiedAndNoCardResumesWithoutTheCard() async throws {
        let (engine, state, _, source) = try await allStagedSession()
        // Relaunch: fresh objects read the journal from disk.
        let reloaded = try XCTUnwrap(ImportJournal(directory: journalDirectory).load(sessionID: state.header.sessionID))
        XCTAssertTrue(reloaded.remainingNeedingCardIDs.isEmpty, "nothing needs the card")
        XCTAssertFalse(reloaded.stagedAwaitingIDs.isEmpty)
        let built = ImportResumeUnits.build(state: reloaded, listed: [:], cardIsOpen: false)
        XCTAssertTrue(built.unlisted.isEmpty)
        let destination = FakeDestination()
        let cardless = makeEngine(StagedOnlyImportSource(id: source.id, displayName: source.displayName), destination)
        let (summary, final) = await cardless.run(state: reloaded, units: built.units, mode: .pipelined, stagedOnly: true,
                                                  unlistedStayOnCard: true, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.leftOnCard, 0)
        XCTAssertNil(summary.stopReason)
        XCTAssertTrue(final.isComplete)
        XCTAssertEqual(destination.delivered.count, built.units.count)
        XCTAssertEqual(Set(destination.delivered).count, destination.delivered.count)
        _ = engine
    }

    func testRelaunchMidReadingWithTheCardReadsOnlyWhatIsNotCopied() async throws {
        let source = makeSource(names)
        let destination = FakeDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        // Stop after the third photo is in Photos (the app is killed there).
        let (_, partial) = await engine.run(state: begun, units: units, isCancelled: { destination.delivered.count >= 3 },
                                            onProgress: { _, _ in })
        XCTAssertFalse(partial.isComplete)
        let reloaded = try XCTUnwrap(ImportJournal(directory: journalDirectory).load(sessionID: begun.header.sessionID))
        XCTAssertEqual(ImportJournalCounts(reloaded).added, ImportJournalCounts(partial).added, "the journal is what the run knew")
        let second = FakeDestination()
        let resumed = makeEngine(source, second)
        let (_, final) = await resumed.run(state: reloaded, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertTrue(final.isComplete)
        for id in destination.delivered {
            XCTAssertEqual(source.copyCount[id], 1, "a photo already copied is never read from the card again")
        }
        XCTAssertTrue(Set(destination.delivered).isDisjoint(with: Set(second.delivered)), "nothing is added twice")
        XCTAssertEqual(destination.delivered.count + second.delivered.count, units.count)
        XCTAssertEqual(ImportJournalCounts(final).totalBytes, ImportJournalCounts(begun).totalBytes)
    }

    // MARK: What the screens say

    @MainActor
    func testStagedPhotosAreNeverReportedAsNotFoundOnTheCard() async throws {
        let (_, state, _, _) = try await allStagedSession()
        let model = ImporterModel()
        let ended = model.endedInput(state: state, summary: ImportRunSummary())
        XCTAssertNotEqual(ended.pauseCause, .notListed)
        XCTAssertEqual(ended.pauseCause, .waiting)
        XCTAssertEqual(ended.needCard, 0)

        // A photo that really needs the card is reported, with its true count.
        var header = state.header
        header.units.append(["DCIM/100/X.JPG"])
        header.unitNames.append("X")
        header.unitBytes = (header.unitBytes ?? []) + [10]
        var needing = ImportSessionState(header: header)
        for (id, record) in state.stagedRecords { needing.apply(.init(unitID: id, status: .staged(record))) }
        let missing = model.endedInput(state: needing, summary: ImportRunSummary())
        XCTAssertEqual(missing.needCard, 1)
        XCTAssertEqual(missing.pauseCause, .notListed)
        let block = try XCTUnwrap(ImportStatusWording.block(missing))
        XCTAssertEqual(block.title, "1 photo not found on \(NameInText.quoted(missing.cardName))")
        XCTAssertEqual(NameInText.quoted("Memory card"), "Memory card")
        XCTAssertEqual(NameInText.quoted("CARD_A"), "“CARD_A”")
    }

    func testFailedPhotosWithKeptCopiesAreNotCalledStillOnTheCard() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .unfinished
        input.total = 10
        input.added = 6
        input.failed = 3
        input.failedKept = 3
        input.needCard = 0
        input.pauseCause = .appClosed
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.status, .partlyDone)
        XCTAssertTrue(block.sentences.joined().contains("kept in this app"))
        XCTAssertFalse(block.sentences.joined().contains("not found"))
    }
}
