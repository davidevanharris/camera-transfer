import XCTest
@testable import CameraTransfer

/// Findings of the outside review, re-checked and fixed (reliability pass). Synthetic data only.
@MainActor
final class ImportReviewFixesTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeEngine(_ source: ImportSource) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: FakeBatchDestination(),
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        engine.inFlightRecheckDelays = [0.01]
        return engine
    }

    private func cameraSource(id: String = "memory") -> InMemoryImportSource {
        let data = Data(repeating: 3, count: 120)
        let item = ImportItem(id: "DCIM/100/A.JPG", filename: "A.JPG", relativePath: "DCIM/100/A.JPG", kind: .photo,
                              size: 120, captureDate: Date(timeIntervalSince1970: 1_700_000_000))
        let source = InMemoryImportSource(id: id, items: [item], files: [item.id: data])
        source.needsListingAfterSuspension = true
        return source
    }

    // MARK: 1. End Import or Pause is never undone by the automatic continuation after an iOS pause

    func testAnImportYouEndedIsNotContinuedAfterTheAppComesBack() async throws {
        let source = cameraSource()
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try makeEngine(source).begin(units: units, options: ImportOptions())
        let model = ImporterModel()
        model.engineFactory = { [unowned self] source, _ in self.makeEngine(source) }
        model.useExtraSource(source)
        await model.untilIdle()
        XCTAssertEqual(source.listCount, 1)
        model.unfinishedSessions = [begun]
        model.pendingResume = begun
        model.endImport()
        model.continueAfterBackgroundPause(begun)
        await model.untilIdle()
        XCTAssertEqual(source.listCount, 1, "the card is not read again for an import you ended")
        XCTAssertFalse(model.isImporting)
        XCTAssertNil(model.summary, "no run started")
        XCTAssertEqual(model.marks.mark(for: begun.header.sessionID), .ended, "the Stopped mark stays")
    }

    func testAnImportYouPausedIsNotContinuedAfterTheAppComesBack() async throws {
        let source = cameraSource()
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try makeEngine(source).begin(units: units, options: ImportOptions())
        let model = ImporterModel()
        model.engineFactory = { [unowned self] source, _ in self.makeEngine(source) }
        model.useExtraSource(source)
        await model.untilIdle()
        model.unfinishedSessions = [begun]
        model.pendingResume = begun
        model.pause()
        model.continueAfterBackgroundPause(begun)
        await model.untilIdle()
        XCTAssertNil(model.summary, "no run started")
        XCTAssertEqual(model.marks.mark(for: begun.header.sessionID), .paused)
    }

    // MARK: 2. Import tapped during the card's Photos check

    func testImportTappedDuringTheCheckStartsOnlyForWhatItWasTappedFor() {
        XCTAssertEqual(ImportDeferredStart.decide(tappedSourceID: "A", currentSourceID: "A", pickedSome: true, selectionNowEmpty: false), .start)
        XCTAssertEqual(ImportDeferredStart.decide(tappedSourceID: "A", currentSourceID: "A", pickedSome: false, selectionNowEmpty: true), .start,
                       "nothing picked: everything shown, as tapped")
        XCTAssertEqual(ImportDeferredStart.decide(tappedSourceID: "A", currentSourceID: "A", pickedSome: true, selectionNowEmpty: true),
                       .pickedAlreadyInPhotos, "one picked photo never becomes the whole card")
        XCTAssertEqual(ImportDeferredStart.decide(tappedSourceID: "A", currentSourceID: "B", pickedSome: false, selectionNowEmpty: true),
                       .otherCardOpened, "never starts on a card opened meanwhile")
        XCTAssertEqual(ImportDeferredStart.decide(tappedSourceID: "A", currentSourceID: nil, pickedSome: false, selectionNowEmpty: true),
                       .otherCardOpened)
    }

    // MARK: 4. Try Again: the import shown, and never another card's files

    private func session(_ id: String, sourceID: String, volume: String?, failed: Bool) -> ImportSessionState {
        let unit = "DCIM/100/A.JPG"
        let header = ImportSessionState.Header(sessionID: id, sourceID: sourceID, sourceName: "CARD_\(sourceID)", options: ImportOptions(),
                                               units: [[unit]], unitNames: ["A.JPG"], startedAt: Date(timeIntervalSince1970: 0),
                                               sourceVolume: volume, unitBytes: [120])
        var state = ImportSessionState(header: header)
        if failed { state.apply(.init(unitID: unit, status: .failed("Input/output error"))) }
        return state
    }

    func testTryAgainIsForTheOpenCardsImportNotAnEarlierRunOfAnotherCard() async {
        let model = ImporterModel()
        model.useExtraSource(cameraSource(id: "B"))
        await model.untilIdle()
        let earlier = session("run-A", sourceID: "A", volume: nil, failed: true)
        let shown = session("run-B", sourceID: "B", volume: nil, failed: true)
        model.session = earlier
        model.summary = ImportRunSummary()
        model.pendingResume = shown
        XCTAssertEqual(model.retryTarget?.header.sessionID, "run-B")
    }

    func testTryAgainRefusesAnotherCardUnderTheSameID() async {
        let model = ImporterModel()
        model.engineFactory = { [unowned self] source, _ in self.makeEngine(source) }
        let source = cameraSource(id: "card")
        source.volumeIdentity = "uuid:B"
        model.useExtraSource(source)
        await model.untilIdle()
        let state = session("run-card", sourceID: "card", volume: "uuid:A", failed: true)
        model.pendingResume = state
        model.retryFailed()
        XCTAssertFalse(model.isImporting, "another card's file is never imported as this import's")
        XCTAssertEqual(model.resumeNote, ImportResumeUnits.differentCardNote("CARD_card"))
        XCTAssertEqual(source.copyCount["DCIM/100/A.JPG"] ?? 0, 0)
    }

    // MARK: 8. Time left

    func testAShortPhotosStallDoesNotPushTheSpeedToAlmostNothing() {
        var meter = ImportRateMeter()
        let start = Date(timeIntervalSince1970: 0)
        var value = 0.0
        var t = 0.0
        for _ in 0..<150 { t += 0.2; value += 2; meter.add(value, at: start.addingTimeInterval(t)) }
        let before = try? XCTUnwrap(meter.rate)
        XCTAssertNotNil(before)
        // Photos takes a block: reports keep coming five times a second, nothing moves for 25 s.
        for _ in 0..<125 { t += 0.2; meter.add(value, at: start.addingTimeInterval(t)) }
        XCTAssertGreaterThan(meter.rate ?? 0, (before ?? 0) * 0.3, "a stall is not a speed of almost nothing")
    }

    func testTimeLeftAfterTheCardWasPulledFollowsPhotosOnly() {
        var estimator = ImportETAEstimator()
        let start = Date(timeIntervalSince1970: 1000)
        // The card stage ended (card pulled at 30%); Photos goes on with what was copied.
        func input(_ second: Int, cardEnded: Bool) -> ImportETAEstimator.Input {
            let card = Int64(min(second, 30)) * 100_000_000
            return ImportETAEstimator.Input(cardBytesDone: card, cardBytesTotal: 10_000_000_000, cardFinished: cardEnded,
                                            photosItemsDone: second, photosItemsTotal: 30, photosBytesDone: Int64(second) * 100_000_000,
                                            photosBytesTotal: 3_000_000_000, pipelined: true)
        }
        var last: ImportETA?
        for second in 0...25 { if let eta = estimator.update(input(second, cardEnded: second >= 20), now: start.addingTimeInterval(Double(second))) { last = eta } }
        XCTAssertNil(last?.cardLine, "no card time once reading has ended")
        XCTAssertLessThan(last?.photosSecondsLeft ?? .infinity, 60, "5 items left at 1 a second: not the card's time")
    }
}
