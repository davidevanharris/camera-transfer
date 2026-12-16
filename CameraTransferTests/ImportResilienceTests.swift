import XCTest
@testable import CameraTransfer

// One failed read is not a gone card: the retry policy, the disconnect verdict, the automatic resume
// decision and the "What happened" wording. Synthetic names and numbers only.

final class ImportReadRetryPolicyTests: XCTestCase {
    func testStandardPolicyRetriesThreeTimesOverAboutTenSeconds() {
        let policy = ImportReadRetryPolicy.standard
        XCTAssertEqual(policy.decide(failures: 1), .retry(after: 2))
        XCTAssertEqual(policy.decide(failures: 2), .retry(after: 3))
        XCTAssertEqual(policy.decide(failures: 3), .retry(after: 5))
        XCTAssertEqual(policy.decide(failures: 4), .giveUp)
        XCTAssertEqual(policy.decide(failures: 0), .giveUp)
        XCTAssertEqual(policy.retryDelays.reduce(0, +), 10, accuracy: 0.001)
        XCTAssertEqual(policy.unreachableGrace, 15, accuracy: 0.001)
    }

    func testTheRootIsDisconnectedOnlyAfterTheWholeGracePeriod() {
        let policy = ImportReadRetryPolicy.standard
        XCTAssertEqual(policy.rootDecision(unreachableFor: 0), .keepWaiting)
        XCTAssertEqual(policy.rootDecision(unreachableFor: 14.9), .keepWaiting)
        XCTAssertEqual(policy.rootDecision(unreachableFor: 15), .disconnected)
        XCTAssertEqual(policy.rootDecision(unreachableFor: 60), .disconnected)
    }

    func testWhichErrorsAreRetried() {
        func posix(_ code: Int32) -> Error { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        XCTAssertTrue(ImportReadRetryPolicy.isRetryable(posix(EIO)))
        XCTAssertTrue(ImportReadRetryPolicy.isRetryable(posix(ENOENT)))
        XCTAssertTrue(ImportReadRetryPolicy.isRetryable(posix(ETIMEDOUT)))
        XCTAssertTrue(ImportReadRetryPolicy.isRetryable(posix(ENXIO)))
        XCTAssertTrue(ImportReadRetryPolicy.isRetryable(ImportSourceError.notAvailable("Card")))
        XCTAssertTrue(ImportReadRetryPolicy.isRetryable(ImportSourceError.sizeMismatch(expected: 2, actual: 1)))
        XCTAssertTrue(ImportReadRetryPolicy.isRetryable(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)))
        // Never: a stop that was asked for, a full device, Photos, a verification result, an unlisted item.
        XCTAssertFalse(ImportReadRetryPolicy.isRetryable(CancellationError()))
        XCTAssertFalse(ImportReadRetryPolicy.isRetryable(posix(ENOSPC)))
        XCTAssertFalse(ImportReadRetryPolicy.isRetryable(posix(ECANCELED)))
        XCTAssertFalse(ImportReadRetryPolicy.isRetryable(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)))
        XCTAssertFalse(ImportReadRetryPolicy.isRetryable(ImportVerificationError.checksumMismatch("A.JPG")))
        XCTAssertFalse(ImportReadRetryPolicy.isRetryable(ImportSourceError.unknownItem("A.JPG")))
        XCTAssertFalse(ImportReadRetryPolicy.isRetryable(PhotoExportError.accessDenied))
        XCTAssertFalse(ImportReadRetryPolicy.isRetryable(ImportDeliveryError.noAsset))
    }

    func testAFileThatKeepsFailingWithTheCardThereIsAFailedFileNotADisconnect() {
        let file = "DCIM/100TEST/IMG_0001.JPG"
        XCTAssertEqual(ImportReadRetryPolicy.finalCause(.sourceDisconnected, rootReachable: true, file: file), .readError(file: file))
        XCTAssertEqual(ImportReadRetryPolicy.finalCause(.sourceDisconnected, rootReachable: false, file: file), .sourceDisconnected)
        XCTAssertEqual(ImportReadRetryPolicy.finalCause(.sourceDisconnected, rootReachable: nil, file: file), .sourceDisconnected)
        XCTAssertEqual(ImportReadRetryPolicy.finalCause(.folderAccessLost, rootReachable: true, file: file), .folderAccessLost)
        XCTAssertEqual(ImportReadRetryPolicy.finalCause(.readError(file: file), rootReachable: true, file: file), .readError(file: file))
    }
}

