import XCTest
@testable import CameraTransfer

/// The record of an import is the only thing that knows a photo was never copied off the card. These
/// tests run real imports (engine, journal and staging on disk, a synthetic card in memory), end or
/// interrupt them, load the journal again as a relaunch does and resume without the card: the record,
/// the card verdict and the Missing Photos list must still name every photo that is only on the card.
final class CardOnlyRecordTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("card-only-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    private func makeSource(_ names: [String], id: String = "card-1") -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index + 1), count: 200 + index)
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

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination, free: Int64? = nil) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: journalDirectory),
                     ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                     stagingRoot: directory.appendingPathComponent("staging"),
                     freeSpace: { free })
    }

    private func run(_ engine: ImportEngine, _ state: ImportSessionState, _ units: [ImportUnit],
                     mode: ImportPipelineMode = .oneAtATime, stagedOnly: Bool = false, includeFailed: Bool = false,
                     isCancelled: @escaping () -> Bool = { false }) async -> (ImportRunSummary, ImportSessionState) {
        await engine.run(state: state, units: units, includeFailed: includeFailed, mode: mode,
                         stagedOnly: stagedOnly, isCancelled: isCancelled,
                         onProgress: { _, _ in }, onCardFinished: {})
    }

    /// What a relaunch finds: a new journal object reading the same folder, and the rule the import
    /// screen uses to decide which records stay in its list.
    private func relaunch() -> (kept: [ImportSessionState], forgotten: [ImportSessionState]) {
        let all = ImportJournal(directory: journalDirectory).loadAll()
        return (all.filter { !$0.canBeForgotten }, all.filter(\.canBeForgotten))
    }

    private func missingNames(_ sessions: [ImportSessionState], card: String = "card-1") -> [String] {
        MissingPhotos.list(sessions: sessions, forCard: card).flatMap(\.fileNames).sorted()
    }

    // MARK: The rule on its own

    private func state(_ names: [String]) -> ImportSessionState {
        let header = ImportSessionState.Header(sessionID: "s", sourceID: "card-1", sourceName: "CARD_A", options: ImportOptions(),
                                               units: names.map { ["DCIM/100/" + $0] }, unitNames: names,
                                               startedAt: Date(timeIntervalSince1970: 9), sourceVolume: nil,
                                               unitBytes: names.map { _ in 1_000 })
        return ImportSessionState(header: header)
    }

    func testARecordWhoseOnlyLeftoverIsAFailedUnitWithNoCopyIsKept() {
        var session = state(["A.JPG", "B.JPG"])
        session.apply(.init(unitID: "DCIM/100/A.JPG", status: .done(assetIdentifier: "a")))
        session.apply(.init(unitID: "DCIM/100/B.JPG", status: .failed("Input/output error")))
        XCTAssertTrue(session.isComplete, "nothing is left for a plain Resume")
        XCTAssertTrue(session.stagedRecords.isEmpty)
        XCTAssertFalse(session.canBeForgotten, "B exists only on the card: the record is all that knows it")
    }

    func testARecordWhoseOnlyLeftoverWasSkippedForSpaceIsKept() {
        var session = state(["A.JPG", "B.JPG"])
        session.apply(.init(unitID: "DCIM/100/A.JPG", status: .alreadyImported))
        session.apply(.init(unitID: "DCIM/100/B.JPG", status: .skippedForSpace("No room")))
        XCTAssertTrue(session.isComplete)
        XCTAssertFalse(session.canBeForgotten)
    }

    func testARecordWithEveryPhotoOffTheCardIsForgotten() {
        var session = state(["A.JPG", "B.JPG", "C.JPG"])
        session.apply(.init(unitID: "DCIM/100/A.JPG", status: .done(assetIdentifier: "a")))
        session.apply(.init(unitID: "DCIM/100/B.JPG", status: .alreadyImported))
        session.apply(.init(unitID: "DCIM/100/C.JPG", status: .done(assetIdentifier: nil)))
        XCTAssertTrue(session.canBeForgotten)
    }

    func testForgettingAndTheCardVerdictNeverDisagree() {
        // Every mix of end states for two photos: a record is forgotten only when the card is safe.
        let ends: [ImportUnitStatus] = [.pending, .done(assetIdentifier: "a"), .alreadyImported, .failed("x"),
                                        .skippedForSpace("y"), .rawCheckPending(assetIdentifier: "b"),
                                        .inPhotosRAWUnconfirmed(assetIdentifier: "c")]
        for first in ends {
            for second in ends {
                var session = state(["A.JPG", "B.JPG"])
                session.apply(.init(unitID: "DCIM/100/A.JPG", status: first))
                session.apply(.init(unitID: "DCIM/100/B.JPG", status: second))
                if session.canBeForgotten {
                    XCTAssertEqual(CardRemovalSafety.verdict(sessions: [session], forCard: "card-1"), .safe,
                                   "forgotten with \(first) and \(second) while a photo is only on the card")
                }
            }
        }
    }

    // MARK: A finished import that left photos on the card, then a relaunch

    func testAFinishedImportWithPhotosNeverCopiedSurvivesARelaunchAndAResumeWithoutTheCard() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG", "D.JPG"])
        // B reads differently on a second read (the checked copy fails, nothing is kept); C is far too big for the free space.
        source.unstableIDs = ["DCIM/100/B.JPG"]
        source.items[2] = ImportItem(id: "DCIM/100/C.JPG", filename: "C.JPG", relativePath: "DCIM/100/C.JPG", kind: .photo,
                                     size: 5_000_000_000, captureDate: ImporterTests.base.addingTimeInterval(20))
        let destination = FakeBatchDestination()
        // The copy is checked against a second read of the card.
        var options = ImportOptions()
        options.deleteAfterImport = true
        let engine = makeEngine(source, destination, free: ImportSpace.margin + 100_000)
        let units = ImportPlanner.units(for: source.items, options: options)
        let (summary, final) = await run(engine, try engine.begin(units: units, options: options), units)
        XCTAssertEqual(summary.imported, 2)
        XCTAssertTrue(final.isComplete, "the run is over: nothing is left for a plain Resume")
        XCTAssertFalse(final.canBeForgotten, "two photos exist only on the card")

        // Relaunch: the record is still there and still says which photos are only on the card.
        let first = relaunch()
        XCTAssertTrue(first.forgotten.isEmpty)
        XCTAssertEqual(first.kept.map(\.header.sessionID), [final.header.sessionID])
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: first.kept, forCard: "card-1"), .keep(2))
        XCTAssertEqual(missingNames(first.kept), ["B.JPG", "C.JPG"])

        // Resume without the card (only copies kept on this device can be used): nothing changes, and
        // the record is not dropped for "having nothing left to do".
        let reloaded = try XCTUnwrap(first.kept.first)
        let cardless = makeEngine(StagedOnlyImportSource(id: source.id, displayName: source.displayName), destination)
        let (_, after) = await run(cardless, reloaded, units, stagedOnly: true, includeFailed: true)
        XCTAssertFalse(after.canBeForgotten)
        let second = relaunch()
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: second.kept, forCard: "card-1"), .keep(2))
        XCTAssertEqual(missingNames(second.kept), ["B.JPG", "C.JPG"])

        // The card is back, reads well and there is room: Try Again imports both, and only then
        // may the record go.
        source.unstableIDs = []
        source.items[2] = ImportItem(id: "DCIM/100/C.JPG", filename: "C.JPG", relativePath: "DCIM/100/C.JPG", kind: .photo,
                                     size: Int64(source.files["DCIM/100/C.JPG"]?.count ?? 0),
                                     captureDate: ImporterTests.base.addingTimeInterval(20))
        let retryUnits = ImportPlanner.units(for: source.items, options: options)
        let again = makeEngine(source, destination)
        let (retry, done) = await run(again, try XCTUnwrap(second.kept.first), retryUnits, includeFailed: true)
        XCTAssertEqual(retry.imported, 2)
        XCTAssertTrue(done.canBeForgotten)
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: relaunch().kept + [done], forCard: "card-1"), .safe)
    }

    // MARK: An import interrupted part way, then a relaunch

    func testAnInterruptedImportThenRelaunchAndResumeWithoutTheCardStillNamesWhatIsOnlyOnTheCard() async throws {
        let names = (1...8).map { String(format: "IMG_%04d.JPG", $0) }
        let source = makeSource(names)
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        // The app goes away after three photos reached Photos.
        let (_, interrupted) = await run(engine, try engine.begin(units: units, options: ImportOptions()), units,
                                         isCancelled: { destination.delivered.count >= 3 })
        let left = CardRemovalSafety.photosOnlyOnCard(interrupted)
        XCTAssertGreaterThan(left, 0, "the interruption came before the last photo")
        XCTAssertLessThan(left, names.count)
        XCTAssertFalse(interrupted.canBeForgotten)

        // Relaunch.
        let first = relaunch()
        XCTAssertEqual(first.kept.count, 1)
        let reloaded = try XCTUnwrap(first.kept.first)
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: first.kept, forCard: "card-1"), .keep(left))
        let namesLeft = missingNames(first.kept)
        XCTAssertEqual(namesLeft.count, left)

        // Resume with no card connected: copies kept here go to Photos; what was never copied stays
        // listed, and the record stays.
        let cardless = makeEngine(StagedOnlyImportSource(id: source.id, displayName: source.displayName), destination)
        let (_, after) = await run(cardless, reloaded, units, stagedOnly: true)
        XCTAssertFalse(after.canBeForgotten)
        XCTAssertTrue(after.stagedRecords.isEmpty, "every copy kept on this device was used")
        let second = relaunch()
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: second.kept, forCard: "card-1"), .keep(left))
        XCTAssertEqual(missingNames(second.kept), namesLeft)
        for name in namesLeft {
            XCTAssertFalse(destination.delivered.contains("DCIM/100/" + name), "\(name) is listed as missing but is in Photos")
        }

        // The card comes back: Resume finishes, each photo is in Photos once, the card is safe.
        let (_, done) = await run(makeEngine(source, destination), try XCTUnwrap(second.kept.first), units)
        XCTAssertTrue(done.canBeForgotten)
        XCTAssertEqual(Set(destination.delivered).count, names.count)
        XCTAssertEqual(destination.delivered.count, names.count, "no photo was added twice")
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [done], forCard: "card-1"), .safe)
    }
}
