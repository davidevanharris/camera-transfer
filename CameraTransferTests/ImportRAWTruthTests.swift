import XCTest
@testable import CameraTransfer

/// A RAW+JPEG pair Photos took but whose RAW it does not (yet) confirm is never lost from the count, never
/// failed in a way Try Again would answer with a second copy, and never added twice.
final class ImportRAWTruthTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("rawtruth-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource(pairs: Int) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<pairs {
            for ext in ["JPG", "ORF"] {
                let name = String(format: "R_%04d.\(ext)", index)
                let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                      kind: ImportMediaKind.classify(name) ?? .photo, size: 64,
                                      captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
                items.append(item)
                files[item.id] = Data(repeating: UInt8(index % 250), count: 64)
            }
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ photos: ImportDestination) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: photos,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        engine.rawRecheckDelay = 0
        engine.rawCheckTimeout = 2
        return engine
    }

    private func firstRun(pairs: Int, configure: (DeferringPhotos, [ImportUnit]) -> Void)
        async throws -> (photos: DeferringPhotos, source: InMemoryImportSource, units: [ImportUnit], summary: ImportRunSummary, state: ImportSessionState) {
        let source = makeSource(pairs: pairs)
        let photos = DeferringPhotos()
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        configure(photos, units)
        let engine = makeEngine(source, photos)
        let (summary, state) = await engine.run(state: try engine.begin(units: units, options: ImportOptions()), units: units,
                                                mode: .pipelined, isCancelled: { false }, onProgress: { _, _ in })
        return (photos, source, units, summary, state)
    }

    /// A later launch: the journal is read again, the card is not there.
    private func later(_ source: InMemoryImportSource, _ photos: DeferringPhotos, _ units: [ImportUnit], includeFailed: Bool = false,
                       recheck: Bool = false) async throws -> (ImportRunSummary, ImportSessionState) {
        let engine = makeEngine(StagedOnlyImportSource(id: source.id, displayName: source.displayName), photos)
        let state = try XCTUnwrap(engine.journal.load())
        let resumeUnits = ImportResumeUnits.build(state: state, listed: [:], cardIsOpen: false, includeFailed: includeFailed).units
        return await engine.run(state: state, units: resumeUnits, includeFailed: includeFailed, mode: .pipelined, stagedOnly: true,
                                retryUncertain: includeFailed, unlistedStayOnCard: true, recheckRAWUnconfirmed: recheck,
                                isCancelled: { false }, onProgress: { _, _ in })
    }

    func testNoAnswerFromPhotosIsNeverANotKept() async throws {
        let run = try await firstRun(pairs: 6) { photos, units in photos.silentFor = Set(units.map(\.id)) }
        XCTAssertTrue(run.summary.failed.isEmpty, "no answer is not a failure")
        XCTAssertEqual(run.state.rawCheckPendingIDs.count, 6, "they stay RAW check pending")
        XCTAssertTrue(run.state.rawUnconfirmedIDs.isEmpty)
        XCTAssertEqual(ImportJournalCounts(run.state).added, 6)
        XCTAssertEqual(run.state.stagedRecords.count, 6, "copies kept")
    }

    func testANotKeptThatPhotosTakesBackIsConfirmed() async throws {
        let run = try await firstRun(pairs: 4) { photos, units in photos.notKeptAnswers = [units[1].id: 1] }
        XCTAssertTrue(run.summary.failed.isEmpty)
        XCTAssertEqual(run.summary.rawUnconfirmed, 0)
        XCTAssertTrue(run.state.rawUnconfirmedIDs.isEmpty)
        XCTAssertTrue(run.state.rawCheckPendingIDs.isEmpty)
        if case .done = run.state.status(of: run.units[1].id) {} else { XCTFail("done after the second look") }
        XCTAssertEqual(run.photos.addCounts[run.units[1].id], 1)
    }

    func testARepeatedNotKeptIsInPhotosUnconfirmedAndNeverAddedAgain() async throws {
        let run = try await firstRun(pairs: 5) { photos, units in photos.rawMissing = [units[2].id] }
        let id = run.units[2].id
        XCTAssertTrue(run.summary.failed.isEmpty)
        XCTAssertEqual(run.summary.rawUnconfirmed, 1)
        guard case .inPhotosRAWUnconfirmed(let asset) = run.state.status(of: id) else { return XCTFail("unconfirmed") }
        XCTAssertEqual(asset, run.photos.assets[id])
        let counts = ImportJournalCounts(run.state)
        XCTAssertEqual(counts.added, 5)
        XCTAssertEqual(counts.rawUnconfirmed, 1)
        XCTAssertEqual(counts.failed, 0)
        XCTAssertNotNil(run.state.stagedRecords[id], "its originals are kept")
        XCTAssertTrue(run.state.remaining(includingFailed: true).isEmpty)
        XCTAssertTrue(run.state.verifiedFileIDs.isDisjoint(with: Set(run.units[2].items.map(\.id))), "never offered for deletion from the card")
        XCTAssertFalse(run.state.canBeForgotten)

        // Resume, Try Again, include-failed and a card that is back: none adds it again.
        _ = try await later(run.source, run.photos, run.units)
        _ = try await later(run.source, run.photos, run.units, includeFailed: true)
        let engine = makeEngine(run.source, run.photos)
        let state = try XCTUnwrap(engine.journal.load())
        _ = await engine.run(state: state, units: run.units, includeFailed: true, mode: .oneAtATime, retryUncertain: true,
                             isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(run.photos.addCounts[id], 1, "added to Photos once, whatever was tapped")
        XCTAssertEqual(run.photos.addCounts.values.max(), 1)
        let final = try XCTUnwrap(engine.journal.load())
        if case .inPhotosRAWUnconfirmed = final.status(of: id) {} else { XCTFail("still unconfirmed, not failed") }
    }

    func testCheckingAgainConfirmsWhenPhotosNowKeepsTheRAW() async throws {
        let run = try await firstRun(pairs: 3) { photos, units in photos.rawMissing = [units[0].id] }
        let id = run.units[0].id
        run.photos.rawMissing = []
        // Without the flag nothing is asked again.
        let (_, untouched) = try await later(run.source, run.photos, run.units)
        if case .inPhotosRAWUnconfirmed = untouched.status(of: id) {} else { XCTFail("not checked by itself") }
        let (summary, final) = try await later(run.source, run.photos, run.units, recheck: true)
        if case .done = final.status(of: id) {} else { XCTFail("confirmed") }
        XCTAssertEqual(summary.rawUnconfirmed, 0)
        XCTAssertTrue(final.stagedRecords.isEmpty, "copies go once confirmed")
        XCTAssertEqual(run.photos.addCounts[id], 1)
    }

    func testAnEarlierFailedWithAKnownAssetInPhotosIsNotAddedAgain() async throws {
        // What the older build left: the check said "not kept", the pair was journaled failed, its copy kept.
        let run = try await firstRun(pairs: 3) { photos, units in photos.silentFor = Set(units.map(\.id)) }
        let id = run.units[1].id
        let engine = makeEngine(StagedOnlyImportSource(id: run.source.id, displayName: run.source.displayName), run.photos)
        let record = try XCTUnwrap(run.state.stagedRecords[id])
        try engine.journal.record(events: [.init(unitID: id, status: .staged(record)),
                                           .init(unitID: id, status: .failed("Photos did not keep this item."))])
        let reloaded = try XCTUnwrap(engine.journal.load())
        XCTAssertEqual(ImportJournalCounts(reloaded).failed, 1)
        run.photos.silentFor = []
        let asked = run.photos.confirmCalls.reduce(0, +)
        let (summary, final) = try await later(run.source, run.photos, run.units, includeFailed: true)
        XCTAssertEqual(run.photos.addCounts[id], 1, "Try Again does not add a second item")
        XCTAssertTrue(summary.failed.isEmpty)
        XCTAssertEqual(ImportJournalCounts(final).failed, 0)
        XCTAssertEqual(ImportJournalCounts(final).added, 3)
        // Its copy is here, so its RAW is checked now (Photos answers this time): done, and only then
        // does the copy go. (Before pass 3 it was left "RAW not confirmed" until the next launch.)
        if case .done = final.status(of: id) {} else { XCTFail("RAW checked and confirmed: \(final.status(of: id))") }
        XCTAssertNil(final.stagedRecords[id], "copy kept until confirmed, and confirmed now")
        XCTAssertGreaterThan(run.photos.confirmCalls.reduce(0, +), asked, "the RAW was asked about, not assumed")
    }

    func testNoReadAccessKeepsThePairPendingNeverFailed() async throws {
        let run = try await firstRun(pairs: 2) { photos, units in
            photos.rawMissing = [units[0].id]
            photos.canRead = false
        }
        XCTAssertTrue(run.summary.failed.isEmpty)
        XCTAssertEqual(run.state.rawCheckPendingIDs, [run.units[0].id], "Photos cannot be asked: it stays pending")
    }

    func testJournalReplayKeepsTheUnconfirmedStatusAgainstOtherEvents() throws {
        let item = ImportItem(id: "a.jpg", filename: "a.jpg", relativePath: "a.jpg", kind: .photo, size: 1)
        let unit = ImportUnit(items: [item])
        var header = ImportSessionState.Header(sessionID: "s", sourceID: "c", sourceName: "C", options: ImportOptions(),
                                               units: [[item.id]], unitNames: ["a"], startedAt: Date())
        header.unitBytes = [1]
        var state = ImportSessionState(header: header)
        state.apply(.init(unitID: unit.id, status: .inPhotosRAWUnconfirmed(assetIdentifier: "x")))
        state.apply(.init(unitID: unit.id, status: .failed("late")))
        state.apply(.init(unitID: unit.id, status: .pending))
        if case .inPhotosRAWUnconfirmed(let asset) = state.status(of: unit.id) { XCTAssertEqual(asset, "x") } else { XCTFail("kept") }
        XCTAssertTrue(state.remaining(includingFailed: true).isEmpty)
        state.apply(.init(unitID: unit.id, status: .done(assetIdentifier: "x")))
        if case .done = state.status(of: unit.id) {} else { XCTFail("confirmed later") }
    }

    // MARK: What the check accepts

    func testTheCheckStillRequiresTheRAWResource() {
        let expect = PhotosExpectation(kind: .photo, hasAlternateRAW: true, rawName: "R_0001.ORF")
        XCTAssertEqual(PhotosVerifier.verdict(kinds: [.photo], expect: expect), .notKept(PhotosVerifier.rawMissingReason("R_0001.ORF")))
        XCTAssertEqual(PhotosVerifier.verdict(kinds: [.photo, .alternatePhoto], expect: expect), .confirmed)
        let jpegOnly = PhotosAssetSnapshot(kind: .photo, resources: [.photo], resourceNames: ["IMG_0001.JPG"],
                                           hasRAWResource: false, hasNonRAWImageResource: true)
        if case .notKept = PhotosVerifier.verdict(snapshot: jpegOnly, expect: expect) {} else { XCTFail("no RAW evidence: not confirmed") }
    }

    func testARAWListedUnderAnotherTypeIsAcceptedOnlyWithRAWEvidenceAndAJPEG() {
        let expect = PhotosExpectation(kind: .photo, hasAlternateRAW: true, rawName: "R_0001.ORF")
        let byType = PhotosAssetSnapshot(kind: .photo, resources: [.photo, .other], resourceNames: ["IMG_9.JPG", "IMG_9.ORF"],
                                         hasRAWResource: true, hasNonRAWImageResource: true)
        XCTAssertEqual(PhotosVerifier.verdict(snapshot: byType, expect: expect), .confirmed)
        let byName = PhotosAssetSnapshot(kind: .photo, resources: [.photo, .other], resourceNames: ["r_0001.orf", "R_0001.JPG"],
                                         hasRAWResource: false, hasNonRAWImageResource: true)
        XCTAssertEqual(PhotosVerifier.verdict(snapshot: byName, expect: expect), .confirmed, "file name compared without case")
        let rawOnly = PhotosAssetSnapshot(kind: .photo, resources: [.photo], resourceNames: ["R_0001.ORF"],
                                          hasRAWResource: true, hasNonRAWImageResource: false)
        if case .notKept = PhotosVerifier.verdict(snapshot: rawOnly, expect: expect) {} else { XCTFail("a RAW without its JPEG is not the pair") }
    }

    func testTheScreenSaysPlainlyWhatIsInPhotosAndWhatIsKept() throws {
        var input = ImportStatusInput(cardName: "CARD")
        input.stage = .ended
        input.total = 970
        input.added = 970
        input.rawUnconfirmed = 970
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.button, .checkRAWsAgain(pairs: 970))
        XCTAssertEqual(block.secondaryButton, .exportOriginals(pairs: 970))
        XCTAssertEqual(block.button?.label, "Check RAWs Again")
        XCTAssertTrue(block.sentences.joined(separator: " ").contains("970 photos are in Photos, but the RAW could not be confirmed. Their originals are kept in this app."),
                      block.sentences.joined(separator: " "))
        input.stage = .unfinished
        XCTAssertEqual(try XCTUnwrap(ImportStatusWording.block(input)).button, .checkRAWsAgain(pairs: 970))
    }

    // MARK: History (C)

    func testAnImportDoneInThreeRunsHasOneHistoryEntryThatEqualsTheJournal() async throws {
        let source = makeSource(pairs: 0)
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<9 {
            let name = String(format: "H_%04d.JPG", index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo, size: 32,
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            files[item.id] = Data(repeating: UInt8(index), count: 32)
        }
        let card = InMemoryImportSource(items: items + source.items, files: files)
        let destination = FakeDestination()
        let engine = makeEngine(card, destination)
        let units = ImportPlanner.units(for: card.items, options: ImportOptions())
        let store = ImportHistoryStore(fileURL: directory.appendingPathComponent("history.json"))
        var state = try engine.begin(units: units, options: ImportOptions())
        for limit in [3, 6, 1000] {
            let (summary, next) = await engine.run(state: state, units: units, mode: .oneAtATime,
                                                   isCancelled: { destination.delivered.count >= limit }, onProgress: { _, _ in })
            state = next
            let entry = ImportHistoryEntry(state: state, summary: summary, destination: "Photos library")
            let recorded = store.recordRun(entry, state: state)
            let counts = ImportJournalCounts(state)
            XCTAssertEqual(recorded.imported + recorded.alreadyImported, counts.added, "limit \(limit)")
            XCTAssertEqual(store.entries().count, 1, "one entry for the import")
        }
        XCTAssertEqual(ImportJournalCounts(state).added, 9)
        XCTAssertEqual(store.entries().first?.imported, 9)
        XCTAssertEqual(store.entries().first?.outcome, .finished)
    }

    // MARK: Cull never closes a card import (B)

    @MainActor
    func testACullImportThatSharesTheCardImportsStorageNeverClosesItsSession() throws {
        let journalURL = directory.appendingPathComponent("cardjournal", isDirectory: true)
        let stagingURL = directory.appendingPathComponent("cardstaging", isDirectory: true)
        let documents = directory.appendingPathComponent("docs", isDirectory: true)
        let journal = ImportJournal(directory: journalURL)
        let item = ImportItem(id: "A.JPG", filename: "A.JPG", relativePath: "A.JPG", kind: .photo, size: 3)
        let source = CullFilesImportSource(root: directory, title: "Cull", units: [ImportUnit(items: [item])],
                                           urls: ["A.JPG": directory.appendingPathComponent("A.JPG")])
        let engine = ImportEngine(source: source, destination: PhotosImportDestination(), journal: journal,
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")), stagingRoot: stagingURL)
        let cardSession = try engine.begin(units: [ImportUnit(items: [ImportItem(id: "C.ORF", filename: "C.ORF", relativePath: "C.ORF", kind: .raw, size: 3)])],
                                           options: ImportOptions())
        let staged = engine.stagingDirectory(for: cardSession.header.sessionID).appendingPathComponent("0", isDirectory: true)
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
        try Data("copy".utf8).write(to: staged.appendingPathComponent("C.ORF"))

        let previous = CullEngineImporter.cardImportStores
        CullEngineImporter.cardImportStores = { (journalURL, stagingURL) }
        defer { CullEngineImporter.cardImportStores = previous }
        let importer = CullEngineImporter(engine: engine, documentsURL: documents)
        try importer.begin(units: [ImportUnit(items: [item])])

        XCTAssertTrue(journal.sessionIDs().contains(cardSession.header.sessionID), "the card import's session is still there")
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.appendingPathComponent("C.ORF").path), "its staged copy too")
        XCTAssertFalse(FileManager.default.fileExists(atPath: documents.appendingPathComponent(ImportStagingJanitor.recoveredFolderName).path),
                       "nothing was moved")
    }
}