final class ImportStopDiagnosticsTests: XCTestCase {
    func testTheLineHasEveryKnownFact() {
        let facts = ImportStopDiagnostics(lastFile: "DCIM/100TEST/IMG_0042.ARW", errorDomain: NSPOSIXErrorDomain, errorCode: 5,
                                          secondsSinceLastRead: 12, appInForeground: true, screenLocked: false,
                                          sourceReachable: false, readAttempts: 4)
        let line = facts.line
        XCTAssertTrue(line.hasPrefix("What happened: The card stopped answering while the app was reading IMG_0042.ARW."), line)
        XCTAssertTrue(line.contains("The app was in front and the phone was unlocked."), line)
        // The plain sentences come before the technical detail.
        let plainEnd = line.range(of: "Technical detail: ")
        XCTAssertNotNil(plainEnd)
        XCTAssertTrue(line.contains("last file DCIM/100TEST/IMG_0042.ARW"))
        XCTAssertTrue(line.contains("error NSPOSIXErrorDomain 5"))
        XCTAssertTrue(line.contains("read tried 4 times"))
        XCTAssertTrue(line.contains("12 seconds since a read last worked"))
        XCTAssertTrue(line.contains("card folder not reachable"))
        XCTAssertTrue(line.hasSuffix("."))
        if let plainEnd {
            XCTAssertFalse(line[..<plainEnd.lowerBound].contains("NSPOSIXErrorDomain"), "no error code in the plain part")
        }
    }

    func testAReadErrorWithTheFolderStillThereSaysTheAppCouldNotReadTheFile() {
        let facts = ImportStopDiagnostics(lastFile: "A/B.JPG", errorDomain: "TestDomain", errorCode: 3, secondsSinceLastRead: 2,
                                          appInForeground: nil, screenLocked: nil, sourceReachable: true, readAttempts: 1)
        XCTAssertTrue(facts.line.contains("The app could not read B.JPG from the card."), facts.line)
        XCTAssertTrue(facts.line.contains("card folder still reachable"))
        XCTAssertFalse(facts.line.contains("tried"))
    }

    func testUnknownFactsAreLeftOutAndTheOppositesAreWorded() {
        let facts = ImportStopDiagnostics(lastFile: nil, errorDomain: nil, errorCode: nil, secondsSinceLastRead: nil,
                                          appInForeground: false, screenLocked: true, sourceReachable: true, readAttempts: 1)
        let line = facts.line
        XCTAssertFalse(line.contains("last file"))
        XCTAssertTrue(line.contains("The import stopped without a read error."), line)
        XCTAssertTrue(line.contains("no read error reported"))
        XCTAssertTrue(line.contains("no read had worked yet"))
        XCTAssertFalse(line.contains("tried"))
        XCTAssertTrue(line.contains("The app was not in front and the phone was locked."), line)
        XCTAssertTrue(line.contains("card folder still reachable"))
        let empty = ImportStopDiagnostics(lastFile: nil, errorDomain: nil, errorCode: nil, secondsSinceLastRead: nil,
                                          appInForeground: nil, screenLocked: nil, sourceReachable: nil, readAttempts: nil)
        XCTAssertFalse(empty.line.contains("in front"))
        XCTAssertFalse(empty.line.contains("locked"))
        XCTAssertFalse(empty.line.contains("reachable"))
    }

    func testOneSecondIsSingular() {
        var facts = ImportStopDiagnostics(lastFile: nil, errorDomain: nil, errorCode: nil, secondsSinceLastRead: 1,
                                          appInForeground: nil, screenLocked: nil, sourceReachable: nil, readAttempts: nil)
        XCTAssertTrue(facts.line.contains("1 second since"))
        facts.secondsSinceLastRead = 0
        XCTAssertTrue(facts.line.contains("0 seconds since"))
    }

