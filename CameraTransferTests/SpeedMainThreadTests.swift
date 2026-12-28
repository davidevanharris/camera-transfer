import XCTest
@testable import CameraTransfer

/// Work that held the main thread outside Cull's analysis: the Undo and Forget All buttons in Cull Settings
/// waited for the decision file's write queue, an import report read the whole import log in its body, and
/// the app's start decoded every event of every import journal only to list their ids. As in
/// BestDaysMainThreadTests: the slow step waits at a gate, and the test checks the caller went on while the
/// gate was still closed (code that waited could only go on once the gate opened, a safety opening after 30 s).
@MainActor
final class SpeedMainThreadTests: XCTestCase {
    private final class Gate: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let entered = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var opened = false
        private var armed = false
        func arm() { lock.lock(); armed = true; lock.unlock() }
        /// Waits once, the first time it is reached after `arm()`.
        func passOrWait() {
            lock.lock()
            let waits = armed
            armed = false
            lock.unlock()
            guard waits else { return }
            entered.signal()
            semaphore.wait()
        }
        func waitUntilEntered(seconds: Double = 30) -> Bool { entered.wait(timeout: .now() + seconds) == .success }
        func open() {
            lock.lock(); opened = true; lock.unlock()
            semaphore.signal()
        }
        var wasOpened: Bool { lock.lock(); defer { lock.unlock() }; return opened }
        func openLater(_ seconds: Double = 30) {
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in open() }
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        var value: Bool { lock.withLock { flag } }
        func set() { lock.withLock { flag = true } }
    }

    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "F|P\(n).JPG|-|\(n)") }

    private func gatedStore(_ gate: Gate) -> CullDecisionStore {
        CullDecisionStore(directory: directory, appender: { lines, url in
            gate.passOrWait()
            try ChangeLog.append(lines, to: url)
        })
    }

    // MARK: Cull Settings: Undo and Forget All

    func testUndoOfForgetAllDoesNotWaitForTheWriteQueue() async {
        let gate = Gate()
        let store = gatedStore(gate)
        store.set(.keep, for: [id(1)])
        store.waitForWrites()
        let snapshot = store.snapshot()
        store.clearAll()
        gate.arm()
        store.set(.reject, for: [id(2)])  // its write waits at the gate
        let entered = await Task.detached { gate.waitUntilEntered() }.value
        XCTAssertTrue(entered, "the write started")
        gate.openLater()
        store.restore(snapshot)
        XCTAssertFalse(gate.wasOpened, "Undo waited on the main thread for the writes already queued")
        XCTAssertEqual(store.decision(for: id(1)), .keep, "put back at once in memory")
        gate.open()
        store.waitForWrites()
        let reopened = CullDecisionStore(directory: directory)
        XCTAssertEqual(reopened.decision(for: id(1)), .keep, "the marks put back are written")
        XCTAssertEqual(reopened.decision(for: id(2)), .reject, "a mark made after Forget All is kept")
    }

    func testForgetAllDoesNotWaitForTheWriteQueue() async {
        let gate = Gate()
        let store = gatedStore(gate)
        store.set(.keep, for: [id(1)])
        store.waitForWrites()
        gate.arm()
        store.set(.reject, for: [id(2)])
        let entered = await Task.detached { gate.waitUntilEntered() }.value
        XCTAssertTrue(entered, "the write started")
        gate.openLater()
        store.clearAll()
        XCTAssertFalse(gate.wasOpened, "Forget All waited on the main thread for the writes already queued")
        XCTAssertEqual(store.count, 0, "forgotten at once in memory")
        store.set(.keep, for: [id(3)])
        gate.open()
        store.waitForWrites()
        let reopened = CullDecisionStore(directory: directory)
        XCTAssertEqual(reopened.decision(for: id(1)), .undecided, "the files went after the queued write")
        XCTAssertEqual(reopened.decision(for: id(2)), .undecided)
        XCTAssertEqual(reopened.decision(for: id(3)), .keep, "a mark made after Forget All is kept")
    }

    // MARK: Import report

    func testTheImportReportReadsTheLogOffTheMainThread() async {
        let onMain = Flag()
        let lines = await ImportReportShare.recentLog(read: {
            if Thread.isMainThread { onMain.set() }
            return (0..<400).map { "line \($0)" }
        })
        XCTAssertFalse(onMain.value)
        XCTAssertEqual(lines.count, ImportReportShare.logLines, "the last lines only, as before")
        XCTAssertEqual(lines.last, "line 399")
        XCTAssertEqual(lines.first, "line 250")
    }

    // MARK: Fix Times as a destination

    func testFixTimesIsNotMadeWhenItsLinkIsDrawn() {
        var made = 0
        // What Library Tools and the Import tab build in their bodies, at every redraw.
        for _ in 0..<5 {
            _ = TravelTimesHost(makeModel: {
                made += 1
                return TravelTimesModel(library: TravelSampleLibrary(), mode: .library, clocks: [:])
            })
        }
        XCTAssertEqual(made, 0, "the model (which reads the stored runs) is made only when the screen shows")
    }

    // MARK: Import journal ids

    func testSessionIDsAreTheSessionsLoadAllReturns() throws {
        let journal = ImportJournal(directory: directory.appendingPathComponent("Sessions", isDirectory: true))
        for n in 0..<3 {
            let ids = (0..<20).map { "DCIM/P\(n)_\($0).ORF" }
            let header = ImportSessionState.Header(sessionID: "s-\(n)", sourceID: "card", sourceName: "Card", options: ImportOptions(),
                                                   units: ids.map { [$0] }, unitNames: ids, startedAt: Date(timeIntervalSince1970: Double(n)))
            try journal.begin(header)
            for unit in ids { try journal.record(ImportSessionState.Event(unitID: unit, status: .delivering(assetIdentifier: "a-\(unit)")), sessionID: header.sessionID) }
        }
        // A folder without a readable header is no session, for both.
        let broken = journal.directory.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: broken.appendingPathComponent("header.json"))
        try Data("x".utf8).write(to: journal.directory.appendingPathComponent(".DS_Store"))

        XCTAssertEqual(journal.sessionIDs(), Set(journal.loadAll().map(\.header.sessionID)))
        XCTAssertEqual(journal.sessionIDs(), ["s-0", "s-1", "s-2"])
    }

    func testSessionIDsMoveTheLegacyRecordFirstAsLoadAllDoes() throws {
        let legacy = directory.appendingPathComponent("Session", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let header = ImportSessionState.Header(sessionID: "old", sourceID: "card", sourceName: "Card", options: ImportOptions(),
                                               units: [["A.JPG"]], unitNames: ["A.JPG"], startedAt: Date(timeIntervalSince1970: 0))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(header).write(to: legacy.appendingPathComponent("header.json"))
        let journal = ImportJournal(directory: directory.appendingPathComponent("Sessions", isDirectory: true), legacyDirectory: legacy)
        XCTAssertEqual(journal.sessionIDs(), ["old"])
        XCTAssertEqual(journal.loadAll().map(\.header.sessionID), ["old"])
    }
}
