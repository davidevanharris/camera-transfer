import XCTest
import UIKit
import CoreGraphics
@testable import CameraTransfer

// Drafted tests that settle claims of the outside (ChatGPT) review against release-1221.
// Each test says above it what is expected on the current code:
//   PASS = the claim is not real or already fixed;  FAIL = the claim is real.
// Nothing here was compiled or run. Synthetic data only. Reuses FakeDestination (ImportEngineTests.swift),
// FakeTaskScheduler / FakeTaskHandle (FeatureBackgroundWorkTests.swift), FakeCullSource / FakeAnalyzer
// (CullTestSupport.swift) and CullTestWaiting (CullTestWaiting.swift).

// MARK: - Private helpers

/// A Photos-like destination: atomic blocks, a hook before each block and right before the change is handed
/// over, blocks that fail on demand, receipts without an asset, a delay, and a count of every add per unit.
private final class ClaimsPhotos: ImportDestination, @unchecked Sendable {
    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    var supportsBatch = true
    private let lock = NSLock()
    private var counter = 0
    private(set) var adds: [String: Int] = [:]
    private(set) var calls: [[String]] = []
    /// Assets that exist (readable when `canRead`).
    var assets: Set<String> = []
    var canRead = true
    /// Before each block: its unit ids and how many blocks came before.
    var beforeBlock: (([String], Int) -> Void)?
    /// Right before `willCommit` is called (the journal can be broken there).
    var beforeCommit: (() -> Void)?
    var failEverything = false
    var returnsNoAsset = false
    var delay: TimeInterval = 0

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)],
                                              willCommit: { _ in })
        return receipts[unit.id] ?? ImportReceipt()
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        let ids = batch.map(\.unit.id)
        let index: Int = lock.withLock { calls.append(ids); return calls.count - 1 }
        beforeBlock?(ids, index)
        if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        if failEverything {
            throw NSError(domain: "PHPhotosErrorDomain", code: 3302, userInfo: [NSLocalizedDescriptionKey: "Invalid resource"])
        }
        if returnsNoAsset {
            return Dictionary(uniqueKeysWithValues: ids.map { ($0, ImportReceipt()) })
        }
        var identifiers: [String: String] = [:]
        lock.withLock {
            for id in ids {
                counter += 1
                identifiers[id] = "asset-\(counter)"
            }
        }
        beforeCommit?()
        willCommit(identifiers)
        lock.withLock {
            for id in ids { adds[id, default: 0] += 1 }
            assets.formUnion(identifiers.values)
        }
        return identifiers.mapValues { ImportReceipt(assetIdentifier: $0, files: []) }
    }

    func assetExists(_ identifier: String) -> Bool? { canRead ? lock.withLock { assets.contains(identifier) } : nil }
}

/// A card whose listing throws a CancellationError of its own (its task was never cancelled).
private final class CancellingListSource: ImportSource, @unchecked Sendable {
    let id = "cancelling"
    let displayName = "CARD_C"
    let kindLabel = "Test source"
    let supportsDelete = false

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] { throw CancellationError() }
    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {}
    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? { nil }
    func metadata(for item: ImportItem) async -> ImportMetadata? { nil }
    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        throw ImportSourceError.notAvailable(displayName)
    }
    func delete(_ items: [ImportItem]) async -> ImportDeleteReport { ImportDeleteReport() }
}