    func testMakeComputesSecondsSinceTheLastReadAndNeverGoesNegative() {
        let now = Date(timeIntervalSince1970: 1_700_000_100)
        let detail = ImportErrorDetail(domain: "TestDomain", code: 7, description: "x")
        let facts = ImportStopDiagnostics.make(lastFile: "A.JPG", error: detail, readAttempts: 2,
                                               lastRead: now.addingTimeInterval(-30), now: now,
                                               app: ImportAppFacts(inForeground: false, screenLocked: true), sourceReachable: true)
        XCTAssertEqual(facts.secondsSinceLastRead, 30)
        XCTAssertEqual(facts.errorDomain, "TestDomain")
        XCTAssertEqual(facts.errorCode, 7)
        XCTAssertEqual(facts.appInForeground, false)
        XCTAssertEqual(facts.screenLocked, true)
        let future = ImportStopDiagnostics.make(lastFile: nil, error: nil, readAttempts: nil, lastRead: now.addingTimeInterval(5),
                                                now: now, app: ImportAppFacts(), sourceReachable: nil)
        XCTAssertEqual(future.secondsSinceLastRead, 0)
        XCTAssertNil(future.appInForeground)
    }

    func testTheHistoryReportCarriesTheLine() {
        var entry = ImportHistoryEntry(id: "s", sourceName: "CARD", startedAt: Date(), endedAt: Date(), outcome: .stopped,
                                       destination: "Photos library", imported: 3, alreadyImported: 0, notImported: 0,
                                       remaining: 2, cause: .sourceDisconnected, problems: [])
        XCTAssertFalse(entry.reportText().contains("What happened"))
        entry.whatHappened = "What happened: The card stopped answering while the app was reading A.JPG."
        XCTAssertTrue(entry.reportText().contains("What happened: The card stopped answering while the app was reading A.JPG."))
        let data = try? JSONEncoder().encode(entry)
        let back = data.flatMap { try? JSONDecoder().decode(ImportHistoryEntry.self, from: $0) }
        XCTAssertEqual(back?.whatHappened, entry.whatHappened)
    }
}

final class ImportAutoResumeDecisionTests: XCTestCase {
    private func input(_ change: (inout ImportAutoResumeDecision.Input) -> Void = { _ in }) -> ImportAutoResumeDecision.Input {
        var value = ImportAutoResumeDecision.Input(
            appActive: true, isImporting: false, isScanning: false, resumeAlreadyWaiting: false, markedByPerson: false,
            sessionHasWorkLeft: true, stopReason: .sourceDisconnected, sourceListed: true, sourceReachable: true,
            sameVolume: true, autoResumesSoFar: 0, secondsSinceLastAutoResume: nil)
        change(&value)
        return value
    }

