import XCTest
@testable import CameraTransfer

/// The app's state as a test drives it (read from the engine's Sendable closures).
private final class AppState: @unchecked Sendable {
    private let lock = NSLock()
    private var facts = ImportAppFacts(inForeground: true, screenLocked: false)
    private(set) var sleeps = 0
    /// Called on every engine sleep with the count so far (a test brings the app back there).
    var onSleep: ((Int, AppState) -> Void)?

    var current: ImportAppFacts {
        lock.lock(); defer { lock.unlock() }
        return facts
    }

    func set(_ change: (inout ImportAppFacts) -> Void) {
        lock.lock(); change(&facts); lock.unlock()
    }

    func slept() {
        lock.lock(); sleeps += 1; let count = sleeps; lock.unlock()
        onSleep?(count, self)
    }
}

// MARK: - Pure rules

final class ImportAwayPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testAwayMeansNotInFrontOrLocked() {
        XCTAssertFalse(ImportAwayPolicy.isAway(ImportAppFacts(inForeground: true, screenLocked: false)))
        XCTAssertTrue(ImportAwayPolicy.isAway(ImportAppFacts(inForeground: false, screenLocked: false)))
        XCTAssertTrue(ImportAwayPolicy.isAway(ImportAppFacts(inForeground: true, screenLocked: true)))
        XCTAssertFalse(ImportAwayPolicy.isAway(ImportAppFacts()), "unknown is not away")
    }

    func testSourceTroubleWhileAwayHoldsCardReading() {
        let away = ImportAppFacts(inForeground: false, screenLocked: true)
        for cause in [ImportFailureCause.sourceDisconnected, .folderAccessLost, .suspended] {
            XCTAssertTrue(ImportAwayPolicy.holdsCardRead(cause, unknownItem: false, facts: away, now: now), "\(cause)")
        }
        XCTAssertTrue(ImportAwayPolicy.holdsCardRead(.readError(file: "A"), unknownItem: true, facts: away, now: now),
                      "a listing made again while away can lack the file for a moment")
    }

    func testABadFileIsNeverHeld() {
        let away = ImportAppFacts(inForeground: false, screenLocked: true)
        XCTAssertFalse(ImportAwayPolicy.holdsCardRead(.readError(file: "A"), unknownItem: false, facts: away, now: now))
        XCTAssertFalse(ImportAwayPolicy.holdsCardRead(.storageFull(needed: nil, free: nil), unknownItem: false, facts: away, now: now))
        XCTAssertFalse(ImportAwayPolicy.holdsCardRead(.photosPermission, unknownItem: false, facts: away, now: now))
    }

    func testInFrontOnlyTheGraceAfterReturningHolds() {
        var facts = ImportAppFacts(inForeground: true, screenLocked: false)
        XCTAssertFalse(ImportAwayPolicy.holdsCardRead(.sourceDisconnected, unknownItem: false, facts: facts, now: now),
                       "never left: a disconnect in front is a disconnect")
        facts.returnedAt = now.addingTimeInterval(-5)
        XCTAssertTrue(ImportAwayPolicy.holdsCardRead(.sourceDisconnected, unknownItem: false, facts: facts, now: now))
        facts.returnedAt = now.addingTimeInterval(-(ImportAwayPolicy.returnGrace + 1))
        XCTAssertFalse(ImportAwayPolicy.holdsCardRead(.sourceDisconnected, unknownItem: false, facts: facts, now: now),
                       "after the grace the card really is gone")
    }

    func testPhotosChangesWaitOnlyWhileLocked() {
        let locked = ImportAppFacts(inForeground: false, screenLocked: true)
        let unlocked = ImportAppFacts(inForeground: false, screenLocked: false)
        XCTAssertTrue(ImportAwayPolicy.holdsDelivery(.photosBusy, facts: locked))
        XCTAssertTrue(ImportAwayPolicy.holdsDelivery(.unknown(ImportErrorDetail(domain: "d", code: 1, description: "x")), facts: locked))
        XCTAssertFalse(ImportAwayPolicy.holdsDelivery(.photosBusy, facts: unlocked))
        XCTAssertFalse(ImportAwayPolicy.holdsDelivery(.photosUnsupported, facts: locked), "a real refusal still counts")
        XCTAssertFalse(ImportAwayPolicy.holdsDelivery(.storageFull(needed: nil, free: nil), facts: locked))
        XCTAssertTrue(ImportAwayPolicy.deliveryMayTryAgain(unlocked))
        XCTAssertFalse(ImportAwayPolicy.deliveryMayTryAgain(locked))
    }

    func testWaitDecision() {
        XCTAssertEqual(ImportAwayPolicy.waitDecision(ImportAppFacts(inForeground: false, screenLocked: false)), .keepWaiting)
        XCTAssertEqual(ImportAwayPolicy.waitDecision(ImportAppFacts(inForeground: true, screenLocked: false)),
                       .tryAgain(after: ImportAwayPolicy.retryPause))
    }

    func testReturnPlanWaitsForACameraBeforeAddingOnlyTheCopies() {
        XCTAssertEqual(ImportReturnPlan.decide(sourcePresent: true, sourceComesBack: true, waited: 0, hasCopiedToAdd: true),
                       .resumeFromSource)
        XCTAssertEqual(ImportReturnPlan.decide(sourcePresent: false, sourceComesBack: true, waited: 0, hasCopiedToAdd: true),
                       .waitForSource)
        XCTAssertEqual(ImportReturnPlan.decide(sourcePresent: false, sourceComesBack: true, waited: ImportReturnPlan.sourceWait,
                                               hasCopiedToAdd: true), .addCopiedOnly)
        XCTAssertEqual(ImportReturnPlan.decide(sourcePresent: false, sourceComesBack: false, waited: 0, hasCopiedToAdd: true),
                       .addCopiedOnly, "a picked folder does not come back by itself: add what is here")
        XCTAssertEqual(ImportReturnPlan.decide(sourcePresent: false, sourceComesBack: false, waited: 0, hasCopiedToAdd: false),
                       .nothing)
    }
}

