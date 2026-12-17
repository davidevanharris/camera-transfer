import XCTest
@testable import CameraTransfer

/// The card is pulled after every Nth photo (during step 1, reading the card, and during step 2, adding to
/// Photos), the app is relaunched at each point, with and without the card back: the import completes or
/// stops truthfully, counts never go down, nothing is added to Photos twice, and once everything is copied
/// off the card the card is not read again.
final class ImportCardRemovedSweepTests: XCTestCase {
    private var directory: URL!
    private let photoCount = 8

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("sweep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeCard() -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<photoCount {
            let name = String(format: "S_%04d.JPG", index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo, size: 40,
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            files[item.id] = Data(repeating: UInt8(index + 1), count: 40)
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func engine(_ source: ImportSource, _ destination: ImportDestination, folder: URL) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: folder.appendingPathComponent("journal")),
                     ledger: ImportLedger(fileURL: folder.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: folder.appendingPathComponent("log.txt")),
                     stagingRoot: folder.appendingPathComponent("staging"), freeSpace: { nil })
    }

    private func check(_ final: ImportSessionState, _ destination: FakeDestination, _ context: String) {
        XCTAssertEqual(destination.delivered.count, Set(destination.delivered).count, "nothing added twice: \(context)")
        let counts = ImportJournalCounts(final)
        XCTAssertEqual(counts.added + counts.failed + counts.stillToDo, counts.total, "every photo is counted once: \(context)")
    }

    /// Step 1: the card goes away after `limit` copies. Step 2 alternative: Photos is interrupted after `limit` adds.
    func testCardRemovedAfterEveryNthPhoto() async throws {
        for limit in 0...photoCount {
            for cardBack in [false, true] {
                for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
                    let context = "card removed after \(limit), card back \(cardBack), \(mode)"
                    let folder = directory.appendingPathComponent("r-\(limit)-\(cardBack)-\(mode)", isDirectory: true)
                    let card = makeCard()
                    let destination = FakeDestination()
                    let units = ImportPlanner.units(for: card.items, options: ImportOptions())
                    var copies = 0
                    let all = Set(card.items.map(\.id))
                    card.beforeCopy = { _ in
                        copies += 1
                        if copies > limit { card.failingIDs = all }
                    }
                    let first = engine(card, destination, folder: folder)
                    let (_, state1) = await first.run(state: try first.begin(units: units, options: ImportOptions()), units: units,
                                                      mode: mode, isCancelled: { false }, onProgress: { _, _ in })
                    let added1 = ImportJournalCounts(state1).added
                    check(state1, destination, context)

                    // Relaunch: the journal is read again.
                    let readsBefore = card.copyCount.values.reduce(0, +)
                    let second = engine(cardBack ? card : StagedOnlyImportSource(id: card.id, displayName: card.displayName),
                                        destination, folder: folder)
                    let loaded = try XCTUnwrap(second.journal.load(), context)
                    var secondUnits = ImportResumeUnits.build(state: loaded, listed: [:], cardIsOpen: false, includeFailed: true).units
                    var staged = !cardBack
                    if cardBack {
                        card.failingIDs = []
                        card.beforeCopy = nil
                        secondUnits = units
                        staged = false
                    }
                    let (_, state2) = await second.run(state: loaded, units: secondUnits, includeFailed: true, mode: mode,
                                                              stagedOnly: staged, unlistedStayOnCard: true,
                                                              isCancelled: { false }, onProgress: { _, _ in })
                    let counts2 = ImportJournalCounts(state2)
                    XCTAssertGreaterThanOrEqual(counts2.added, added1, "counts never go down: \(context)")
                    check(state2, destination, context)
                    if cardBack {
                        XCTAssertEqual(counts2.added, photoCount, "everything imported once the card is back: \(context)")
                        XCTAssertTrue(state2.isComplete, context)
                    } else {
                        XCTAssertEqual(card.copyCount.values.reduce(0, +), readsBefore, "no card reads without the card: \(context)")
                        // Truthful stop: what was not copied is said to need the card, never lost or called added.
                        XCTAssertEqual(counts2.added, min(limit, photoCount), "only what was copied is added: \(context)")
                        XCTAssertEqual(counts2.needCard, photoCount - min(limit, photoCount), context)
                    }
                }
            }
        }
    }

    /// Step 2: everything is copied off the card, Photos is interrupted after `limit` adds, the app is
    /// relaunched with the card present: the card is never read again.
    func testNoCardReadsOnceEverythingIsCopied() async throws {
        for limit in 0..<photoCount {
            let context = "interrupted after \(limit) adds"
            let folder = directory.appendingPathComponent("s-\(limit)", isDirectory: true)
            let card = makeCard()
            let destination = FakeDestination()
            let units = ImportPlanner.units(for: card.items, options: ImportOptions())
            // Photos refuses everything: all photos are copied and kept, none is added.
            destination.failingUnitIDs = Set(units.map(\.id))
            let first = engine(card, destination, folder: folder)
            let (_, state1) = await first.run(state: try first.begin(units: units, options: ImportOptions()), units: units,
                                              mode: .pipelined, isCancelled: { false }, onProgress: { _, _ in })
            let stagedFiles = Set(state1.stagedRecords.values.flatMap { $0.files.map(\.id) })
            XCTAssertFalse(stagedFiles.isEmpty, context)
            let readsBefore = card.copyCount
            // Photos works again, but only `limit` adds are allowed before the app ends.
            destination.failingUnitIDs = []
            let second = engine(card, destination, folder: folder)
            let loaded = try XCTUnwrap(second.journal.load(), context)
            let resumeUnits = ImportResumeUnits.build(state: loaded, listed: Dictionary(uniqueKeysWithValues: card.items.map { ($0.id, $0) }),
                                                      cardIsOpen: true, includeFailed: true).units
            let (_, state2) = await second.run(state: loaded, units: resumeUnits, includeFailed: true, mode: .pipelined,
                                               isCancelled: { destination.delivered.count >= limit }, onProgress: { _, _ in })
            let added2 = ImportJournalCounts(state2).added
            // Relaunch again and finish.
            let third = engine(card, destination, folder: folder)
            let reloaded = try XCTUnwrap(third.journal.load(), context)
            let thirdUnits = ImportResumeUnits.build(state: reloaded, listed: Dictionary(uniqueKeysWithValues: card.items.map { ($0.id, $0) }),
                                                     cardIsOpen: true, includeFailed: true).units
            let (_, state3) = await third.run(state: reloaded, units: thirdUnits, includeFailed: true, mode: .pipelined,
                                              isCancelled: { false }, onProgress: { _, _ in })
            for id in stagedFiles {
                XCTAssertEqual(card.copyCount[id], readsBefore[id], "a photo already copied off the card is not read again: \(context)")
            }
            XCTAssertGreaterThanOrEqual(ImportJournalCounts(state3).added, added2, context)
            XCTAssertEqual(ImportJournalCounts(state3).added, photoCount, context)
            check(state3, destination, context)
        }
    }
}