    func testTheSameSourceBackInFrontResumesByItself() {
        XCTAssertEqual(ImportAutoResumeDecision.decide(input()), .reopenAndResume)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.stopReason = .systemPaused }), .reopenAndResume)
    }

    func testNeverBesideARunAListingOrAWaitingResume() {
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.isImporting = true }), .none, "never two runs of one session")
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.isScanning = true }), .none)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.resumeAlreadyWaiting = true }), .none)
    }

    func testNeverAgainstThePersonsChoiceOrInTheBackground() {
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.markedByPerson = true }), .none)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.appActive = false }), .none)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.sessionHasWorkLeft = false }), .none)
    }

    func testOnlyForStopsThatCarryOnByThemselves() {
        for reason in [ImportStopReason.userStopped, .storageFull, .photosAccess, .folderAccess, .appEnded, .interrupted] {
            XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.stopReason = reason }), .none, "\(reason)")
        }
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.stopReason = nil }), .none)
    }

    func testNeedsTheSameSourceToBeThereAndReachable() {
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.sourceListed = false }), .none)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.sourceReachable = false }), .none)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.sameVolume = false }), .none, "another card at the same place")
    }

    func testVolumeIdentitiesDifferOnlyWhenBothAreKnown() {
        XCTAssertTrue(ImportAutoResumeDecision.sameVolume(recorded: "a", now: "a"))
        XCTAssertFalse(ImportAutoResumeDecision.sameVolume(recorded: "a", now: "b"))
        XCTAssertTrue(ImportAutoResumeDecision.sameVolume(recorded: nil, now: "b"))
        XCTAssertTrue(ImportAutoResumeDecision.sameVolume(recorded: "a", now: nil))
    }

    func testItNeverLoopsAndLeavesPausesBetweenTries() {
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.autoResumesSoFar = ImportAutoResumeDecision.maxAutoResumes - 1 }),
                       .reopenAndResume)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.autoResumesSoFar = ImportAutoResumeDecision.maxAutoResumes }), .none)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.secondsSinceLastAutoResume = 3 }), .none)
        XCTAssertEqual(ImportAutoResumeDecision.decide(input { $0.secondsSinceLastAutoResume = 20 }), .reopenAndResume)
    }

    func testBothStopReasonsThatNeedTheSourceBackResumeWhenItReturns() {
        XCTAssertTrue(ImportStopReason.sourceDisconnected.resumesWhenSourceReturns)
        XCTAssertTrue(ImportStopReason.systemPaused.resumesWhenSourceReturns)
        XCTAssertFalse(ImportStopReason.userStopped.resumesWhenSourceReturns)
    }
}

/// A counter the engine's sleep closure can bump (the closure is Sendable).
private final class SleepCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func hit() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

final class ImportReadRetryEngineTests: XCTestCase {
    private var directory: URL!
    private let b = "DCIM/100/B.JPG"

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("resilience-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource(retrying: Bool) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in ["A.JPG", "B.JPG", "C.JPG"].enumerated() {
            let data = Data(repeating: UInt8(index), count: 100 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                  size: Int64(data.count), captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            files[item.id] = data
        }
        let source = InMemoryImportSource(items: items, files: files)
        source.supportsReadRetry = retrying
        return source
    }