final class OutsideReviewClaimsTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("claims-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index + 1), count: 200 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 5)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private var journalURL: URL { directory.appendingPathComponent("journal") }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination, ledger: ImportLedger? = nil,
                            keepCopyRoot: URL? = nil) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: journalURL),
                                  ledger: ledger ?? ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil },
                                  keepCopyRoot: keepCopyRoot)
        engine.inFlightRecheckDelays = [0.01]
        engine.readRetry = .immediate
        engine.readSleep = { _ in }
        engine.sleep = { _ in }
        engine.appFacts = { ImportAppFacts(inForeground: true, screenLocked: false) }
        return engine
    }

    @MainActor
    private func makeModel() -> ImporterModel {
        let model = ImporterModel()
        model.engineFactory = { [unowned self] source, _ in self.makeEngine(source, FakeDestination()) }
        return model
    }

    // MARK: - Confirmed #15 (round 1 #2): a failed ledger write

    // Expected on current code: PASS (fixed by c0edfab6: the entries are kept in memory, the items are not
    // reported as failed, and the journal rewrites the ledger after a relaunch).
    func testClaim15_aFailedLedgerWriteIsKeptAndRestoredSoNothingIsImportedTwice() async throws {
        let url = directory.appendingPathComponent("ledger.jsonl")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)  // a folder where the file goes
        let ledger = ImportLedger(fileURL: url)
        let source = makeSource(["A.JPG", "B.JPG"])
        let engine = makeEngine(source, FakeDestination(), ledger: ledger)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (summary, after) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 2)
        XCTAssertTrue(summary.failed.isEmpty, "\(summary.failed)")
        XCTAssertEqual(summary.notRecorded, 2)
        XCTAssertTrue(ledger.hasUnsaved, "kept in memory, written later")
        // Relaunch with a writable ledger: the journal writes what was missing.
        try FileManager.default.removeItem(at: url)
        let relaunched = ImportLedger(fileURL: url)
        XCTAssertTrue(ImporterModel.ledgerRestored(from: after, ledger: relaunched))
        XCTAssertEqual(relaunched.entries().count, 2)
    }

    // MARK: - Confirmed #16 (round 1 #1): the journal write inside willCommit fails, Photos still commits

    // Expected on current code: PASS. This only shows the mitigation (the run stops and the ledger is still
    // written, so a re-import adds nothing). The claim itself (the app killed between Photos' commit and the
    // ledger write) cannot be produced by a unit test, and `willCommit` returns Void, so no destination can be
    // told to abort: see the report.
    func testClaim16_aJournalFailureInsideTheChangeStillLeavesTheItemRecordedInTheLedger() async throws {
        let source = makeSource(["A.JPG"])
        let destination = ClaimsPhotos()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let record = journalURL.appendingPathComponent(ImportJournal.folderName(begun.header.sessionID))
        destination.beforeCommit = { _ = try? FileManager.default.removeItem(at: record) }
        let (summary, _) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(destination.adds[units[0].id], 1, "the change went through: willCommit cannot stop it")
        XCTAssertNotNil(summary.stopReason, "the run stops once its journal cannot be written")
        let checker = ImportedChecker(providers: [LedgerProvider(identities: engine.ledger.identities())])
        XCTAssertEqual(checker.reason(for: source.items[0]), .importedByImporter, "a re-import finds it in the ledger")
    }

    // MARK: - Confirmed #17 (round 1 #5): "Also keep a copy" after a name clash, on every retry

    // Expected on current code: FAIL (real). keepCopy (ImportEngine.swift ~2258-2270) compares only the plain
    // name; once that name is taken by another file, every retry makes another "-N" copy.
    func testClaim17_keptCopyIsNotDuplicatedOnRetry() async throws {
        let keepRoot = directory.appendingPathComponent("Documents", isDirectory: true)
        let source = makeSource(["A.JPG"])
        let destination = FakeDestination()
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        destination.failingUnitIDs = [units[0].id]
        var options = ImportOptions()
        options.alsoKeepCopy = true
        let engine = makeEngine(source, destination, keepCopyRoot: keepRoot)
        // Another photo with the same name is already in the app folder (another camera, another day's card).
        let folder = FolderImportDestination.folder(root: keepRoot, camera: ImportEngine.camera(for: units[0]), date: units[0].sortDate)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0xEE, count: 50).write(to: folder.appendingPathComponent("A.JPG"))

        let begun = try engine.begin(units: units, options: options)
        let (_, first) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { _, _ in })
        // Try Again (Photos still refuses it): the copy is made again.
        _ = await engine.run(state: first, units: units, includeFailed: true, isCancelled: { false }, onProgress: { _, _ in })

        let original = try XCTUnwrap(source.files[source.items[0].id])
        let kept = (try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
            .filter { (try? Data(contentsOf: $0)) == original }
        XCTAssertEqual(kept.count, 1, "one kept copy of the photo, not one per try: \(kept.map(\.lastPathComponent))")
    }

    // MARK: - Confirmed #18 (round 1 #12): item-by-item fallback after a failed block ignores Stop

    // Expected on current code: PASS (fixed by 3cd3c897: the fallback loop checks context.isCancelled(),
    // ImportEngine.swift ~2068).
    func testClaim18_aStopDuringAFailedBlockAddsNothingMoreOneByOne() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG", "D.JPG", "E.JPG"])
        let destination = ClaimsPhotos()
        let flag = ImportCancelFlag()
        let engine = makeEngine(source, destination)
        engine.batchUnits = 10
        destination.beforeBlock = { ids, index in
            if index == 0 { Thread.sleep(forTimeInterval: 0.3) }  // the card stage gets ahead: the next block holds several
            if ids.count > 1 && !flag.isSet {
                flag.stop(.system)
                destination.failEverything = true
            }
        }
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        _ = await engine.run(state: begun, units: units, mode: .pipelined, isCancelled: { flag.isSet },
                             stopRequest: { flag.stopRequest }, onProgress: { _, _ in })
        let multi = try XCTUnwrap(destination.calls.firstIndex { $0.count > 1 }, "no block of several photos: \(destination.calls)")
        XCTAssertEqual(destination.calls.count, multi + 1, "no single adds after the stop: \(destination.calls)")
    }

    // MARK: - Confirmed #19 (round 1 #10): leaving the app during the 15 s wait for the camera

    // Expected on current code: PASS. continueAfterBackgroundPause's wait returns when the app is not active
    // (ImporterModel.swift ~572) and the flag is already cleared (~544), but the session keeps its
    // .systemPaused stop reason, so the 3 s watcher (resumeReturnedSource) continues it once the camera is
    // listed again. This checks that fallback's rule; the UIApplication-dependent path itself is not unit tested.
    func testClaim19_aPauseByIOSStillContinuesByItselfWhenTheCameraIsBack() {
        let input = ImportAutoResumeDecision.Input(appActive: true, isImporting: false, isScanning: false,
                                                   resumeAlreadyWaiting: false, markedByPerson: false,
                                                   sessionHasWorkLeft: true, stopReason: .systemPaused,
                                                   sourceListed: true, sourceReachable: true, sameVolume: true,
                                                   autoResumesSoFar: 0, secondsSinceLastAutoResume: nil)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input), .reopenAndResume)
        XCTAssertTrue(ImportStopReason.systemPaused.resumesWhenSourceReturns)
        XCTAssertEqual(ImportReturnPlan.decide(sourcePresent: true, sourceComesBack: true, waited: 3, hasCopiedToAdd: false),
                       .resumeFromSource)
    }

    // MARK: - Confirmed #20 (round 1 #17): a queued import uses the source object captured when it was queued

    // Expected on current code: FAIL (real). startNextQueued (ImporterModel.swift ~1678-1697) builds the engine
    // from next.source, not from the source listed now under the same id.
    @MainActor
    func testClaim20_aQueuedImportReadsTheSourceObjectListedNowNotTheOneQueued() async throws {
        let queuedObject = makeSource(["A.JPG"])
        let model = makeModel()
        model.useExtraSource(queuedObject)
        await model.untilIdle()
        let units = ImportPlanner.units(for: queuedObject.items, options: ImportOptions())
        model.queueImport(source: queuedObject, sourceName: "Memory card", units: units, options: ImportOptions())
        // The camera came back as a new object under the same id.
        let current = makeSource(["A.JPG"])
        model.useExtraSource(current)
        model.startNextQueued()
        await model.untilIdle()
        XCTAssertEqual(current.copyCount["DCIM/100/A.JPG"] ?? 0, 1, "read from the source listed now")
        XCTAssertEqual(queuedObject.copyCount["DCIM/100/A.JPG"] ?? 0, 0, "never from the stale object")
        model.useExtraSource(nil)
    }

    // MARK: - Confirmed #21 (round 1 #18): auto-resume approves one session, select() opens another

    // Expected on current code: FAIL (real). resumeReturnedSource decides for session X, then select(sourceID)
    // picks the first unfinished session of that source (ImporterModel.swift ~824).
    @MainActor
    func testClaim21_theSessionAutoResumeApprovedIsTheOneThatIsResumed() async throws {
        XCTExpectFailure("Outside review #21 is real: resumeReturnedSource approves one session and select() opens unfinishedSessions.first. Left for the import owner (FINDINGS.md).")
        try XCTSkipUnless(UIApplication.shared.applicationState == .active, "auto-resume runs only with the app in front")
        let source = makeSource(["A.JPG"])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let engine = makeEngine(source, FakeDestination())
        let other = try engine.begin(units: units, options: ImportOptions())     // no stop reason recorded
        let approved = try engine.begin(units: units, options: ImportOptions())  // stopped: the card went away
        let model = makeModel()
        model.useExtraSource(source)
        await model.untilIdle()
        model.unfinishedSessions = [other, approved]
        var entry = ImportHistoryEntry(id: approved.header.sessionID, sourceName: "Memory card", startedAt: Date(), endedAt: Date(),
                                       outcome: .stopped, destination: "Photos", imported: 0, alreadyImported: 0,
                                       notImported: 0, remaining: 1, cause: .sourceDisconnected, problems: [])
        entry.stopReason = .sourceDisconnected
        model.history = [entry]
        model.pendingResume = nil
        model.resumeReturnedSource(trigger: "test")
        XCTAssertEqual(model.pendingResume?.header.sessionID, approved.header.sessionID,
                       "the import that was approved (and counted) is the one continued")
        await model.untilIdle()
        model.useExtraSource(nil)
    }

    // MARK: - Confirmed #22 (round 1 #20) and #23 (round 1 #21)
    // No test: both need a security-scoped bookmark saved through the private rememberBookmark/rememberedFolder
    // (shared UserDefaults) and, for #22, ImporterModel.start(). See the report for the code evidence.

    // MARK: - Confirmed #28 (round 2 #B19): progress taken back on a held retry

    // Expected on current code: PASS (claim not real as stated). After a rollback TimeEstimate rebuilds its
    // window from the old peak (TimeEstimate.swift ~79-81); with no gain over the window it keeps the shown
    // figure unchanged (~90-93, no countdown), then over-estimates for up to ~30 s. It never counts down to
    // "Less than a minute".
    func testClaim28_B19_aRollbackOnAHeldRetryNeverCountsDownToLessThanAMinute() {
        var estimate = TimeEstimate()
        let start = Date(timeIntervalSinceReferenceDate: 50_000)
        let total = 10_000.0
        for second in 0...120 {
            estimate.add(done: Double(second) * 10, total: total, at: start.addingTimeInterval(Double(second)))
        }
        XCTAssertNotNil(estimate.shownSeconds)
        // The held unit's bytes are taken back (cardBytesDone = bytesBefore), then reading goes on at the same speed.
        for second in 121...240 {
            let done = 1_100 + Double(second - 121) * 10
            estimate.add(done: done, total: total, at: start.addingTimeInterval(Double(second)))
            let trulyLeft = (total - done) / 10
            XCTAssertNotEqual(estimate.text, "Less than a minute left", "at \(second) s with \(Int(trulyLeft)) s left")
            if let shown = estimate.shownSeconds {
                XCTAssertGreaterThan(shown, trulyLeft / 3, "at \(second) s: \(Int(shown)) s shown, \(Int(trulyLeft)) s left")
            }
        }
    }

    // MARK: - Confirmed #29 (round 2 #B20): "Estimating…" with sparse progress

    // Expected on current code: FAIL (real in the literal sense, narrow). settledSeconds (TimeEstimate.swift
    // ~124) needs 4 samples before the 30 s fallback, so with a report every 15 s the figure first shows at 60 s.
    // Import reports about 5 times a second, so Import never meets this; it needs reports more than 7.5 s apart.
    func testClaim29_B20_sparseReportsGetAFigureOnceMaximumEstimatingHasPassed() {
        var estimate = TimeEstimate()
        let start = Date(timeIntervalSinceReferenceDate: 80_000)
        for step in 0...2 {
            estimate.add(done: Double(step) * 150, total: 10_000, at: start.addingTimeInterval(Double(step) * 15))
        }
        // 30 s (maximumEstimating) have passed with steady progress.
        XCTAssertTrue(estimate.isSettled, "never \"Estimating…\" past maximumEstimating: \(estimate.text)")
    }

    // MARK: - Confirmed #30 (round 2 #B22): skipped or reused files counted as card speed

    // Expected on current code: PASS (fixed by c0edfab6: finishCard counts cardBytesSkipped for skipped and
    // reused units, ImportEngine.swift ~1202-1208, and ImporterModel.apply leaves them out of both estimators).
    func testClaim30_B22_aReusedStagedCopyIsReportedAsSkippedNotRead() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let destination = FakeDestination()
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        destination.failingUnitIDs = [units[0].id]
        let engine = makeEngine(source, destination)
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, first) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { _, _ in })
        destination.failingUnitIDs = []
        let lock = NSLock()
        var last = ImportProgressSnapshot()
        _ = await engine.run(state: first, units: units, includeFailed: true, isCancelled: { false }, onProgress: { snapshot, _ in
            lock.withLock { if snapshot.sequence >= last.sequence { last = snapshot } }
        })
        let final = lock.withLock { last }
        XCTAssertEqual(final.cardBytesSkipped, units[0].totalSize, "the copy kept from the first run is not card reading")

        // And the time left does not take a skip of half the work for speed.
        var left = ImportStageTimeLeft()
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        let total: Int64 = 20_000_000_000
        let half: Int64 = 10_000_000_000
        for tick in 0...120 {
            let t = Double(tick)
            let card = t < 1 ? 0 : half + Int64((t - 1) * 20_000_000)
            left.add(cardBytesDone: card, photosBytesDone: card, bytesTotal: total, cardFinished: false,
                     at: t0.addingTimeInterval(t), cardBytesSkipped: t < 1 ? 0 : half, photosBytesSkipped: t < 1 ? 0 : half)
            let trulyLeft = Double(total - card) / 20_000_000
            if let seconds = left.seconds { XCTAssertGreaterThan(seconds, trulyLeft / 3, "at \(tick) s: \(left.text)") }
        }
    }

    // MARK: - Confirmed #31 (round 2 #B23): Cull frames/s
    // No test: `rate` is only set after more than 1 s of fresh analysis, which the fake analyser never reaches,
    // and the "not reset" case needs a species-only run. See the report.

    // MARK: - Confirmed #32 (round 2 #B25): Photos seconds counted twice when a receipt fails

    // Expected on current code: FAIL (real, log/summary only). The per-item path adds the block time at
    // ImportEngine.swift ~2088, then throws noAsset at ~2092 and adds the same span again at ~2103.
    func testClaim32_B25_photosSecondsAreCountedOnceWhenAReceiptHasNoAsset() async throws {
        let source = makeSource(["A.JPG"])
        let destination = ClaimsPhotos()
        destination.returnsNoAsset = true
        destination.delay = 0.3
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (summary, _) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.failed.count, 1)
        XCTAssertGreaterThanOrEqual(summary.timings.photosSeconds, 0.29)
        // Expected failure around the assertion itself: after an await it is recorded on another thread.
        let seconds = summary.timings.photosSeconds
        XCTExpectFailure("Outside review #32 is real (log only): Photos seconds are added twice when a receipt has no asset. Left for the import owner (FINDINGS.md).") {
            XCTAssertLessThan(seconds, 0.45, "one 0.3 s change counted once: \(seconds)")
        }
    }

    // MARK: - Unsure round 1 #4: crash-recovered RAW+JPEG pair completed without a RAW check

    // Expected on current code: FAIL (inconsistency is real). A pair found in Photos through its journaled
    // in-flight asset is completed as .done (existence only; ImportEngine.swift ~1318-1324, 1331-1336,
    // 1515-1518, 1539-1542), while the same pair found through knownAssets is recorded .inPhotosRAWUnconfirmed
    // (~1292-1299). The second assertion (never claimed verified) is expected to hold.
    func testClaimR1_04_aRecoveredPairIsRecordedAsRAWUnconfirmedNotDone() async throws {
        XCTExpectFailure("Outside review R1 #4 is real: a recovered RAW+JPEG pair is completed as done, not RAW-unconfirmed. Left for the import owner (FINDINGS.md).")
        let source = makeSource(["P1.JPG", "P1.ORF"])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        XCTAssertEqual(units.count, 1)
        let pair = units[0]
        XCTAssertGreaterThan(pair.items.count, 1)
        let destination = ClaimsPhotos()
        destination.assets = ["asset-X"]  // Photos committed the change the app ended in
        let engine = makeEngine(source, destination)
        var state = try engine.begin(units: units, options: ImportOptions())
        state.apply(.init(unitID: pair.id, status: .delivering(assetIdentifier: "asset-X")))
        let (_, after) = await engine.run(state: state, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertTrue(destination.adds.isEmpty, "never added a second time")
        XCTAssertTrue(after.verifiedFileIDs.isEmpty, "its RAW is never claimed verified")
        XCTAssertEqual(after.status(of: pair.id), .inPhotosRAWUnconfirmed(assetIdentifier: "asset-X"),
                       "the same rule as a pair found through knownAssets: \(after.status(of: pair.id))")
    }

    // MARK: - Unsure round 1 #6 (15 s duplicate-check timeout): no test (needs full Photos access and the
    // private cardLibraryTask). See the report.

    // MARK: - Unsure round 1 #7: a listing that throws CancellationError by itself

    // Expected on current code: FAIL (latent, no shipped source throws this by itself). The catch in list()
    // returns on any CancellationError (ImporterModel.swift ~985), so the phase stays .listing ("Reading…").
    @MainActor
    func testClaimR1_07_aListingThatThrowsCancellationByItselfDoesNotStayReadingForever() async {
        let source = CancellingListSource()
        let model = ImporterModel()
        model.useExtraSource(source)
        await model.untilIdle()
        XCTAssertFalse(model.isScanning, "the screen must not say it is reading a card whose listing ended")
        model.useExtraSource(nil)
    }

    // MARK: - Unsure round 1 #13: Resume after a paused Try Again

    // Expected on current code: FAIL (real, by design, low). resume() always runs with includeFailed: false
    // (ImporterModel.swift ~1369), so failures a paused Try Again had not reached stay failed until Try Again
    // is tapped again. (The state below is exactly what a Try Again paused before its first item leaves.)
    @MainActor
    func testClaimR1_13_resumeAfterAPausedTryAgainCarriesOnWithTheFailures() async throws {
        XCTExpectFailure("Outside review R1 #13 is real (by design): Resume after a paused Try Again ignores the failures. Product decision (FINDINGS.md).")
        let source = makeSource(["A.JPG"])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        var state = try makeEngine(source, FakeDestination()).begin(units: units, options: ImportOptions())
        state.apply(.init(unitID: units[0].id, status: .failed("Input/output error")))
        let model = makeModel()
        model.useExtraSource(source)
        await model.untilIdle()
        model.unfinishedSessions = [state]
        model.pendingResume = state
        model.resume(state)
        await model.untilIdle()
        XCTAssertEqual(source.copyCount["DCIM/100/A.JPG"] ?? 0, 1, "Resume carries on with what Try Again was doing")
        model.useExtraSource(nil)
    }

    // MARK: - Unsure round 1 #19: select() auto-resumes on every appearance, with no limit

    // Expected on current code: FAIL (real; intended F1 behaviour without a limit). select() (ImporterModel.swift
    // ~823-830) starts the unfinished import each time the source is opened; only resumeReturnedSource counts
    // attempts (ImportAutoResumeDecision.maxAutoResumes).
    @MainActor
    func testClaimR1_19_aFlakyCameraIsNotAutoResumedWithoutLimit() async throws {
        XCTExpectFailure("Outside review R1 #19 is real: select() auto-resumes with no attempt limit. Left for the import owner (FINDINGS.md).")
        let source = makeSource(["A.JPG"])
        source.failingIDs = ["DCIM/100/A.JPG"]  // drops every time it is read
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try makeEngine(source, FakeDestination()).begin(units: units, options: ImportOptions())
        let journal = ImportJournal(directory: journalURL)
        let model = makeModel()
        model.useExtraSource(source)
        await model.untilIdle()
        for _ in 0..<7 {
            // The camera appears again (refreshDevices selects it).
            model.unfinishedSessions = [journal.load(sessionID: begun.header.sessionID) ?? begun]
            model.select(source.id)
            await model.untilIdle()
        }
        XCTAssertLessThanOrEqual(source.copyCount["DCIM/100/A.JPG"] ?? 0, ImportAutoResumeDecision.maxAutoResumes,
                                 "automatic resumes are limited, also when the camera keeps reappearing")
        model.useExtraSource(nil)
    }

    // MARK: - Unsure round 1 #22, #23, #24: no test (#22 needs an ImageCaptureCore device; #23 is main-queue
    // FIFO ordering; #24 needs a hook to hold the RAW export inside discardUnfinished). See the report.

    // MARK: - Unsure round 1 #25: a unit whose card file changed lets the card stage say "off the card"

    // Expected on current code: FAIL (real, low). Units in `changed` are left out of cardUnitIDs
    // (ImportEngine.swift ~865-867), so cardFinished is true (and the "card done" haptic fires in the
    // pipeline) while that file was never copied off the card.
    func testClaimR1_25_aFileThatChangedOnTheCardKeepsTheCardStageFromClaimingDone() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let engine = makeEngine(source, FakeDestination())
        let begun = try engine.begin(units: units, options: ImportOptions())
        // B is listed with another size now: the import screen passes it as changed, and only A as a unit.
        let (summary, after) = await engine.run(state: begun, units: [units[0]], unlistedStayOnCard: true,
                                                changedOnCard: [units[1].id], isCancelled: { false }, onProgress: { _, _ in })
        if case .failed = after.status(of: units[1].id) {} else { XCTFail("\(after.status(of: units[1].id))") }
        XCTAssertFalse(summary.cardFinished, "a file only on the card means the card is not done")
    }

    // MARK: - Unsure round 2 #B7: Stop after a background pause, before the app's return handler

    // Expected on current code: PASS (fixed by 3c35aed7: cancelAnalysis clears pausedInBackground and ends
    // its pill, CullSessionModel.swift ~671-675).
    @MainActor
    func testClaimB07_stopAfterABackgroundPauseIsNotUndoneOnReturn() async throws {
        let folder = directory.appendingPathComponent("cull", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "claims-\(UUID().uuidString)"))
        let model = CullSessionModel(analyzer: FakeAnalyzer(),
                                     cache: CullAnalysisCache(directory: folder),
                                     decisionStore: CullDecisionStore(directory: folder),
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder))
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        var background = false
        model.appInBackground = { background }
        model.windDown = AnalysisWindDown(grace: BackgroundGracePeriod(begin: { _, _ in .invalid }, end: { _ in }))
        model.releaseImagesInBackground = {}
        defer { model.close() }
        var items: [CullItem] = []
        let base = 1_700_000_000.0
        for b in 0..<40 {
            for f in 0..<6 {
                let date = Date(timeIntervalSince1970: base + Double(b) * 600 + Double(f) * 0.1)
                let name = "AB\(b)F\(f)"
                items.append(CullItem(id: .file(filename: name + ".JPG", captureDate: date, size: 100), name: name,
                                      captureDate: date, cameraKey: "OM-3", cameraName: "OM-3"))
            }
        }
        model.start(FakeCullSource(items: items))
        await CullTestWaiting.until(model) { !model.analyses.isEmpty }
        background = true
        model.appEnteredBackground()
        try XCTSkipUnless(model.pausedInBackground, "the analysis ended before the app left on this run")
        model.cancelAnalysis()  // Stop, before the app's return handler ran
        background = false
        model.resumeIfPaused()
        XCTAssertFalse(model.pausedInBackground)
        XCTAssertFalse(model.isRunning, "a stopped analysis does not start again on return")
    }

    // MARK: - Unsure round 2 #B10, #B11: no test (BGContinuedProcessingTask expiration; ActivityKit). See the report.

    // MARK: - Unsure round 2 #B14: a late report() revives a finished job

    // Expected on current code: FAIL (real, low). report(...) sets job.state = .running with no check that the
    // job is still running (BackgroundWork.swift ~517-542); with a Live Activity it would start a new one.
    @MainActor
    func testClaimB14_aLateReportDoesNotReviveAFinishedJob() {
        XCTExpectFailure("Outside review B14 is real: a late report() sets a finished job back to running. Left for the BackgroundWork owner (FINDINGS.md).")
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: nil)
        work.activityCenter = nil
        work.begin(title: "Analyzing", subtitle: "10 photos")
        work.finish(.success)
        XCTAssertEqual(work.job.state, .finished)
        work.report(done: 3, of: 10, verb: "Analyzed")
        XCTAssertEqual(work.job.state, .finished, "a report after the end changes nothing")
    }

    // MARK: - Unsure round 2 #B15: a late launch callback completes with success

    // Expected on current code: PASS. While the driver lives, a job that failed before its task launched
    // completes that task as failed (machine.launched -> finishedBeforeLaunch, BackgroundWork.swift ~170-172).
    @MainActor
    func testClaimB15a_aJobThatFailedBeforeLaunchCompletesItsTaskAsFailed() {
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: scheduler)
        work.activityCenter = nil
        work.begin(title: "Analyzing", subtitle: "10 photos")
        work.finish(.failure)
        let handle = FakeTaskHandle()
        scheduler.submissions.first?.launched(handle)
        XCTAssertEqual(handle.completions, [false])
    }

    // Expected on current code: FAIL (real, narrow). Once the driver is gone (callers drop it after finish), the
    // launch handler's `guard let self` fallback completes the task with success: true (BackgroundWork.swift
    // ~713-716), whatever the job's outcome was.
    @MainActor
    func testClaimB15b_aLateLaunchAfterTheDriverIsGoneDoesNotReportAFailedJobAsDone() throws {
        XCTExpectFailure("Outside review B15 (narrow) is real: after the driver is freed, a failed launch completes with success. Left for the BackgroundWork owner (FINDINGS.md).")
        let scheduler = FakeTaskScheduler()
        var work: BackgroundWork? = BackgroundWork(kind: .cullingAnalysis, scheduler: scheduler)
        work?.activityCenter = nil
        work?.begin(title: "Analyzing", subtitle: "10 photos")
        work?.finish(.failure)
        weak var gone = work
        work = nil
        try XCTSkipUnless(gone == nil, "the driver is still held elsewhere on this run")
        let handle = FakeTaskHandle()
        scheduler.submissions.first?.launched(handle)
        XCTAssertEqual(handle.completions, [false], "a failed job's task is not completed as a success")
    }

    // MARK: - Unsure round 2 #B17: the Photos figure used without a freshness check once the card is read

    // Expected on current code: PASS (not a defect). When the card finishes, `seconds` switches to Photos'
    // figure (ImportSpeed.swift ~374); with copies waiting for Photos that figure was already the one shown
    // (photosHasWork, ~377), so it does not jump, and it matches what Photos has left.
    func testClaimB17_theTimeLeftDoesNotJumpWhenCardReadingEnds() {
        let t0 = Date(timeIntervalSinceReferenceDate: 10_000)
        let total: Int64 = 1_000_000_000
        var left = ImportStageTimeLeft()
        var before: TimeInterval?
        for tick in 0...220 {
            let t = Double(tick) / 2
            let card = min(total, Int64(t * 10_000_000))                 // 10 MB/s, done at 100 s
            let photos = Int64(Int(t / 10)) * 50_000_000                  // a 50 MB block every 10 s (5 MB/s)
            left.add(cardBytesDone: card, photosBytesDone: photos, bytesTotal: total, cardFinished: t >= 100,
                     at: t0.addingTimeInterval(t), photosHasWork: true)
            if tick == 199 { before = left.seconds }
            if t >= 100, let seconds = left.seconds {
                let trulyLeft = Double(total - photos) / 5_000_000
                XCTAssertGreaterThan(seconds, trulyLeft / 2.5, "at \(t) s: \(Int(seconds)) s shown, \(Int(trulyLeft)) s left")
                XCTAssertLessThan(seconds, trulyLeft * 2.5, "at \(t) s: \(Int(seconds)) s shown, \(Int(trulyLeft)) s left")
                if let before { XCTAssertLessThan(abs(seconds - before), 60, "no jump when card reading ends") }
            }
        }
    }

    // MARK: - Unsure round 2 #B24: retry pauses counted as card-reading time

    // Expected on current code: FAIL (real, summary/log only). The read's time is measured from before
    // readingWithRetry (ImportEngine.swift ~1418, 1445), which includes its retry pauses (~1638-1641).
    func testClaimB24_retryPausesAreNotCountedAsCardReadingTime() async throws {
        let source = makeSource(["A.JPG"])
        let id = source.items[0].id
        source.supportsReadRetry = true
        source.errorsByID[id] = ImportSourceError.sizeMismatch(expected: 1, actual: 0)
        var reads = 0
        source.beforeCopy = { _ in
            reads += 1
            if reads == 2 { source.errorsByID = [:] }  // the second try works
        }
        let engine = makeEngine(source, FakeDestination())
        engine.readRetry = ImportReadRetryPolicy(retryDelays: [0.4], unreachableGrace: 0, pollInterval: 0, maxReturns: 5)
        engine.readSleep = { seconds in
            guard seconds > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (summary, _) = await engine.run(state: begun, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(source.copyCount[id], 2)
        let cardSeconds = summary.timings.cardSeconds
        XCTExpectFailure("Outside review B24 is real (summary only): retry pauses count as card-reading time. Left for the import owner (FINDINGS.md).") {
            XCTAssertLessThan(cardSeconds, 0.3, "the 0.4 s pause is not reading: \(cardSeconds)")
        }
    }
}
