import XCTest
@testable import CameraTransfer

/// Regression tests for the safety review's import findings (numbers in the test names refer to it).
/// Each one failed before its fix.
final class ImportSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    private func makeSource(_ names: [String], id: String = "memory", seed: UInt8 = 1) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: seed &+ UInt8(index), count: 200 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: ImporterTests.base.addingTimeInterval(TimeInterval(index * 10)),
                                  modified: ImporterTests.base.addingTimeInterval(TimeInterval(index * 10)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(id: id, items: items, files: files)
    }

    private var journalDirectory: URL { directory.appendingPathComponent("journal") }
    private var stagingRoot: URL { directory.appendingPathComponent("staging") }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination, free: Int64? = nil) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: journalDirectory),
                     ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                     stagingRoot: stagingRoot,
                     freeSpace: { free })
    }

    private func run(_ engine: ImportEngine, _ state: ImportSessionState, _ units: [ImportUnit],
                     mode: ImportPipelineMode = .pipelined, stagedOnly: Bool = false, includeFailed: Bool = false,
                     cardFinished: @escaping () -> Void = {}) async -> (ImportRunSummary, ImportSessionState) {
        await engine.run(state: state, units: units, includeFailed: includeFailed, mode: mode,
                         stagedOnly: stagedOnly, isCancelled: { false },
                         onProgress: { _, _ in }, onCardFinished: cardFinished)
    }

    private func files(under root: URL) -> [String] {
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        var result: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { result.append(url.lastPathComponent) }
        }
        return result.sorted()
    }

    private func deleteOptions() -> ImportOptions {
        var options = ImportOptions()
        options.deleteAfterImport = true
        return options
    }

    // MARK: Finding 1: "you can remove it" while files were never copied

    func testFinding1CardIsNotCalledDoneWhenAnItemFailedToCopyOrWasSkipped() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG", "D.JPG"])
        // B reads differently twice (checksum mismatch); C is far too big for the free space.
        source.unstableIDs = ["DCIM/100/B.JPG"]
        let big = ImportItem(id: "DCIM/100/C.JPG", filename: "C.JPG", relativePath: "DCIM/100/C.JPG", kind: .photo,
                             size: 5_000_000_000, captureDate: ImporterTests.base.addingTimeInterval(20))
        source.items[2] = big
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination, free: ImportSpace.margin + 100_000)
        let units = ImportPlanner.units(for: source.items, options: deleteOptions())
        var cardDone = false
        let state = try engine.begin(units: units, options: deleteOptions())
        let (summary, _) = await run(engine, state, units, cardFinished: { cardDone = true })
        XCTAssertEqual(summary.imported, 2)
        XCTAssertEqual(summary.skippedForSpace.count, 1)
        XCTAssertEqual(summary.failed.count, 1)
        XCTAssertFalse(cardDone, "the card is never called done while it holds the only copy of something")
        XCTAssertFalse(summary.cardFinished)
        XCTAssertEqual(summary.cardNotCopied, 2)
        let text = ImportCardStage.message(notCopied: summary.cardNotCopied, keepForDelete: false)
        XCTAssertFalse(text.contains("remove it"))
        XCTAssertTrue(text.contains("2 items could not be copied"))
        XCTAssertTrue(ImportCardStage.message(notCopied: 0, keepForDelete: false).contains("remove it"))
    }

    func testFinding1OneAtATimeAlsoWithholdsTheClaim() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        source.errorsByID["DCIM/100/B.JPG"] = NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        let engine = makeEngine(source, FakeBatchDestination())
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, _) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units, mode: .oneAtATime)
        XCTAssertEqual(summary.imported, 1)
        XCTAssertFalse(summary.cardFinished)
        XCTAssertEqual(summary.cardNotCopied, 1)
    }

    // MARK: Finding 2: a unit Photos rejects keeps its only copy, also across a relaunch

    func testFinding2RejectedUnitKeepsItsRecordAndCopyAndANewImportLeavesThem() async throws {
        let source = makeSource(["A.JPG", "B.ORF", "C.JPG"])
        let destination = FakeBatchDestination()
        destination.failingUnitIDs = ["DCIM/100/B.ORF"]
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let (summary, final) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertEqual(summary.failed.first?.cause, .photosUnsupported)
        XCTAssertTrue(final.isComplete, "nothing left to do on the card")
        XCTAssertFalse(final.canBeForgotten, "but the record must stay: a copy is kept only here")
        XCTAssertEqual(final.stagedFailedIDs, ["DCIM/100/B.ORF"])

        // Relaunch: a fresh journal still knows it.
        let reloaded = try XCTUnwrap(ImportJournal(directory: journalDirectory).load(sessionID: final.header.sessionID))
        XCTAssertEqual(reloaded.stagedFailedIDs, ["DCIM/100/B.ORF"], "Try Again survives a relaunch")

        // A new import from another card does not delete the kept copy or its record.
        let other = makeSource(["X.JPG"], id: "other-card", seed: 90)
        let otherEngine = makeEngine(other, FakeBatchDestination())
        let otherUnits = ImportPlanner.units(for: other.items, options: ImportOptions())
        _ = await run(otherEngine, try otherEngine.begin(units: otherUnits, options: ImportOptions()), otherUnits)
        XCTAssertEqual(files(under: engine.stagingDirectory(for: final.header.sessionID)), ["B.ORF"])
        XCTAssertNotNil(ImportJournal(directory: journalDirectory).load(sessionID: final.header.sessionID))

        // Try Again without the card uses the kept copy.
        destination.failingUnitIDs = []
        let cardless = makeEngine(StagedOnlyImportSource(id: source.id, displayName: source.displayName), destination)
        let (retry, after) = await run(cardless, reloaded, reloaded.stagedRecords.values.map(\.unit), stagedOnly: true, includeFailed: true)
        XCTAssertEqual(retry.imported, 1)
        XCTAssertTrue(after.canBeForgotten)
    }

    func testFinding2KeptCopiesCanBeSavedToTheAppFolderAndAreNeverDeletable() async throws {
        let source = makeSource(["A.JPG", "B.ORF"])
        let destination = FakeBatchDestination()
        destination.failingUnitIDs = ["DCIM/100/B.ORF"]
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: deleteOptions())
        let (_, final) = await run(engine, try engine.begin(units: units, options: deleteOptions()), units)
        let documents = directory.appendingPathComponent("Documents")
        let (kept, count, failures) = await engine.keepStagedInFolder(state: final, unitIDs: final.stagedFailedIDs, root: documents)
        XCTAssertEqual(count, 1)
        XCTAssertTrue(failures.isEmpty)
        XCTAssertEqual(files(under: documents), ["B.ORF"])
        XCTAssertTrue(kept.canBeForgotten)
        XCTAssertFalse(kept.verifiedFileIDs.contains("DCIM/100/B.ORF"), "not in Photos: never deleted from the card")
        XCTAssertEqual(ImportJournal(directory: journalDirectory).load(sessionID: final.header.sessionID)?.status(of: "DCIM/100/B.ORF"),
                       .done(assetIdentifier: nil), "the journal knows it was saved")
    }

    func testFinding2OrphanedCopiesAreRecoveredNotDeleted() throws {
        let staging = stagingRoot
        let orphan = staging.appendingPathComponent("old-session/3")
        let kept = staging.appendingPathComponent("live-session/0")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: orphan.appendingPathComponent("P1010001.ORF"))
        try Data([9]).write(to: orphan.appendingPathComponent(".P1010002.ORF.part"))
        try Data([4]).write(to: kept.appendingPathComponent("P1010003.JPG"))
        let empty = staging.appendingPathComponent("empty-session")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let documents = directory.appendingPathComponent("Documents")

        let recovered = ImportStagingJanitor.recoverOrphans(stagingRoot: staging, referencedSessionIDs: ["live-session"], documents: documents)
        XCTAssertEqual(recovered, 1)
        XCTAssertEqual(files(under: documents.appendingPathComponent(ImportStagingJanitor.recoveredFolderName)), ["P1010001.ORF"])
        XCTAssertEqual(files(under: staging.appendingPathComponent("live-session")), ["P1010003.JPG"], "a referenced session is untouched")
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.appendingPathComponent("old-session").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.path))
    }

    // MARK: Finding 3: a new import never wipes an unfinished one

    func testFinding3SessionsCoexistAndANewImportLeavesTheOldOneAlone() async throws {
        let first = makeSource(["A.JPG", "B.JPG"])
        let stopped = FakeBatchDestination()
        stopped.failAll = NSError(domain: "PHPhotosErrorDomain", code: 3311)
        stopped.delayNanoseconds = 200_000_000
        let engine = makeEngine(first, stopped)
        let units = ImportPlanner.units(for: first.items, options: ImportOptions())
        let (_, unfinished) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units)
        XCTAssertFalse(unfinished.stagedAwaitingIDs.isEmpty, "copied off the card, not in Photos")
        let stagedBefore = files(under: engine.stagingDirectory(for: unfinished.header.sessionID))
        XCTAssertFalse(stagedBefore.isEmpty)

        // Another card, Import All.
        let second = makeSource(["X.JPG"], id: "card-2", seed: 50)
        let secondEngine = makeEngine(second, FakeBatchDestination())
        let secondUnits = ImportPlanner.units(for: second.items, options: ImportOptions())
        let (summary, _) = await run(secondEngine, try secondEngine.begin(units: secondUnits, options: ImportOptions()), secondUnits)
        XCTAssertEqual(summary.imported, 1)

        let journal = ImportJournal(directory: journalDirectory)
        XCTAssertEqual(journal.loadAll().count, 2, "one record per session")
        let reloaded = try XCTUnwrap(journal.load(sessionID: unfinished.header.sessionID))
        XCTAssertEqual(reloaded.stagedAwaitingIDs, unfinished.stagedAwaitingIDs)
        XCTAssertEqual(files(under: engine.stagingDirectory(for: unfinished.header.sessionID)), stagedBefore,
                       "the earlier import's copies are untouched")
    }

    func testFinding3DiscardConfirmationSaysHowManyFilesExistOnlyHere() {
        let header = ImportSessionState.Header(sessionID: "s", sourceID: "card", sourceName: "OM-3 card", options: ImportOptions(),
                                               units: [["A.JPG", "A.ORF"], ["B.JPG"], ["C.JPG"]], unitNames: ["A", "B", "C"],
                                               startedAt: Date())
        var state = ImportSessionState(header: header)
        let pair = StagedUnitRecord(files: [
            StagedFileRecord(item: ImporterTests.item("A.JPG"), stagedPath: "0/A.JPG", sha256: nil),
            StagedFileRecord(item: ImporterTests.item("A.ORF"), stagedPath: "0/A.ORF", sha256: nil)
        ])
        state.apply(.init(unitID: "A.JPG+A.ORF", status: .staged(pair)))
        state.apply(.init(unitID: "B.JPG", status: .staged(StagedUnitRecord(files: [
            StagedFileRecord(item: ImporterTests.item("B.JPG"), stagedPath: "1/B.JPG", sha256: nil)]))))
        state.apply(.init(unitID: "B.JPG", status: .failed("Photos did not accept it")))
        XCTAssertEqual(state.filesOnlyInStaging, 3)
        let message = ImportSessionWording.discardMessage(state)
        XCTAssertTrue(message.contains("3 files exist only in this app"), message)
        XCTAssertEqual(ImportSessionWording.discardButtonTitle(state), "Delete 3 Copies and Discard")
        let banner = ImportSessionWording.interruptedMessage(state)
        XCTAssertTrue(banner.contains("go to Photos without the card"), "staged items need no card")
        XCTAssertTrue(banner.contains("1 that Photos did not take"))
    }

    func testFinding3LegacySingleSessionRecordIsMigratedNotLost() throws {
        let legacy = directory.appendingPathComponent("Session")
        let header = ImportSessionState.Header(sessionID: "legacy-1", sourceID: "card", sourceName: "Card", options: ImportOptions(),
                                               units: [["A"]], unitNames: ["A"], startedAt: Date(timeIntervalSince1970: 9))
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(header).write(to: legacy.appendingPathComponent("header.json"))
        let journal = ImportJournal(directory: directory.appendingPathComponent("Sessions"), legacyDirectory: legacy)
        XCTAssertEqual(journal.loadAll().map(\.header.sessionID), ["legacy-1"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.appendingPathComponent("header.json").path))
    }

    // MARK: Finding 4: delete-from-card re-establishes identity

    private func importWithDelete(_ source: InMemoryImportSource) async throws -> (ImportEngine, ImportSessionState) {
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: deleteOptions())
        let (summary, final) = await run(engine, try engine.begin(units: units, options: deleteOptions()), units)
        XCTAssertEqual(summary.imported, units.count)
        XCTAssertEqual(final.verifiedFileIDs.count, source.items.count)
        destination.existsAnswer = true  // still in Photos when deleting from the card
        return (engine, final)
    }

    func testFinding4SwappedCardWithDifferentSizesOffersNothingAndDeletesNothing() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let (engine, final) = try await importWithDelete(source)
        // Another card in the reader: same paths, other files.
        let swapped = makeSource(["A.JPG", "B.JPG"], seed: 77)
        source.items = swapped.items.map {
            ImportItem(id: $0.id, filename: $0.filename, relativePath: $0.relativePath, kind: $0.kind, size: $0.size + 1,
                       captureDate: $0.captureDate, modified: $0.modified)
        }
        source.files = Dictionary(uniqueKeysWithValues: source.items.map { ($0.id, Data(repeating: 7, count: Int($0.size))) })
        XCTAssertTrue(ImportDeleteIdentity.deletable(source.items, state: final, currentVolume: nil).isEmpty)
        let report = await engine.deleteVerified(state: final, items: source.items)
        XCTAssertTrue(report.deleted.isEmpty)
        XCTAssertEqual(source.files.count, 2, "nothing deleted")
        XCTAssertTrue(report.failed.allSatisfy { $0.1 == ImportDeleteIdentity.notSameFileReason })
    }

    func testFinding4ReusedCardWithSameNamesSizesAndDatesIsCaughtByTheChecksum() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let (engine, final) = try await importWithDelete(source)
        // Reformatted and reused: identical listing, different bytes.
        for id in source.files.keys { source.files[id] = Data(repeating: 0xEE, count: source.files[id]!.count) }
        let report = await engine.deleteVerified(state: final, items: source.items)
        XCTAssertTrue(report.deleted.isEmpty, "never deletes a photo that was not the one imported")
        XCTAssertEqual(source.files.count, 2)
        XCTAssertEqual(report.failed.count, 2)
    }

    func testFinding4AnotherCardVolumeIsRefusedAndTheSameCardStillWorks() async throws {
        let source = makeSource(["A.JPG"])
        source.volumeIdentity = "volumeUUID:CARD-A"
        let (engine, final) = try await importWithDelete(source)
        XCTAssertEqual(final.header.sourceVolume, "volumeUUID:CARD-A")
        source.volumeIdentity = "volumeUUID:CARD-B"
        XCTAssertTrue(ImportDeleteIdentity.deletable(source.items, state: final, currentVolume: source.volumeIdentity).isEmpty)
        let refused = await engine.deleteVerified(state: final, items: source.items)
        XCTAssertTrue(refused.deleted.isEmpty)
        XCTAssertEqual(refused.failed.first?.1, ImportDeleteIdentity.differentCardReason)

        source.volumeIdentity = "volumeUUID:CARD-A"
        XCTAssertEqual(ImportDeleteIdentity.deletable(source.items, state: final, currentVolume: source.volumeIdentity).count, 1)
        let report = await engine.deleteVerified(state: final, items: source.items)
        XCTAssertEqual(report.deleted, ["DCIM/100/A.JPG"])
    }

    func testFinding4FolderSourceRechecksTheFileRightBeforeRemovingIt() async throws {
        let card = directory.appendingPathComponent("CARD/DCIM/100OMSYS", isDirectory: true)
        try FileManager.default.createDirectory(at: card, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 100).write(to: card.appendingPathComponent("P1010001.JPG"))
        try Data(repeating: 2, count: 100).write(to: card.appendingPathComponent("P1010002.JPG"))
        let source = FolderImportSource(root: directory.appendingPathComponent("CARD"))
        let listed = try await source.listItems(progress: { _ in })
        XCTAssertEqual(listed.count, 2)
        // The second file changes after the listing (another card at the same path).
        try Data(repeating: 3, count: 150).write(to: card.appendingPathComponent("P1010002.JPG"))
        let report = await source.delete(listed)
        XCTAssertEqual(report.deleted.count, 1)
        XCTAssertEqual(report.failed.first?.1, ImportDeleteIdentity.notSameFileReason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: card.appendingPathComponent("P1010002.JPG").path))
    }

    func testFinding4MetadataRules() {
        let item = ImporterTests.item("DCIM/100/A.ORF", size: 500, capture: 0, modified: 0)
        let plain = StagedFileRecord(item: item, stagedPath: "0/A.ORF", sha256: nil)
        XCTAssertTrue(ImportDeleteIdentity.metadataMatches(record: plain, current: item))
        XCTAssertFalse(ImportDeleteIdentity.metadataMatches(record: plain, current: ImporterTests.item("DCIM/100/A.ORF", size: 501)))
        XCTAssertFalse(ImportDeleteIdentity.metadataMatches(record: plain, current: ImporterTests.item("DCIM/100/A.ORF", size: 500, modified: 3600)),
                       "an hour off is only acceptable with a checksum")
        let hashed = StagedFileRecord(item: item, stagedPath: "0/A.ORF", sha256: "abc")
        XCTAssertTrue(ImportDeleteIdentity.metadataMatches(record: hashed, current: ImporterTests.item("DCIM/100/A.ORF", size: 500, modified: 3600)))
        let undated = ImporterTests.item("DCIM/100/A.ORF", size: 500, capture: nil, modified: nil)
        XCTAssertFalse(ImportDeleteIdentity.metadataMatches(record: StagedFileRecord(item: undated, stagedPath: "x", sha256: nil), current: undated),
                       "no date and no checksum: cannot confirm")
        XCTAssertEqual(ImportDeleteIdentity.sameCard(recorded: nil, current: "x"), .unknown)
        XCTAssertEqual(ImportDeleteIdentity.sameCard(recorded: "x", current: nil), .different)
    }
}