    private func makeEngine(_ source: ImportSource, policy: ImportReadRetryPolicy = .immediate) -> (ImportEngine, ImportLog) {
        let log = ImportLog(fileURL: directory.appendingPathComponent("log.txt"))
        let engine = ImportEngine(source: source, destination: FakeDestination(),
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: log, stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        engine.readRetry = policy
        engine.readSleep = { _ in }
        engine.appFacts = { ImportAppFacts(inForeground: true, screenLocked: false) }
        return (engine, log)
    }

    private func run(_ engine: ImportEngine, _ source: InMemoryImportSource) async throws -> (ImportRunSummary, ImportSessionState) {
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        return await engine.run(state: state, units: units, isCancelled: { false }, onProgress: { _, _ in })
    }

    func testOneTransientReadErrorDoesNotEndTheImport() async throws {
        let b = self.b
        let source = makeSource(retrying: true)
        var tries = 0
        source.beforeCopy = { [unowned source] item in
            guard item.id == b else { return }
            tries += 1
            source.errorsByID[b] = tries <= 2 ? NSError(domain: NSPOSIXErrorDomain, code: Int(EIO)) : nil
        }
        let (engine, _) = makeEngine(source)
        let (summary, state) = try await run(engine, source)
        XCTAssertEqual(summary.imported, 3)
        XCTAssertTrue(summary.failed.isEmpty)
        XCTAssertTrue(summary.leftByDisconnect.isEmpty)
        XCTAssertNil(summary.stopCause)
        XCTAssertNil(summary.stopDiagnostics)
        XCTAssertEqual(source.copyCount[b], 3)
        XCTAssertTrue(state.isComplete)
    }

    func testAFileThatKeepsFailingIsRecordedAsFailedAndTheNextOneIsRead() async throws {
        let source = makeSource(retrying: true)
        // ENXIO alone would be called "disconnected"; the card is still reachable, so it is one bad file.
        source.errorsByID[b] = NSError(domain: NSPOSIXErrorDomain, code: Int(ENXIO))
        let (engine, _) = makeEngine(source)
        let (summary, _) = try await run(engine, source)
        XCTAssertEqual(summary.imported, 2)
        XCTAssertEqual(source.copyCount[b], 4, "the first read and three retries")
        XCTAssertEqual(summary.failed.map(\.cause), [.readError(file: b)])
        XCTAssertTrue(summary.leftByDisconnect.isEmpty)
        XCTAssertNil(summary.stopCause)
        XCTAssertNil(summary.stopReason)
    }

    func testACardOutOfReachForTheWholeGraceIsDisconnectedAtOnceWithTheFacts() async throws {
        let b = self.b
        let source = makeSource(retrying: true)
        source.failingIDs = [b]
        source.beforeCopy = { [unowned source] item in if item.id == b { source.isReachable = false } }
        let (engine, log) = makeEngine(source)
        let (summary, state) = try await run(engine, source)
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(summary.stopCause, .sourceDisconnected)
        XCTAssertEqual(summary.stopReason, .sourceDisconnected)
        XCTAssertEqual(summary.leftByDisconnect.count, 1, "no point trying the next file of a card that is gone")
        XCTAssertEqual(state.remaining(includingFailed: false).count, 2, "left to do, not failed")
        XCTAssertTrue(summary.failed.isEmpty)
        let facts = try XCTUnwrap(summary.stopDiagnostics)
        XCTAssertEqual(facts.lastFile, b)
        XCTAssertEqual(facts.sourceReachable, false)
        XCTAssertEqual(facts.appInForeground, true)
        XCTAssertEqual(facts.screenLocked, false)
        XCTAssertNotNil(facts.secondsSinceLastRead, "the first file was read")
        let logged = log.lines().joined(separator: "\n")
        XCTAssertTrue(logged.contains("What happened: The card stopped answering while the app was reading"), logged)
        XCTAssertTrue(logged.contains("last file \(b)"), logged)
    }

    func testACardThatComesBackWithinTheGraceCarriesOn() async throws {
        let b = self.b
        let source = makeSource(retrying: true)
        var first = true
        source.beforeCopy = { [unowned source] item in
            guard item.id == b, first else { return }
            first = false
            source.isReachable = false
            source.failingIDs = [b]
        }
        let (engine, _) = makeEngine(source, policy: ImportReadRetryPolicy(retryDelays: [0, 0, 0], unreachableGrace: 15,
                                                                           pollInterval: 1, maxReturns: 5))
        let counter = SleepCounter()
        engine.readSleep = { [unowned source] _ in
            if counter.hit() == 2 {
                source.isReachable = true
                source.failingIDs = []
            }
        }
        let (summary, state) = try await run(engine, source)
        XCTAssertEqual(summary.imported, 3)
        XCTAssertNil(summary.stopCause)
        XCTAssertTrue(summary.leftByDisconnect.isEmpty)
        XCTAssertTrue(state.isComplete)
        XCTAssertEqual(counter.value, 2, "it looked at the card twice, not for 15 seconds")
    }

    func testASourceThatCannotCheckItsRootKeepsTheOldBehaviour() async throws {
        let source = makeSource(retrying: false)
        source.failingIDs = [b]
        let (engine, _) = makeEngine(source)
        let (summary, _) = try await run(engine, source)
        XCTAssertEqual(source.copyCount[b], 1, "no retry")
        XCTAssertEqual(summary.leftByDisconnect.count, 1)
        XCTAssertEqual(summary.imported, 2, "the next file is still tried (the old three-in-a-row rule)")
    }

    func testAStopYouAskedForIsNeverRetried() async throws {
        let source = makeSource(retrying: true)
        source.errorsByID[b] = NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        let (engine, _) = makeEngine(source)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        let stop = StopSwitch()
        source.beforeCopy = { item in if item.id == "DCIM/100/B.JPG" { stop.set() } }
        let (summary, final) = await engine.run(state: state, units: units, isCancelled: { stop.isSet }, onProgress: { _, _ in })
        XCTAssertLessThanOrEqual(source.copyCount[b] ?? 0, 1)
        XCTAssertTrue(summary.failed.isEmpty)
        XCTAssertFalse(final.isComplete)
    }
}

private final class StopSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.lock(); flag = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
