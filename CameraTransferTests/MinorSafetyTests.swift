import XCTest
@testable import CameraTransfer

/// Regression tests for the safety review's duplicate and minor findings (12, 15, 19, 20, 21).
final class MinorSafetyTests: XCTestCase {
    private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("minor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Finding 12: duplicates

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                     ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                     stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
    }

    private func memorySource(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                  size: Int64(10 + index), captureDate: t0.addingTimeInterval(Double(index)))
            items.append(item)
            files[item.id] = Data(repeating: UInt8(index + 1), count: 10 + index)
        }
        return InMemoryImportSource(items: items, files: files)
    }

    func testFinding12TryAgainNeverAddsAnItemThatMayAlreadyBeInPhotos() async throws {
        let source = memorySource(["A.JPG", "B.JPG"])
        let destination = FakeBatchDestination()
        destination.existsAnswer = nil  // add-only access: the app can't tell
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        // Copied, then the app ended inside the Photos change for A.
        try engine.journal.record(.init(unitID: units[0].id, status: .staged(StagedUnitRecord(files: [
            StagedFileRecord(item: units[0].primary, stagedPath: "0/A.JPG", sha256: nil)]))))
        try engine.journal.record(.init(unitID: units[0].id, status: .delivering(assetIdentifier: "asset-A")))
        let reloaded = try XCTUnwrap(engine.journal.load(sessionID: state.header.sessionID))
        let (first, afterFirst) = await engine.run(state: reloaded, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertTrue(first.failed.first?.reason.contains("may already be in Photos") == true)
        XCTAssertTrue(afterFirst.mayAlreadyBeInDestination.contains(units[0].id))

        let (retry, _) = await engine.run(state: afterFirst, units: units, includeFailed: true, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertFalse(destination.delivered.contains(units[0].id), "Try Again never adds it a second time on its own")
        XCTAssertEqual(retry.failed.first?.reason, ImportDuplicateGuard.notRetriedReason)

        let (anyway, _) = await engine.run(state: afterFirst, units: units, includeFailed: true, retryUncertain: true,
                                           isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(anyway.imported, 1)
        XCTAssertEqual(destination.delivered.filter { $0 == units[0].id }.count, 1, "Add Anyway adds it, once")
    }

    func testFinding12AFailedPhotosChangeIsNotUncertain() {
        let header = ImportSessionState.Header(sessionID: "s", sourceID: "c", sourceName: "C", options: ImportOptions(),
                                               units: [["A"]], unitNames: ["A"], startedAt: t0)
        var state = ImportSessionState(header: header)
        state.apply(.init(unitID: "A", status: .delivering(assetIdentifier: "x")))
        state.apply(.init(unitID: "A", status: .staged(StagedUnitRecord(files: []))))
        state.apply(.init(unitID: "A", status: .failed("Photos refused it")))
        XCTAssertFalse(state.mayAlreadyBeInDestination.contains("A"))
    }

    func testFinding12AnUnwritableJournalStopsTheImport() async throws {
        let source = memorySource(["A.JPG", "B.JPG", "C.JPG"])
        let engine = makeEngine(source, FakeBatchDestination())
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        // The record disappears (storage trouble) after the first file.
        let record = directory.appendingPathComponent("journal").appendingPathComponent(ImportJournal.folderName(state.header.sessionID))
        source.beforeCopy = { item in
            if item.filename == "B.JPG" { try? FileManager.default.removeItem(at: record) }
        }
        let (summary, _) = await engine.run(state: state, units: units, mode: .oneAtATime, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertNotNil(summary.stopReason, "never goes on without its record")
        XCTAssertLessThan(summary.imported, 3)
    }

    // MARK: Finding 15: replaced JPEGs changed since are kept

    func testFinding15ReplacedJPEGChangedSinceIsNotDeleted() {
        XCTAssertTrue(RawReplacedCheck.mayDelete(edited: false, favorite: false, replacementFavorite: false))
        XCTAssertFalse(RawReplacedCheck.mayDelete(edited: true, favorite: false, replacementFavorite: false))
        XCTAssertFalse(RawReplacedCheck.mayDelete(edited: false, favorite: true, replacementFavorite: false))
        XCTAssertTrue(RawReplacedCheck.mayDelete(edited: false, favorite: true, replacementFavorite: true))
    }

    // MARK: Finding 19: device delete outcome

    func testFinding19AnErrorDoesNotMakeDeletedFilesLookKept() {
        XCTAssertEqual(DeviceDeleteOutcome.classify(error: false, stillListed: false), .deleted)
        XCTAssertEqual(DeviceDeleteOutcome.classify(error: true, stillListed: false), .deleted, "gone from the card's list")
        XCTAssertEqual(DeviceDeleteOutcome.classify(error: true, stillListed: true), .notConfirmed)
    }

    // MARK: Finding 20: unreadable stores are moved aside

    func testFinding20UnreadableLinkListIsMovedAsideNotOverwritten() throws {
        let file = directory.appendingPathComponent("PhotoLinks/links.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version": 1, "links": {"broken": true}}"#.utf8).write(to: file)
        let store = PhotoLinkStore(fileURL: file)
        XCTAssertTrue(store.allLinks().isEmpty)
        let aside = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
            .filter { $0.hasPrefix("links.unreadable-") }
        XCTAssertEqual(aside.count, 1, "the unreadable list is kept for inspection")
        store.add(PhotoLink(localIdentifier: "n", camera: nil, originalFilename: "N.JPG", captureTime: nil, state: .jpegOnly,
                            createdWithReadWrite: false))
        let kept = try Data(contentsOf: file.deletingLastPathComponent().appendingPathComponent(aside[0]))
        XCTAssertTrue(String(decoding: kept, as: UTF8.self).contains("broken"))
    }

    func testFinding20UnreadableCullDecisionsAreMovedAside() throws {
        let folder = directory.appendingPathComponent("Culling")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appendingPathComponent("decisions.json"))
        let store = CullDecisionStore(directory: folder)
        XCTAssertEqual(store.decision(for: CullContentID(rawValue: "F|X|-|1")), .undecided)
        let aside = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("decisions.unreadable-") }
        XCTAssertEqual(aside.count, 1)
    }

    // MARK: Finding 21: culling import and a shot whose JPEG was imported before

    func testFinding21TheRAWOfAShotWhoseJPEGWasImportedStillGoesIn() {
        let jpeg = ImportItem(id: "DCIM/100/P1.JPG", filename: "P1.JPG", relativePath: "DCIM/100/P1.JPG", kind: .photo, size: 10, captureDate: t0)
        let raw = ImportItem(id: "DCIM/100/P1.ORF", filename: "P1.ORF", relativePath: "DCIM/100/P1.ORF", kind: .raw, size: 20, captureDate: t0)
        let checker = ImportedChecker(providers: [LedgerProvider(identities: [jpeg.identity])])
        let split = CullImportDuplicates.split([ImportUnit(items: [jpeg, raw])], checker: checker)
        XCTAssertTrue(split.already.isEmpty, "not reported as already imported")
        XCTAssertEqual(split.new.map(\.id), [raw.id], "only the RAW goes in")

        let both = ImportedChecker(providers: [LedgerProvider(identities: [jpeg.identity, raw.identity])])
        XCTAssertEqual(CullImportDuplicates.split([ImportUnit(items: [jpeg, raw])], checker: both).already.count, 1)
    }
}
