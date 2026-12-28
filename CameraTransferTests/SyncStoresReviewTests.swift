import XCTest
@testable import CameraTransfer

/// Review 1228, results sync and stores: a store that is there but cannot be read (a phone locked since it
/// started) is never written over, a damaged decisions file never sends clears, and a mark wins over a clear made
/// at the same moment. Synthetic data only.
final class SyncStoresReviewTests: XCTestCase {
    private var folder: URL!
    private var devices: [SimulatedDevice] = []

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-review-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        devices.forEach { $0.remove() }
        devices = []
        if let names = try? FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            for name in names { Self.setMode(0o755, folder.appendingPathComponent(name)) }
        }
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private static func setMode(_ mode: Int, _ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    // MARK: sync-stores-01

    func testAMarkWinsOverAClearWithTheSameTimeAndDevice() {
        let mark = ResultsDecisionEntry(decision: CullDecision.keep.rawValue, at: 1_800_000_000_000, by: "device-a")
        let clear = ResultsDecisionEntry(decision: CullDecision.undecided.rawValue, at: 1_800_000_000_000, by: "device-a")
        XCTAssertTrue(ResultsMerge.decisionWins(mark, over: clear))
        XCTAssertFalse(ResultsMerge.decisionWins(clear, over: mark))
        let reject = ResultsDecisionEntry(decision: CullDecision.reject.rawValue, at: 1_800_000_000_000, by: "device-a")
        XCTAssertTrue(ResultsMerge.decisionWins(reject, over: clear))
    }

    /// The decisions file of one device is damaged (set aside on the next launch): that device must not send its
    /// marks' times as clears, which took the marks back on every other device.
    func testADamagedDecisionsFileNeverSendsClearsToOtherDevices() throws {
        let phone = SimulatedDevice("phone")
        let pad = SimulatedDevice("pad")
        devices = [phone, pad]
        let shot = ResultsSamples.file(1)
        phone.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue)
        pad.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue)
        phone.mark(.keep, [shot])
        pad.receive(phone.export())
        XCTAssertEqual(pad.decisions.decision(for: shot), .keep)
        phone.decisions.flush()
        phone.ledger.flush()
        try Data("damaged".utf8).write(to: phone.decisions.fileURL)
        // The phone starts again with its damaged file.
        let reopened = CullDecisionStore(directory: phone.folder.appendingPathComponent("cull"))
        let ledger = ResultsDecisionLedger(directory: phone.folder.appendingPathComponent("sync"), device: "phone",
                                           now: { Date(timeIntervalSince1970: 1_800_000_100) })
        let engine = ResultsLocalEngine(device: "phone", decisions: reopened, cache: phone.cache, bestDays: phone.bestDays,
                                        sessions: phone.sessions, ledger: ledger, inbox: phone.inbox, photos: phone.photos,
                                        history: nil, calendar: .current, now: { Date(timeIntervalSince1970: 1_800_000_100) })
        XCTAssertFalse(reopened.loadedCleanly)
        pad.receive(engine.exportNow(includeAnalyses: false))
        XCTAssertEqual(pad.decisions.decision(for: shot), .keep, "the other device keeps its mark")
    }

    // MARK: sync-stores-06

    func testAnInstallIDThatCannotBeReadIsNeverReplaced() throws {
        let url = folder.appendingPathComponent("install-id")
        let stored = ResultsInstallID.current(at: url)
        let original = try Data(contentsOf: url)
        Self.setMode(0o000, url)
        let found = ResultsInstallID.lookUp(at: url)
        Self.setMode(0o644, url)
        XCTAssertFalse(found.stored, "an ID for this moment only")
        XCTAssertEqual(try Data(contentsOf: url), original, "the stored ID is left as it was")
        XCTAssertEqual(ResultsInstallID.current(at: url), stored)
    }

    // MARK: sync-stores-05 (inbox) and -03

    func testAnInboxThatCannotBeReadIsNeverWrittenOver() throws {
        let inbox = ResultsInboxStore(directory: folder)
        var contents = ResultsInboxStore.Contents()
        contents.knownDevices = ["device-b"]
        inbox.save(contents)
        let original = try Data(contentsOf: inbox.fileURL)
        Self.setMode(0o000, inbox.fileURL)
        let locked = ResultsInboxStore(directory: folder)
        var merged = locked.load()
        merged.knownDevices.insert("device-c")
        locked.save(merged)
        Self.setMode(0o644, inbox.fileURL)
        XCTAssertEqual(try Data(contentsOf: inbox.fileURL), original)
        XCTAssertEqual(ResultsInboxStore(directory: folder).load().knownDevices, ["device-b"])
    }

    // MARK: import-engine-10

    func testAnImportLedgerThatCannotBeReadIsReadAgainLater() throws {
        let url = folder.appendingPathComponent("ledger.jsonl")
        let first = ImportLedger(fileURL: url)
        let identity = ContentIdentity(filename: "SAMPLE_0001.JPG", size: 4_000_001,
                                       captureDate: Date(timeIntervalSince1970: 1_790_000_001), path: nil, modified: nil)
        try first.append([ImportLedger.Entry(identity: identity, importedAt: Date(timeIntervalSince1970: 1_790_000_100),
                                             destination: .photos, assetIdentifier: "ASSET-1/L0/001")])
        Self.setMode(0o000, url)
        let locked = ImportLedger(fileURL: url)
        XCTAssertTrue(locked.entries().isEmpty, "nothing can be read yet")
        Self.setMode(0o644, url)
        XCTAssertEqual(locked.entries().count, 1, "read again once it can be, not kept empty for the launch")
    }

    // MARK: sync-stores-04

    func testALibraryAnalysisStoreThatCannotBeOpenedIsNotSetAside() throws {
        let directory = folder.appendingPathComponent("analysis")
        // The store opens at its first use (not while the app launches): a save makes the file.
        LibraryAnalysisStore(directory: directory).save(LARecord(stub: LAAssetStub(id: "a", modified: 1, created: 0)))
        let file = directory.appendingPathComponent(LibraryAnalysisStore.fileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        Self.setMode(0o000, file)
        let locked = LibraryAnalysisStore(directory: directory)
        // Looked at while the file cannot be read (reading `setAside` opens the store).
        XCTAssertTrue(locked.setAside.isEmpty, "a store that cannot be opened now is left where it is")
        Self.setMode(0o644, file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(LibraryAnalysisStore(directory: directory).setAside.isEmpty)
    }

    func testADamagedLibraryAnalysisStoreIsStillSetAside() throws {
        let directory = folder.appendingPathComponent("analysis-damaged")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: 8192).write(to: directory.appendingPathComponent(LibraryAnalysisStore.fileName))
        XCTAssertFalse(LibraryAnalysisStore(directory: directory).setAside.isEmpty)
    }

    // MARK: sync-stores-12

    func testBestDaysFromANewerVersionAreNeverWrittenOver() throws {
        let directory = folder.appendingPathComponent("best")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let newer = Data(#"{"version":99,"records":[],"queue":{"entries":[]},"future":true}"#.utf8)
        let url = directory.appendingPathComponent("days.json")
        try newer.write(to: url)
        let store = BestDayStore(directory: directory)
        XCTAssertFalse(store.saveQueue(BestDayQueue()))
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testBestDaysThatCannotBeReadAreNeverWrittenOver() throws {
        let directory = folder.appendingPathComponent("best-locked")
        let store = BestDayStore(directory: directory)
        XCTAssertTrue(store.saveQueue(BestDayQueue()))
        let original = try Data(contentsOf: store.fileURL)
        Self.setMode(0o000, store.fileURL)
        XCTAssertFalse(BestDayStore(directory: directory).saveQueue(BestDayQueue()))
        Self.setMode(0o644, store.fileURL)
        XCTAssertEqual(try Data(contentsOf: store.fileURL), original)
    }

    func testTheCullListThatCannotBeReadIsNeverWrittenOver() throws {
        let directory = folder.appendingPathComponent("sessions")
        let store = CullSessionIndexStore(directory: directory)
        store.upsert(record("kept", photos: 10))
        let original = try Data(contentsOf: store.fileURL)
        Self.setMode(0o000, store.fileURL)
        let locked = CullSessionIndexStore(directory: directory)
        locked.upsert(record("new", photos: 5))
        Self.setMode(0o644, store.fileURL)
        XCTAssertEqual(try Data(contentsOf: store.fileURL), original)
        XCTAssertEqual(CullSessionIndexStore(directory: directory).records().map(\.id), ["kept"])
    }

    private func record(_ id: String, photos: Int) -> CullSessionRecord {
        CullSessionRecord(id: id, kind: .library, title: "T-\(id)", photoCount: photos, burstsToReview: 1,
                          analysisVersion: FrameAnalysis.currentVersion, lastOpened: Date(timeIntervalSince1970: 1_800_000_000))
    }

    // MARK: sync-stores-14

    func testTheCullJustRemovedIsNeverTheOneForgotten() {
        let store = CullSessionIndexStore(directory: folder.appendingPathComponent("removed"))
        let total = CullSessionIndexStore.removedCap + 40
        for index in 0..<total {
            store.upsert(record("cull-\(index)", photos: 3))
            store.remove(id: "cull-\(index)")
            XCTAssertNotNil(store.removedCount(id: "cull-\(index)"), "removal \(index) is remembered")
        }
    }

    // MARK: sync-stores-15

    func testUpToDateNamesTheDayWhenItIsNotToday() {
        let locale = Locale(identifier: "en_US")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let synced = Date(timeIntervalSince1970: 1_798_000_000)
        let sameDay = ResultsSyncWording.status(.upToDate(synced), locale: locale, now: synced.addingTimeInterval(60), calendar: calendar)
        let later = ResultsSyncWording.status(.upToDate(synced), locale: locale, now: synced.addingTimeInterval(3 * 86_400), calendar: calendar)
        XCTAssertTrue(sameDay.hasPrefix("Up to date, "))
        XCTAssertNotEqual(sameDay, later, "another day says which day")
        XCTAssertGreaterThan(later.count, sameDay.count)
    }
}

/// Review rv-cullcore and rv-shell: a change log that cannot be read (the phone locked since it started, so it is
/// as unreadable as the whole file beside it) is never taken for "no changes": it is read again and applied once it
/// can be, and never removed before its changes are in the file. File mode 000 stands in for the locked phone.
final class UnreadableChangeLogTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("log-locked-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let names = try? FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            for name in names { Self.setMode(0o755, folder.appendingPathComponent(name)) }
        }
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private static func setMode(_ mode: Int, _ urls: URL...) {
        for url in urls { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
    }

    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: name) }

    func testDecisionMarksOnlyInALockedLogAreKeptAndNeverSentAsClears() throws {
        let first = CullDecisionStore(directory: folder)
        first.set(.keep, for: [id("in-file")])
        first.flush()
        first.set(.reject, for: [id("only-in-log")])
        first.waitForWrites()
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.logURL.path))
        Self.setMode(0o000, first.fileURL, first.logURL)
        let locked = CullDecisionStore(directory: folder)
        locked.set(.keep, for: [id("made-while-locked")])
        locked.waitForWrites()
        XCTAssertFalse(locked.snapshotWithCleanliness().clean, "nothing is sent as a clear while the log cannot be read")
        locked.flush()
        Self.setMode(0o644, first.fileURL, first.logURL)
        XCTAssertEqual(locked.decision(for: id("only-in-log")), .reject, "the log is read again once it can be")
        XCTAssertEqual(locked.decision(for: id("in-file")), .keep)
        XCTAssertEqual(locked.decision(for: id("made-while-locked")), .keep)
        XCTAssertTrue(locked.snapshotWithCleanliness().clean)
        locked.flush()
        XCTAssertEqual(CullDecisionStore(directory: folder).snapshot(),
                       ["in-file": .keep, "only-in-log": .reject, "made-while-locked": .keep])
    }

    func testLedgerTimesOnlyInALockedLogAreKept() throws {
        let history = ReviewHistoryStore(directory: folder.appendingPathComponent("history"), legacyDecisionsURL: nil)
        let ledgerFolder = folder.appendingPathComponent("ledger")
        let first = ResultsDecisionLedger(directory: ledgerFolder, device: "device-a")
        first.recordLocal([id("in-file")])
        first.seedIfNeeded(from: history, decisions: [:])
        first.recordLocal([id("only-in-log")])
        first.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.logURL.path))
        Self.setMode(0o000, first.fileURL, first.logURL)
        let locked = ResultsDecisionLedger(directory: ledgerFolder, device: "device-a")
        locked.recordLocal([id("made-while-locked")]) // cannot be appended: the whole file is due next
        locked.flush()
        Self.setMode(0o644, first.fileURL, first.logURL)
        XCTAssertNotNil(locked.stamp(for: id("only-in-log")), "the log is read again once it can be")
        locked.recordLocal([id("after-unlock")]) // writes the whole file and starts the log afresh
        locked.flush()
        let reloaded = ResultsDecisionLedger(directory: ledgerFolder, device: "device-a")
        for name in ["in-file", "only-in-log", "made-while-locked", "after-unlock"] {
            XCTAssertNotNil(reloaded.stamp(for: id(name)), name)
        }
    }

    private func link(_ name: String) -> PhotoLink {
        PhotoLink(id: "link-\(name)", localIdentifier: "ASSET-\(name)/L0/001", camera: .olympus,
                  originalFilename: "P\(name).JPG", captureTime: nil,
                  addedAt: Date(timeIntervalSince1970: 1_700_000_000), state: .jpegOnly, createdWithReadWrite: true)
    }

    func testLinkChangesOnlyInALockedLogAreAppliedToTheFilesRecords() throws {
        let fileURL = folder.appendingPathComponent("links.json")
        try PhotoLinkStore.encode([link("in-file")]).write(to: fileURL)
        let first = PhotoLinkStore(fileURL: fileURL)
        first.add(link("only-in-log"))
        XCTAssertTrue(first.update(id: "link-in-file") { $0.state = .paired }, "a change to a record only the file has")
        Self.setMode(0o000, fileURL, first.logURL)
        let locked = PhotoLinkStore(fileURL: fileURL)
        locked.add(link("made-while-locked"))
        Self.setMode(0o644, fileURL, first.logURL)
        let links = locked.allLinks()
        XCTAssertEqual(Set(links.map(\.id)), ["link-in-file", "link-only-in-log", "link-made-while-locked"])
        XCTAssertEqual(links.first { $0.id == "link-in-file" }?.state, .paired, "the log's change is replayed onto it")
        let reloaded = PhotoLinkStore(fileURL: fileURL).allLinks()
        XCTAssertEqual(Set(reloaded.map(\.id)), ["link-in-file", "link-only-in-log", "link-made-while-locked"])
        XCTAssertEqual(reloaded.first { $0.id == "link-in-file" }?.state, .paired)
    }

    func testAnInboxReadWhileLockedIsNotSavedOnceItCanBeRead() throws {
        let inbox = ResultsInboxStore(directory: folder)
        var contents = ResultsInboxStore.Contents()
        contents.knownDevices = ["device-b"]
        inbox.save(contents)
        let original = try Data(contentsOf: inbox.fileURL)
        Self.setMode(0o000, inbox.fileURL)
        let locked = ResultsInboxStore(directory: folder)
        var built = locked.load()
        Self.setMode(0o644, inbox.fileURL)
        built.knownDevices.insert("device-c")
        locked.save(built)
        XCTAssertEqual(try Data(contentsOf: inbox.fileURL), original)
    }

    func testBestDaysReadWhileLockedAreNotSavedOnceTheyCanBeRead() throws {
        let store = BestDayStore(directory: folder.appendingPathComponent("best"))
        XCTAssertTrue(store.saveQueue(BestDayQueue()))
        let original = try Data(contentsOf: store.fileURL)
        Self.setMode(0o000, store.fileURL)
        let built = store.load()
        Self.setMode(0o644, store.fileURL)
        XCTAssertTrue(built.fromUnreadableFile)
        XCTAssertFalse(store.save(built))
        XCTAssertEqual(try Data(contentsOf: store.fileURL), original)
    }

    func testForgetAllOfTheReviewRecordStillClearsIt() {
        let history = ReviewHistoryStore(directory: folder.appendingPathComponent("history"), legacyDecisionsURL: nil)
        history.record(.keep, for: [ResultsSamples.file(1)])
        history.clearAll()
        history.record(.reject, for: [ResultsSamples.file(2)])
        history.flush()
        let reopened = ReviewHistoryStore(directory: folder.appendingPathComponent("history"), legacyDecisionsURL: nil)
        XCTAssertEqual(reopened.records().count, 1, "only the record made after Forget All")
    }
}