// MARK: - The engine

/// Photos refuses changes while `locked` is set (as a locked library may).
private final class LockableDestination: ImportDestination, @unchecked Sendable {
    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    let state: AppState
    var delivered: [String] = []
    var refusals = 0

    init(state: AppState) { self.state = state }

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        if state.current.screenLocked == true {
            refusals += 1
            throw NSError(domain: ImportFailureClassifier.photosDomain, code: -1)
        }
        delivered.append(unit.id)
        return ImportReceipt(assetIdentifier: "asset-\(delivered.count)", files: [])
    }
}

final class ImportAwayEngineTests: XCTestCase {
    private var directory: URL!
    private let b = "DCIM/100/B.JPG"

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("away-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeSource(_ count: Int = 3) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for index in 0..<count {
            let name = String(UnicodeScalar(UInt8(65 + index))) + ".JPG"
            let data = Data(repeating: UInt8(index), count: 100 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name, kind: .photo,
                                  size: Int64(data.count), captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            files[item.id] = data
        }
        let source = InMemoryImportSource(items: items, files: files)
        // Like a camera on a cable: no root to look at, iOS closes its session while the app is away.
        source.needsListingAfterSuspension = true
        return source
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination, app: AppState) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        engine.readRetry = .immediate
        engine.readSleep = { _ in app.slept() }
        engine.appFacts = { app.current }
        return engine
    }

    func testCardReadingWaitsWhileTheAppIsAwayAndCarriesOnWhenItIsBack() async throws {
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            // A fresh journal and ledger per method.
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let b = self.b
            let source = makeSource()
            let app = AppState()
            // The app leaves while B is read: the camera's session is gone until the app is back.
            source.beforeCopy = { [unowned source] item in
                if item.id == b, (source.copyCount[b] ?? 0) == 0 {
                    app.set { $0.inForeground = false }
                    source.failingIDs = [b]
                }
            }
            app.onSleep = { count, state in
                if count == 5 {
                    state.set { $0.inForeground = true; $0.returnedAt = Date() }
                    source.failingIDs = []
                }
            }
            let destination = FakeDestination()
            let engine = makeEngine(source, destination, app: app)
            let units = ImportPlanner.units(for: source.items, options: ImportOptions())
            let state = try engine.begin(units: units, options: ImportOptions())
            let (summary, final) = await engine.run(state: state, units: units, mode: mode,
                                                    isCancelled: { false }, onProgress: { _, _ in })
            XCTAssertEqual(summary.imported, 3, "\(mode)")
            XCTAssertTrue(summary.failed.isEmpty, "\(mode)")
            XCTAssertTrue(summary.leftByDisconnect.isEmpty, "\(mode): never counted as a disconnect")
            XCTAssertNil(summary.stopReason, "\(mode)")
            XCTAssertTrue(summary.cardFinished, "\(mode): card reading did not end early")
            XCTAssertTrue(final.isComplete, "\(mode)")
            XCTAssertEqual(source.copyCount[b], 2, "\(mode): read again once the app was back")
            XCTAssertGreaterThanOrEqual(app.sleeps, 5, "\(mode)")
        }
    }

    func testAStopWhileWaitingLeavesThePhotosToDoNotFailedOrOnlyOnTheCard() async throws {
        let b = self.b
        let source = makeSource()
        let app = AppState()
        source.beforeCopy = { [unowned source] item in
            if item.id == b {
                app.set { $0.inForeground = false; $0.screenLocked = true }
                source.failingIDs = [b]
            }
        }
        let flag = ImportCancelFlag()
        // iOS ends the background time while card reading waits: a clean pause. It ends once A is in
        // Photos: the Photos stage runs beside the card stage, and under load it could still be before
        // A's change when the third wait came (the test then saw 0 imported: a correct pause, too early).
        let aAdded = LockFlagBox()
        // (200,000 waits: a safety valve, so the test never spins for ever.)
        app.onSleep = { count, _ in if count >= 3, aAdded.isSet || count > 200_000 { flag.stop(.system) } }
        let engine = makeEngine(source, FakeDestination(), app: app)
        engine.readSleep = { _ in
            app.slept()
            await Task.yield()  // the waits are instant here: let the Photos stage run meanwhile
        }
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        let (summary, final) = await engine.run(state: state, units: units, mode: .pipelined,
                                                isCancelled: { flag.isSet }, stopRequest: { flag.stopRequest },
                                                onProgress: { snapshot, _ in if snapshot.deliveredUnits >= 1 { aAdded.set() } })
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(summary.stopReason, .systemPaused, "paused, and resumed by itself later")
        XCTAssertTrue(summary.failed.isEmpty)
        XCTAssertTrue(summary.leftByDisconnect.isEmpty)
        XCTAssertEqual(final.remaining(includingFailed: false).count, 2, "B and C stay to do")
        if case .failed = final.status(of: units[1].id) { XCTFail("B must not be failed") }
        XCTAssertEqual(source.copyCount["DCIM/100/C.JPG"] ?? 0, 0, "C was never tried against a card that was away")
    }

    func testInFrontAWholeDisconnectStillEndsCardReadingAsBefore() async throws {
        let source = makeSource(4)
        source.failingIDs = Set(source.items.dropFirst().map(\.id))
        let app = AppState()
        let engine = makeEngine(source, FakeDestination(), app: app)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        let (summary, final) = await engine.run(state: state, units: units, isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.stopReason, .sourceDisconnected)
        XCTAssertEqual(summary.leftByDisconnect.count, 3)
        XCTAssertEqual(final.remaining(includingFailed: false).count, 3)
        XCTAssertEqual(app.sleeps, 0, "no waiting in front")
    }

    func testPhotosRefusingWhileLockedIsNotAFailedPhoto() async throws {
        let source = makeSource()
        let app = AppState()
        app.set { $0.inForeground = false; $0.screenLocked = true }
        app.onSleep = { count, state in if count == 4 { state.set { $0.screenLocked = false } } }
        let destination = LockableDestination(state: app)
        let engine = makeEngine(source, destination, app: app)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        let (summary, final) = await engine.run(state: state, units: units, mode: .pipelined,
                                                isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertGreaterThan(destination.refusals, 0)
        XCTAssertTrue(summary.failed.isEmpty, "\(summary.failed)")
        XCTAssertEqual(summary.imported, 3)
        XCTAssertEqual(Set(destination.delivered).count, 3)
        XCTAssertEqual(destination.delivered.count, 3, "each added once")
        XCTAssertTrue(final.isComplete)
    }

    func testAddingOnlyTheCopiesWithPhotosStillOnTheCardWaitsForTheCardInsteadOfNotFound() async throws {
        let source = makeSource(2)
        let app = AppState()
        let engine = makeEngine(source, FakeDestination(), app: app)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let state = try engine.begin(units: units, options: ImportOptions())
        let cardless = makeEngine(StagedOnlyImportSource(id: source.id, displayName: source.displayName), FakeDestination(), app: app)
        let (summary, final) = await cardless.run(state: state, units: units, stagedOnly: true, unlistedStayOnCard: true,
                                                  isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.leftOnCard, 2)
        XCTAssertEqual(summary.stopReason, .sourceDisconnected, "waits for the card, and continues by itself when it is back")
        XCTAssertTrue(try XCTUnwrap(summary.stopReason).resumesWhenSourceReturns)
        XCTAssertEqual(final.remaining(includingFailed: false).count, 2)
        // The screen: "Reconnect", never "not found on the card" (the card was not read at all).
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 2
        input.pauseCause = ImportStatusWording.pauseCause(summary.stopReason)
        XCTAssertEqual(input.pauseCause, .disconnected)
    }
}

