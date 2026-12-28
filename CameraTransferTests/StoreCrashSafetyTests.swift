import XCTest
@testable import CameraTransfer

/// The stores that keep a whole file plus an append-only log of the changes since (`ChangeLog`): Cull's
/// decisions, results sync's ledger and the Photos links; and the Photos index. The app ended at every byte of a
/// write, a write that fails (a full device), a whole file that cannot be read (a phone locked since it started)
/// and a fold that ended before the log was removed: no decision, time or link is ever lost or applied twice.
/// Synthetic names only.
final class StoreCrashSafetyTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("store-crash-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        Self.setMode(0o755, folder)
        if let names = try? FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            for name in names { Self.setMode(0o755, folder.appendingPathComponent(name)) }
        }
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private static func setMode(_ mode: Int, _ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: name) }

    private struct Failure: Error {}

    /// Counts calls and fails the ones asked for (thread-safe: the store calls it on its write queue).
    private final class Faults: @unchecked Sendable {
        private let lock = NSLock()
        private var calls = 0
        private let fails: (Int) -> Bool
        init(fails: @escaping (Int) -> Bool) { self.fails = fails }
        func check() throws {
            lock.lock()
            let call = calls
            calls += 1
            lock.unlock()
            if fails(call) { throw Failure() }
        }
    }

    // MARK: Cull decisions

    /// A sequence of marks on a few shots (undecided takes a mark away), one line each.
    private static let marks: [(String, CullDecision)] = {
        let decisions: [CullDecision] = [.keep, .reject, .undecided, .keep, .reject]
        return (0..<36).map { ("shot-\($0 % 7)", decisions[($0 * 3 + $0 / 7) % decisions.count]) }
    }()

    private static func expected(after count: Int) -> [String: CullDecision] {
        var state: [String: CullDecision] = [:]
        for (key, decision) in marks.prefix(count) { state[key] = decision == .undecided ? nil : decision }
        return state
    }

    func testDecisionsLogCutAtEveryByteKeepsEveryWholeMarkAndTakesNewOnes() throws {
        let source = folder.appendingPathComponent("source")
        let store = CullDecisionStore(directory: source)
        for (key, decision) in Self.marks { store.set(decision, for: [id(key)]) }
        store.waitForWrites()
        let log = try Data(contentsOf: store.logURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path), "marks go to the log only")
        let lineEnds = log.enumerated().filter { $0.element == 0x0A }.map(\.offset)
        XCTAssertEqual(lineEnds.count, Self.marks.count)
        for offset in 0...log.count {
            let cut = folder.appendingPathComponent("cut-\(offset)")
            try FileManager.default.createDirectory(at: cut, withIntermediateDirectories: true)
            try log.prefix(offset).write(to: cut.appendingPathComponent("decisions.changes.jsonl"))
            let whole = lineEnds.filter { $0 <= offset }.count
            let reloaded = CullDecisionStore(directory: cut)
            XCTAssertEqual(reloaded.snapshot(), Self.expected(after: whole), "log cut at byte \(offset)")
            // A mark made after the torn line is not glued to it and lost.
            reloaded.set(.keep, for: [id("after-cut")])
            reloaded.waitForWrites()
            var next = Self.expected(after: whole)
            next["after-cut"] = .keep
            XCTAssertEqual(CullDecisionStore(directory: cut).snapshot(), next, "mark after a cut at byte \(offset)")
            try? FileManager.default.removeItem(at: cut)
        }
    }

    func testDecisionsFoldThatEndedBeforeTheLogWasRemovedIsNotAppliedWrongly() throws {
        let store = CullDecisionStore(directory: folder)
        for (key, decision) in Self.marks { store.set(decision, for: [id(key)]) }
        store.waitForWrites()
        let log = try Data(contentsOf: store.logURL)
        store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.logURL.path))
        // The app ended after the whole file was written and before its log was removed.
        try log.write(to: store.logURL)
        XCTAssertEqual(CullDecisionStore(directory: folder).snapshot(), Self.expected(after: Self.marks.count))
    }

    func testDecisionsSurviveAFailureAtEveryWrite() {
        for failing in 0..<Self.marks.count {
            let directory = folder.appendingPathComponent("fail-\(failing)")
            let faults = Faults { $0 == failing }
            let store = CullDecisionStore(directory: directory, appender: { lines, url in
                try faults.check()
                try ChangeLog.append(lines, to: url)
            })
            for (key, decision) in Self.marks { store.set(decision, for: [id(key)]) }
            store.waitForWrites()
            XCTAssertEqual(CullDecisionStore(directory: directory).snapshot(), Self.expected(after: Self.marks.count),
                           "append \(failing) failed")
        }
    }

    /// A nearly full device: one append fails, and the whole file (much larger than a mark) cannot be written
    /// either. The marks made after it still go to the log; they used to wait in memory for a whole-file write that
    /// never came, and were lost with the app.
    func testMarksAfterAFailedAppendOnAFullDeviceAreStillSaved() {
        let appends = Faults { $0 == 2 }
        let store = CullDecisionStore(directory: folder, writer: { _, _ in throw Failure() }, appender: { lines, url in
            try appends.check()
            try ChangeLog.append(lines, to: url)
        })
        for index in 0..<6 { store.set(.keep, for: [id("full-\(index)")]) }
        store.waitForWrites()
        let saved = CullDecisionStore(directory: folder).snapshot()
        for index in [0, 1, 3, 4, 5] {
            XCTAssertEqual(saved["full-\(index)"], .keep, "mark \(index) lost on a full device")
        }
    }

    func testDecisionsFileThatCannotBeReadIsNeverOverwritten() throws {
        let first = CullDecisionStore(directory: folder)
        first.set(.keep, for: [id("only-in-file"), id("taken-back-later")])
        first.flush()
        let file = first.fileURL
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        // The phone has not been unlocked since it started: the file is there but cannot be read.
        Self.setMode(0o000, file)
        let locked = CullDecisionStore(directory: folder)
        locked.set(.reject, for: [id("made-while-locked")])
        locked.set(.undecided, for: [id("taken-back-later")])
        locked.flush()
        Self.setMode(0o644, file)
        XCTAssertEqual(locked.decision(for: id("only-in-file")), .keep, "the file is read once it can be")
        XCTAssertEqual(locked.decision(for: id("made-while-locked")), .reject)
        XCTAssertEqual(locked.decision(for: id("taken-back-later")), .undecided, "a mark taken back stays taken back")
        locked.flush()
        let reloaded = CullDecisionStore(directory: folder)
        XCTAssertEqual(reloaded.snapshot(), ["only-in-file": .keep, "made-while-locked": .reject])
    }

    // MARK: Results sync ledger

    func testLedgerFileThatCannotBeReadIsNeverOverwritten() throws {
        let history = ReviewHistoryStore(directory: folder.appendingPathComponent("history"), legacyDecisionsURL: nil)
        let ledgerFolder = folder.appendingPathComponent("ledger")
        let first = ResultsDecisionLedger(directory: ledgerFolder, device: "device-a")
        first.recordLocal([id("only-in-file")])
        first.seedIfNeeded(from: history, decisions: [:]) // writes the whole file
        first.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.logURL.path), "the whole file holds it")
        Self.setMode(0o000, first.fileURL)
        let locked = ResultsDecisionLedger(directory: ledgerFolder, device: "device-a")
        locked.recordLocal([id("made-while-locked")])
        locked.seedIfNeeded(from: history, decisions: [:])
        locked.flush()
        Self.setMode(0o644, first.fileURL)
        XCTAssertNotNil(locked.stamp(for: id("only-in-file")), "the file is read once it can be")
        XCTAssertNotNil(locked.stamp(for: id("made-while-locked")))
        let reloaded = ResultsDecisionLedger(directory: ledgerFolder, device: "device-a")
        XCTAssertNotNil(reloaded.stamp(for: id("only-in-file")))
        XCTAssertNotNil(reloaded.stamp(for: id("made-while-locked")))
    }

    /// The log cannot be appended to once and the whole file cannot be written (a full device): the times
    /// recorded after are still appended.
    func testLedgerTimesAfterAFailedAppendOnAFullDeviceAreStillSaved() throws {
        let ledgerFolder = folder.appendingPathComponent("ledger")
        let ledger = ResultsDecisionLedger(directory: ledgerFolder, device: "device-a")
        ledger.recordLocal([id("first")])
        ledger.flush()
        Self.setMode(0o444, ledger.logURL)   // this append fails
        Self.setMode(0o555, ledgerFolder)    // and no whole file can be written
        ledger.recordLocal([id("failed")])
        ledger.flush()
        Self.setMode(0o644, ledger.logURL)   // a small append fits again; the whole file still does not
        ledger.recordLocal([id("after")])
        ledger.flush()
        Self.setMode(0o755, ledgerFolder)
        let reloaded = ResultsDecisionLedger(directory: ledgerFolder, device: "device-a")
        XCTAssertNotNil(reloaded.stamp(for: id("first")))
        XCTAssertNotNil(reloaded.stamp(for: id("after")), "a time recorded after the failed append was lost")
    }

    func testLedgerLogCutAtEveryByteNeverTraps() throws {
        let source = folder.appendingPathComponent("ledger-source")
        let ledger = ResultsDecisionLedger(directory: source, device: "device-a", now: { Date(timeIntervalSince1970: 1_800_000_000) })
        for index in 0..<12 { ledger.recordLocal([id("shot-\(index % 5)")]) }
        ledger.drop([id("shot-1")])
        ledger.flush()
        let log = try Data(contentsOf: ledger.logURL)
        let complete = ledger.allStamps()
        for offset in 0...log.count {
            let cut = folder.appendingPathComponent("ledger-cut-\(offset)")
            try FileManager.default.createDirectory(at: cut, withIntermediateDirectories: true)
            try log.prefix(offset).write(to: cut.appendingPathComponent("ledger.changes.jsonl"))
            let stamps = ResultsDecisionLedger(directory: cut, device: "device-a").allStamps()
            for (key, stamp) in stamps { XCTAssertTrue(complete[key] == nil || stamp.at <= complete[key]!.at) }
            try? FileManager.default.removeItem(at: cut)
        }
        XCTAssertEqual(ResultsDecisionLedger(directory: source, device: "device-a").allStamps(), complete)
    }

    // MARK: Photos links

    private func link(_ name: String) -> PhotoLink {
        PhotoLink(id: "link-\(name)", localIdentifier: "ASSET-\(name)/L0/001", camera: .olympus,
                  originalFilename: "P\(name).JPG", captureTime: nil,
                  addedAt: Date(timeIntervalSince1970: 1_700_000_000), state: .jpegOnly, createdWithReadWrite: true)
    }

    private func logLine(add link: PhotoLink) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return #"{"add":"# + String(decoding: try encoder.encode(link), as: UTF8.self) + "}"
    }

    /// An append that failed part-way (a full device) leaves some of a block's lines in the log, and the block is
    /// appended again: each photo is still one record.
    func testABlockAppendedTwiceAfterAFailedWriteIsKeptOnce() throws {
        let fileURL = folder.appendingPathComponent("links.json")
        let store = PhotoLinkStore(fileURL: fileURL)
        let lines = [#"{"log":"LOG-1"}"#, try logLine(add: link("1")), try logLine(add: link("2")),
                     try logLine(add: link("1")), try logLine(add: link("2"))]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: store.logURL)
        XCTAssertEqual(store.allLinks().map(\.id), ["link-1", "link-2"])
    }

    func testLinksLogCutAtEveryByteKeepsEveryWholeRecord() throws {
        let fileURL = folder.appendingPathComponent("source/links.json")
        let store = PhotoLinkStore(fileURL: fileURL)
        for index in 0..<8 { store.add(link("\(index)")) }
        let log = try Data(contentsOf: store.logURL)
        let lineEnds = log.enumerated().filter { $0.element == 0x0A }.map(\.offset)
        for offset in 0...log.count {
            let cut = folder.appendingPathComponent("links-cut-\(offset)/links.json")
            try FileManager.default.createDirectory(at: cut.deletingLastPathComponent(), withIntermediateDirectories: true)
            let cutStore = PhotoLinkStore(fileURL: cut)
            try log.prefix(offset).write(to: cutStore.logURL)
            let whole = max(0, lineEnds.filter { $0 <= offset }.count - 1) // the first line is the log's id
            XCTAssertEqual(cutStore.allLinks().map(\.id), (0..<whole).map { "link-\($0)" }, "log cut at byte \(offset)")
            cutStore.add(link("after"))
            XCTAssertEqual(PhotoLinkStore(fileURL: cut).allLinks().count, whole + 1, "record after a cut at byte \(offset)")
            try? FileManager.default.removeItem(at: cut.deletingLastPathComponent())
        }
    }

    func testLinksFileThatCannotBeReadIsNeverOverwritten() throws {
        let fileURL = folder.appendingPathComponent("links.json")
        try PhotoLinkStore.encode([link("in-file")]).write(to: fileURL)
        Self.setMode(0o000, fileURL)
        let locked = PhotoLinkStore(fileURL: fileURL)
        // Enough records for the log to be folded into the whole file (`ChangeLog.shouldFold`).
        for index in 0..<300 { locked.add(link("locked-\(index)")) }
        Self.setMode(0o644, fileURL)
        XCTAssertNotNil(locked.link(id: "link-in-file"), "the file is read once it can be")
        let reloaded = PhotoLinkStore(fileURL: fileURL).allLinks()
        XCTAssertEqual(reloaded.count, 301)
        XCTAssertEqual(Set(reloaded.map(\.id)).count, 301)
        XCTAssertTrue(reloaded.contains { $0.id == "link-in-file" })
    }

    func testLinksFoldThatEndedBeforeTheLogWasRemovedAddsNothingTwice() throws {
        let fileURL = folder.appendingPathComponent("links.json")
        let store = PhotoLinkStore(fileURL: fileURL)
        for index in 0..<300 { store.add(link("\(index)")) } // folds at least once
        store.add(link("last"))
        XCTAssertEqual(PhotoLinkStore(fileURL: fileURL).allLinks().count, 301)
        let file = try XCTUnwrap(PhotoLinkStore.decodeFile(Data(contentsOf: fileURL)))
        let taken = try XCTUnwrap(file.log)
        let count = file.links.count
        XCTAssertGreaterThan(count, 4)
        // The app ended after the whole file was written and before the log it took in was removed.
        let lines = [#"{"log":"\#(taken)"}"#, try logLine(add: link("0")), try logLine(add: link("1"))]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: store.logURL)
        // And a log whose id the file does not name, with records it already has (an older version wrote the file).
        let reloaded = PhotoLinkStore(fileURL: fileURL).allLinks()
        XCTAssertEqual(reloaded.count, count)
        let other = [#"{"log":"SOME-OTHER-LOG"}"#, try logLine(add: link("2")), try logLine(add: link("3"))]
        try Data((other.joined(separator: "\n") + "\n").utf8).write(to: store.logURL)
        let again = PhotoLinkStore(fileURL: fileURL).allLinks()
        XCTAssertEqual(again.count, count)
        XCTAssertEqual(Set(again.map(\.id)).count, count)
    }

    // MARK: Photos index

    /// A save that could not write the index (a full device) must not be followed by a save of the change token
    /// alone: the token would then be ahead of the file, and the photos added in between never indexed.
    func testIndexTokenIsNeverSavedAheadOfRecordsThatCouldNotBeWritten() throws {
        let directory = folder.appendingPathComponent("index")
        let store = LibraryIndexStore(directory: directory)
        let a = LibraryAssetRecord(id: "asset-a", filenames: ["A.JPG"], created: 1, width: 1, height: 1)
        let b = LibraryAssetRecord(id: "asset-b", filenames: ["B.JPG"], created: 2, width: 1, height: 1)
        store.save([a], token: nil)
        Self.setMode(0o555, directory)          // a full device: the new index cannot be written
        store.save([a, b], token: nil)
        Self.setMode(0o755, directory)
        // The next update finds nothing new since the token it read, and keeps what it has.
        _ = store.saveIncremental(existing: store.records(), deleted: [], updated: [], token: nil)
        XCTAssertEqual(LibraryIndexStore(directory: directory).records(), [a, b],
                       "the records an earlier save could not write are written now")
    }
}

extension StoreCrashSafetyTests {
    /// The log is trimmed to its last megabyte by bytes, which can cut a character in two: the log still reads.
    func testImportLogTrimmedInsideACharacterStillReads() throws {
        let url = folder.appendingPathComponent("import-log.txt")
        var data = Data([0xA9]) // the second byte of "é", left by a trim
        data.append(Data(" Caf\u{E9} 1\nImported SAMPLE_0001.JPG\n".utf8))
        try data.write(to: url)
        let log = ImportLog(fileURL: url)
        XCTAssertEqual(log.lines().last, "Imported SAMPLE_0001.JPG")
        log.append("Imported SAMPLE_0002.JPG")
        XCTAssertEqual(log.lines().count, 3)
    }
}

extension StoreCrashSafetyTests {
    /// History of capture-time and location changes: a file that is there but cannot be read is left exactly as
    /// it was, and a change recorded meanwhile is added to it once it can be read.
    func testMetadataChangesFileThatCannotBeReadIsNeverOverwritten() throws {
        let url = folder.appendingPathComponent("metadata-changes.json")
        let first = MetadataChangeStore(fileURL: url)
        let older = MetadataChangeRecord(id: "older", sessionID: "session-1", kind: .captureTime,
                                         appliedAt: Date(timeIntervalSince1970: 1_700_000_000), shiftMinutes: 60)
        first.record(older)
        let original = try Data(contentsOf: url)
        Self.setMode(0o000, url)
        let locked = MetadataChangeStore(fileURL: url)
        let newer = MetadataChangeRecord(id: "newer", sessionID: "session-2", kind: .location,
                                         appliedAt: Date(timeIntervalSince1970: 1_700_000_100))
        locked.record(newer)
        Self.setMode(0o644, url)
        XCTAssertEqual(try Data(contentsOf: url), original, "the file is left as it was")
        XCTAssertEqual(locked.records().map(\.id), ["newer", "older"])
        locked.markUndone(id: "older", summary: "Restored 1 photo.")
        XCTAssertEqual(MetadataChangeStore(fileURL: url).records().map(\.id), ["newer", "older"],
                       "the change recorded while the file could not be read is written with it")
        XCTAssertNotNil(MetadataChangeStore(fileURL: url).records().last?.undoneAt)
    }

    /// The FTP password the camera knows is not replaced when a background launch cannot read the settings.
    func testFTPPasswordIsNotReplacedWhileSettingsCannotBeRead() throws {
        let suite = "ftp-password-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = AppDefaults.protectedDataAvailable
        defer { AppDefaults.protectedDataAvailable = saved }
        AppDefaults.protectedDataAvailable = { false }
        AppDefaults.registerAndPrepare(defaults)
        XCTAssertNil(defaults.string(forKey: SettingsKey.ftpPassword), "nothing written while the settings cannot be read")
        AppDefaults.protectedDataAvailable = { true }
        XCTAssertFalse(AppDefaults.ftpPasswordValue(defaults).isEmpty, "made once they can")
    }
}
