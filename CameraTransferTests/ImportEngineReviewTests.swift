import XCTest
import UIKit
@testable import CameraTransfer

/// Regression tests for the import engine review (findings import-engine-NN). Synthetic data and
/// in-memory fakes only: no camera, card reader or Photos library is involved.
final class ImportEngineReviewTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("enginereview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    private func makeSource(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index + 1), count: 200 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)),
                                  modified: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 10)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination = FakeBatchDestination()) -> ImportEngine {
        let engine = ImportEngine(source: source, destination: destination,
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"),
                                  freeSpace: { nil })
        engine.inFlightRecheckDelays = [0.01, 0.01]
        return engine
    }

    private func historyEntry(_ id: String, ended: TimeInterval) -> ImportHistoryEntry {
        ImportHistoryEntry(id: id, sourceName: "Sample Card", startedAt: Date(timeIntervalSince1970: ended - 10),
                           endedAt: Date(timeIntervalSince1970: ended), outcome: .finished,
                           destination: "Photos library", imported: 1, alreadyImported: 0, notImported: 0,
                           remaining: 0, cause: nil, problems: [])
    }

    // MARK: import-engine-06: no run while the import's files are being saved or discarded

    /// Discard saves a pair whose RAW is not checked yet to Files first (a Task). Before, Resume or Try
    /// Again tapped meanwhile started a run, and the discard then deleted its staged files and journal.
    @MainActor
    func testNoRunStartsWhileTheImportIsBeingDiscarded() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let engine = makeEngine(source)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        var state = try engine.begin(units: units, options: ImportOptions())
        for (index, unit) in units.enumerated() {
            let files = unit.items.map { StagedFileRecord(item: $0, stagedPath: "\(index)/\($0.filename)", sha256: nil) }
            state.apply(ImportSessionState.Event(unitID: unit.id, status: .staged(StagedUnitRecord(files: files))))
        }
        state.apply(ImportSessionState.Event(unitID: units[0].id, status: .rawCheckPending(assetIdentifier: "asset-a")))
        XCTAssertFalse(state.rawHeldIDs.isEmpty)
        XCTAssertFalse(state.stagedAwaitingIDs.isEmpty)

        let model = ImporterModel()
        model.engineFactory = { [unowned self] source, _ in self.makeEngine(source) }
        model.discardUnfinished(state)
        model.continueStaged(state)
        XCTAssertFalse(model.isImporting, "no run while the import's files are being saved before the discard")
        model.retryFailed()
        XCTAssertFalse(model.isImporting)

        // The save to Files finds no staged copies here, so nothing is discarded; let it end.
        for _ in 0..<200 where !model.busySessionIDs.isEmpty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(model.busySessionIDs.isEmpty)
        await model.untilIdle()
    }

    // MARK: import-engine-11: a history file that cannot be read is never written over

    func testAHistoryFileThatCannotBeReadIsNeverWrittenOver() throws {
        let url = directory.appendingPathComponent("import-history.json")
        let store = ImportHistoryStore(fileURL: url)
        store.record(historyEntry("old", ended: 1_765_000_100))
        let original = try Data(contentsOf: url)
        let fileManager = FileManager.default
        try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        try XCTSkipIf((try? Data(contentsOf: url)) != nil, "this user can read a file with no permissions")

        store.record(historyEntry("new", ended: 1_765_000_200))

        try fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        XCTAssertEqual(try Data(contentsOf: url), original, "the history was written over while it could not be read")
        XCTAssertEqual(store.entries().map(\.id), ["new", "old"], "the new entry is kept and the old ones are back")
        XCTAssertEqual(ImportHistoryStore(fileURL: url).entries().map(\.id), ["new", "old"],
                       "written to the file once it reads again")
    }

    // MARK: import-engine-05: background time that is up before beginBackgroundTask returns

    @MainActor
    func testGraceTimeThatIsUpBeforeBeginReturnsIsHandedBackAtOnce() {
        let savedBegin = GraceTime.systemBegin
        let savedEnd = GraceTime.systemEnd
        defer {
            GraceTime.systemBegin = savedBegin
            GraceTime.systemEnd = savedEnd
        }
        var ended: [UIBackgroundTaskIdentifier] = []
        GraceTime.systemBegin = { _, handler in
            handler()  // UIKit runs the expiry handler before it returns the identifier
            return UIBackgroundTaskIdentifier(rawValue: 4242)
        }
        GraceTime.systemEnd = { ended.append($0) }
        let heldBefore = GraceTime.heldCount
        var expiredCalls = 0
        let identifier = GraceTime.begin("Sample") { expiredCalls += 1 }
        XCTAssertEqual(ended, [UIBackgroundTaskIdentifier(rawValue: 4242)], "the time is handed back")
        XCTAssertEqual(GraceTime.heldCount, heldBefore, "nothing is held")
        XCTAssertEqual(identifier, .invalid)
        XCTAssertEqual(expiredCalls, 1, "the owner hears that the time is up")
    }

    // MARK: import-engine-07: units handed to Photos when the run stops stay "inside a Photos change"

    func testUnitsHandedToPhotosWhenTheRunStopsStayInsideTheChangeWithFullAccess() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        let stop = StopSwitch()
        let photos = StopsInsideTheChange(stop: stop)
        let engine = makeEngine(source, photos)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, after) = await engine.run(state: begun, units: units, mode: .pipelined,
                                          isCancelled: { stop.isSet }, onProgress: { _, _ in })
        let handed = photos.handedIdentifiers
        XCTAssertFalse(handed.isEmpty, "a Photos change was handed over")
        for (unitID, asset) in handed {
            if case .delivering(let journaled) = after.status(of: unitID) {
                XCTAssertEqual(journaled, asset)
            } else {
                XCTFail("\(unitID) is \(after.status(of: unitID)); Photos may still commit it, so the next run must look for it first")
            }
        }
    }

    // MARK: import-engine-08: the running import names where it puts the photos

    func testTheCardLineNamesFilesWhenTheImportGoesToTheAppFolder() {
        let folder = ImportCardStage.message(notCopied: 0, keepForDelete: false, destination: .appFolder)
        XCTAssertTrue(folder.contains("Adding to Files continues"), folder)
        XCTAssertFalse(folder.contains("Photos"), folder)
        XCTAssertTrue(ImportCardStage.message(notCopied: 0, keepForDelete: false).contains("Adding to Photos continues"))
    }
}

private final class StopSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false

    func set() {
        lock.lock()
        on = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return on
    }
}

/// Photos with full access: takes each change up to its commit, then the app is stopped and the change
/// reports an error. Nothing is in Photos when asked right after.
private final class StopsInsideTheChange: ImportDestination {
    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    let supportsBatch = true
    let stop: StopSwitch
    private let lock = NSLock()
    private var handed: [String: String] = [:]
    private var counter = 0

    init(stop: StopSwitch) {
        self.stop = stop
    }

    var handedIdentifiers: [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return handed
    }

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)], willCommit: { _ in })
        return receipts[unit.id] ?? ImportReceipt()
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        var identifiers: [String: String] = [:]
        lock.lock()
        for request in batch {
            counter += 1
            identifiers[request.unit.id] = "asset-\(counter)"
        }
        lock.unlock()
        willCommit(identifiers)
        lock.lock()
        handed.merge(identifiers) { _, new in new }
        lock.unlock()
        stop.set()
        throw NSError(domain: "PHPhotosErrorDomain", code: -1, userInfo: [NSLocalizedDescriptionKey: "The operation couldn't be completed"])
    }

    func assetExists(_ identifier: String) -> Bool? { false }
}