// MARK: - Screen words and the continued task

@MainActor
final class ImportAwayWordingTests: XCTestCase {
    func testKeepsGoingOnlyWhileATaskIsHeldAndNotForACamera() {
        XCTAssertEqual(LeaveAppPolicy.mode(.cardImport, continuedTask: true), .keepsGoing)
        XCTAssertEqual(LeaveAppPolicy.mode(.cardImport, continuedTask: true, sourceMayPause: true), .mayPause)
        XCTAssertEqual(LeaveAppPolicy.mode(.cardImport, continuedTask: false, sourceMayPause: true), .pausesSoon)
        XCTAssertEqual(LeaveAppPolicy.line(.cardImport, mode: .mayPause),
                       "If you leave the app, the import may pause. It continues when you come back.")
        XCTAssertEqual(LeaveAppPolicy.line(.cardImport, mode: .pausesSoon),
                       "If you leave the app, the import pauses. It continues when you come back.")
    }

    func testOnlyALaunchedTaskCountsAsHeld() {
        var machine = BackgroundWorkMachine()
        XCTAssertFalse(machine.holdsTask)
        _ = machine.begin(title: "Importing", subtitle: "3 items")
        XCTAssertTrue(machine.isActive)
        XCTAssertFalse(machine.holdsTask, "asked for, not granted: the screen must not promise it")
        _ = machine.launched(attempt: 1, now: Date())
        XCTAssertTrue(machine.holdsTask)
        _ = machine.expired(attempt: 1, appIsActive: false, paused: ("P", "p"), continuing: ("C", "c"))
        XCTAssertFalse(machine.holdsTask)
        var refused = BackgroundWorkMachine()
        _ = refused.begin(title: "Importing", subtitle: "3 items")
        _ = refused.submissionFailed(attempt: 1, reason: "refused")
        XCTAssertFalse(refused.holdsTask)
    }

    func testBackgroundActivityPromisesOnlyAHeldTask() {
        let activity = ImportBackgroundActivity(work: BackgroundWork(kind: .importing, scheduler: nil))
        activity.beginTask = { _, _ in .invalid }
        activity.endTask = { _ in }
        activity.start(title: "Importing", subtitle: "3 items", totalBytes: 10)
        XCTAssertFalse(activity.keepsRunningInBackground, "no continued task on this system")
        activity.finish(success: true)
    }

    func testPausedWhileLockedSaysSo() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 10
        input.added = 4
        input.pauseCause = .iOS
        XCTAssertEqual(try XCTUnwrap(ImportStatusWording.block(input)).sentences.first, ImportPauseWording.background)
        input.pausedWhileLocked = true
        let first = try XCTUnwrap(ImportStatusWording.block(input)).sentences.first
        XCTAssertEqual(first, "The import paused while the phone was locked. It continues when you come back to the app.")
        XCTAssertFalse(first?.contains("\u{2014}") ?? true)
    }
}
