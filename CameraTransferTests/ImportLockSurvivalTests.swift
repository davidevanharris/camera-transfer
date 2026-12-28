import XCTest
import CoreGraphics
import UIKit
@testable import CameraTransfer

// An import must survive the phone being locked: iOS suspends the app (the run is stopped as
// `ImporterModel` stops it when background time ends: the stop flag and a task cancel), kills it
// (fresh objects read the journal from disk at the next launch), or the card goes away and comes
// back. These tests cut a run at every step boundary of both stages, resume, and check each time
// that nothing is lost, nothing is added twice, the counts tell the truth and the import can be
// resumed. All data is synthetic.

// MARK: - The world outside the app

/// The Photos library: which unit each asset holds. Survives the app being killed.
final class LockTestLibrary: @unchecked Sendable {
    private let lock = NSLock()
    private var assets: [String: String] = [:]
    private var next = 0

    func reserve(_ unitIDs: [String]) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        var result: [String: String] = [:]
        for unitID in unitIDs {
            next += 1
            result[unitID] = "lock-asset-\(next)"
        }
        return result
    }

    func commit(_ identifiers: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        for (unitID, asset) in identifiers { assets[asset] = unitID }
    }

    func exists(_ asset: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return assets[asset] != nil
    }

    /// How many assets hold this unit (more than one is a duplicate).
    func count(_ unitID: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return assets.values.filter { $0 == unitID }.count
    }
}

/// Counts the step boundaries of a run and cuts it at one of them (by number, or the first whose
/// label matches). `onCut` runs before anything else sees the cut, so a kill's copy of the app's
/// files is taken at one quiet instant.
final class LockCutter: @unchecked Sendable {
    enum Kind {
        /// iOS suspends the app: the run is stopped (stop flag set, task cancelled).
        case suspend
        /// The app is killed: its files are copied at this instant; nothing after it reaches the
        /// card or Photos.
        case kill
    }

    let kind: Kind
    private let cutAt: Int
    private let matcher: ((String) -> Bool)?
    private let lock = NSLock()
    private var count = 0
    private var firing = false
    private var fired = false
    private var label: String?
    var onCut: () -> Void = {}

    init(cutAt: Int, kind: Kind) {
        self.cutAt = cutAt
        self.kind = kind
        matcher = nil
    }

    init(kind: Kind, where matcher: @escaping (String) -> Bool) {
        cutAt = 0
        self.kind = kind
        self.matcher = matcher
    }

    /// One step boundary. True once the cut has happened (here or before).
    @discardableResult
    func tick(_ text: String) -> Bool {
        lock.lock()
        count += 1
        var fire = false
        if !firing {
            if let matcher {
                fire = matcher(text)
            } else {
                fire = cutAt > 0 && count == cutAt
            }
        }
        if fire {
            firing = true
            label = text
        }
        lock.unlock()
        if fire {
            onCut()
            lock.lock()
            fired = true
            lock.unlock()
        }
        return isCut
    }

    var isCut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fired
    }

    var steps: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    var cutLabel: String? {
        lock.lock()
        defer { lock.unlock() }
        return fired ? label : nil
    }
}

final class LockFlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }
    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

final class LockCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    @discardableResult
    func increment() -> Int {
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

/// The run's task, cancelled the way `ImporterModel` cancels it (also before it is known).
final class LockRunHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<(ImportRunSummary, ImportSessionState), Never>?
    private var cancelled = false

    func set(_ newTask: Task<(ImportRunSummary, ImportSessionState), Never>) {
        lock.lock()
        task = newTask
        let cancel = cancelled
        lock.unlock()
        if cancel { newTask.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let current = task
        lock.unlock()
        current?.cancel()
    }
}

final class LockTaskHandle: ContinuedTaskHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var done: [Bool] = []
    private var titleList: [String] = []
    private var fullBar = false
    func setProgress(completed: Int64, total: Int64) {
        lock.lock()
        if completed >= total { fullBar = true }
        lock.unlock()
    }
    func updateTitle(_ title: String, subtitle: String) {
        lock.lock()
        titleList.append(title)
        lock.unlock()
    }
    var titles: [String] {
        lock.lock()
        defer { lock.unlock() }
        return titleList
    }
    var showedFullBar: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fullBar
    }
    func complete(success: Bool) {
        lock.lock()
        done.append(success)
        lock.unlock()
    }
    var completions: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return done
    }
}

/// A camera on a cable: its reads can be cut by suspension or a kill (also in the middle of a file),
/// and it can go away and come back.
final class LockTestCard: ImportSource {
    let id = "device:lock-test-camera"
    let displayName = "OM SYSTEM"
    let kindLabel = "Camera (USB)"
    let supportsDelete = false
    let items: [ImportItem]
    let files: [String: Data]
    var cutter: LockCutter?
    /// Whether the card answers the copy attempt with this number (counted from 0 over the card's
    /// life). A read the card goes away in writes half the file, then fails.
    var isPresent: (Int) -> Bool = { _ in true }
    private let lock = NSLock()
    private var attempts = 0
    private var completed: [String: Int] = [:]

    init(items: [ImportItem], files: [String: Data]) {
        self.items = items
        self.files = files
    }

    /// Complete reads of each file.
    func reads(_ id: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return completed[id] ?? 0
    }

    var totalReads: Int {
        lock.lock()
        defer { lock.unlock() }
        return completed.values.reduce(0, +)
    }

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] {
        progress(items.count)
        return items
    }

    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {}
    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? { nil }
    func metadata(for item: ImportItem) async -> ImportMetadata? { nil }

    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        lock.lock()
        let attempt = attempts
        attempts += 1
        lock.unlock()
        let cut = cutter
        if cut?.tick("card: start of \(item.filename)") == true || Task.isCancelled { throw CancellationError() }
        guard let data = files[item.id] else { throw ImportSourceError.unknownItem(item.filename) }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let present = isPresent(attempt)
        // The first half arrives (a read cut off mid-file leaves it behind).
        try data.prefix(data.count / 2).write(to: destination)
        if !present { throw ImportSourceError.notAvailable(displayName) }
        progress(Int64(data.count / 2))
        if cut?.tick("card: middle of \(item.filename)") == true || Task.isCancelled { throw CancellationError() }
        try data.write(to: destination)
        lock.lock()
        completed[item.id, default: 0] += 1
        lock.unlock()
        progress(Int64(data.count))
        _ = cut?.tick("card: end of \(item.filename)")
    }

    func delete(_ items: [ImportItem]) async -> ImportDeleteReport { ImportDeleteReport() }
}

/// Photos: atomic change blocks, identifiers handed out before the commit (`willCommit`), and an
/// honest answer to "does this asset exist?" (Full library access) or none (add-only access).
final class LockTestPhotos: ImportDestination {
    let kind: ImportDestinationKind = .photos
    let keepsStagedFiles = false
    let supportsBatch = true
    let library = LockTestLibrary()
    var cutter: LockCutter?
    /// What Photos does with a change in progress when the app is suspended: finish it, or report it
    /// interrupted (nothing of it committed).
    var finishesChangeWhenSuspended = true
    var canReadLibrary = true
    /// Waits before each change until this is true (or the run is cut).
    var waitUntil: (() -> Bool)?
    /// Called at the start of each change (for example: iOS ends background time here).
    var onBlockStart: (() async -> Void)?
    /// The first change of more than one item is committed and then reported as failed.
    var throwsAfterCommittingOnce = false
    private var thrownAfterCommit = false
    private let lock = NSLock()
    private var missingFile = false

    static let interrupted = NSError(domain: "PHPhotosErrorDomain", code: 3301,
                                     userInfo: [NSLocalizedDescriptionKey: "The operation was interrupted."])

    var sawMissingStagedFile: Bool {
        lock.lock()
        defer { lock.unlock() }
        return missingFile
    }

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)],
                                              willCommit: { _ in })
        guard let receipt = receipts[unit.id] else { throw ImportDeliveryError.noAsset }
        return receipt
    }

    /// Whether a cut stops this change before it is committed.
    private func stops(_ cut: Bool) -> Bool {
        guard cut, let cutter else { return false }
        switch cutter.kind {
        case .kill: return true
        case .suspend: return !finishesChangeWhenSuspended
        }
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        if let waitUntil {
            var rounds = 0
            while !waitUntil() && !(cutter?.isCut ?? false) && rounds < 4000 {
                try? await Task.sleep(nanoseconds: 1_000_000)
                await Task.yield()
                rounds += 1
            }
        }
        if let onBlockStart { await onBlockStart() }
        let ids = batch.map(\.unit.id)
        if stops(cutter?.tick("photos: block of \(ids.count) starts") == true) { throw LockTestPhotos.interrupted }
        for request in batch {
            for file in request.stagedFiles where !FileManager.default.fileExists(atPath: file.path) {
                lock.lock()
                missingFile = true
                lock.unlock()
                throw NSError(domain: "PHPhotosErrorDomain", code: 3303, userInfo: [NSLocalizedDescriptionKey: "Missing resource"])
            }
        }
        let identifiers = library.reserve(ids)
        willCommit(identifiers)
        if stops(cutter?.tick("photos: handed over, not committed") == true) { throw LockTestPhotos.interrupted }
        library.commit(identifiers)
        if throwsAfterCommittingOnce && !thrownAfterCommit && batch.count > 1 {
            thrownAfterCommit = true
            throw LockTestPhotos.interrupted
        }
        _ = cutter?.tick("photos: committed, receipts not returned")
        return identifiers.mapValues { ImportReceipt(assetIdentifier: $0, files: []) }
    }

    func assetExists(_ identifier: String) -> Bool? {
        canReadLibrary ? library.exists(identifier) : nil
    }
}

enum LockFiles {
    /// Copies a folder tree file by file (hidden files too); files that vanish meanwhile are skipped.
    static func copyTree(_ source: URL, to target: URL) {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        let entries = (try? fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for entry in entries {
            let destination = target.appendingPathComponent(entry.lastPathComponent)
            if (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                copyTree(entry, to: destination)
            } else if let data = try? Data(contentsOf: entry) {
                try? data.write(to: destination)
            }
        }
    }
}

// MARK: - Tests

final class ImportLockSurvivalTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Harness

    /// Three JPEGs, two RAW+JPEG pairs and a video: six units, eight files (synthetic bytes).
    private func makeCard() -> LockTestCard {
        let names = ["P1010001.JPG", "P1010002.JPG", "P1010002.ORF", "P1010003.JPG",
                     "P1010004.JPG", "P1010004.ORF", "P1010005.MP4", "P1010006.JPG"]
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let number = Int(name.dropFirst(4).prefix(4)) ?? index
            let data = Data(repeating: UInt8(index + 1), count: 300 + index * 7)
            let path = "DCIM/100OMSYS/" + name
            let item = ImportItem(id: path, filename: name, relativePath: path,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(number * 10)),
                                  modified: Date(timeIntervalSince1970: 1_700_000_000))
            items.append(item)
            files[item.id] = data
        }
        return LockTestCard(items: items, files: files)
    }

    private func makeEngine(_ root: URL, _ source: ImportSource, _ photos: LockTestPhotos) -> ImportEngine {
        ImportEngine(source: source, destination: photos,
                     journal: ImportJournal(directory: root.appendingPathComponent("journal")),
                     ledger: ImportLedger(fileURL: root.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: root.appendingPathComponent("log.txt")),
                     stagingRoot: root.appendingPathComponent("staging"),
                     freeSpace: { nil })
    }

    private func newRoot() -> URL {
        directory.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("app-0", isDirectory: true)
    }

    private func begin(_ root: URL, _ card: LockTestCard, _ photos: LockTestPhotos,
                       options: ImportOptions = ImportOptions()) throws -> (String, [ImportUnit]) {
        let units = ImportPlanner.units(for: card.items, options: options)
        XCTAssertEqual(units.count, 6)
        let state = try makeEngine(root, card, photos).begin(units: units, options: options)
        return (state.header.sessionID, units)
    }

    private func load(_ root: URL, _ sessionID: String) -> ImportSessionState? {
        ImportJournal(directory: root.appendingPathComponent("journal")).load(sessionID: sessionID)
    }

    private struct Attempt {
        /// nil: the app was killed, so nobody saw a summary.
        var summary: ImportRunSummary?
        /// What a fresh launch reads from the journal afterwards.
        var state: ImportSessionState
        var before: ImportSessionState
        /// Where the app's files are now (a kill continues from the copy taken at the cut).
        var root: URL
        var cutLabel: String?
        var cardFinishedCalls: Int
        var withCard: Bool
    }

    /// One run with fresh objects reading the journal from disk, as after a launch.
    private func attempt(_ root: URL, _ sessionID: String, units: [ImportUnit], card: LockTestCard, photos: LockTestPhotos,
                         mode: ImportPipelineMode, cut: LockCutter? = nil, withCard: Bool = true,
                         runUnits: [ImportUnit]? = nil, includeFailed: Bool = false, retryUncertain: Bool = false,
                         photosWaitsForCard: Bool = false,
                         flag: ImportCancelFlag = ImportCancelFlag(), holder: LockRunHolder = LockRunHolder(),
                         file: StaticString = #filePath, line: UInt = #line) async throws -> Attempt {
        let before = try XCTUnwrap(load(root, sessionID), "the journal can be read", file: file, line: line)
        let cardEnded = LockFlagBox()
        let finishedCalls = LockCounter()
        let killRoot = root.deletingLastPathComponent().appendingPathComponent("app-\(UUID().uuidString)", isDirectory: true)
        if let cut {
            let kind = cut.kind
            cut.onCut = {
                if kind == .kill { LockFiles.copyTree(root, to: killRoot) }
                flag.stop(.system)
                holder.cancel()
            }
        }
        card.cutter = cut
        photos.cutter = cut
        let gate = mode == .pipelined && (photosWaitsForCard || cut?.kind == .kill)
        if gate {
            photos.waitUntil = { cardEnded.isSet }
        } else {
            photos.waitUntil = nil
        }
        let source: ImportSource
        if withCard {
            source = card
        } else {
            source = StagedOnlyImportSource(id: card.id, displayName: card.displayName)
        }
        let engine = makeEngine(root, source, photos)
        let given = runUnits ?? units
        let task = Task { () async -> (ImportRunSummary, ImportSessionState) in
            await engine.run(state: before, units: given, includeFailed: includeFailed, mode: mode,
                             stagedOnly: !withCard, retryUncertain: retryUncertain, unlistedStayOnCard: true,
                             isCancelled: { flag.isSet }, stopRequest: { flag.stopRequest },
                             onProgress: { snapshot, _ in
                                 if snapshot.cardStageEnded { cardEnded.set() }
                             },
                             beforeUnit: { unit in _ = cut?.tick("app: starts \(unit.name)") },
                             afterUnit: { unit in _ = cut?.tick("app: done with \(unit.name)") },
                             onCardFinished: { _ = finishedCalls.increment() })
        }
        holder.set(task)
        let (summary, returned) = await task.value
        card.cutter = nil
        photos.cutter = nil
        photos.waitUntil = nil
        if let cut, cut.kind == .kill, cut.isCut {
            let relaunched = try XCTUnwrap(load(killRoot, sessionID), "the journal survives the kill", file: file, line: line)
            return Attempt(summary: nil, state: relaunched, before: before, root: killRoot, cutLabel: cut.cutLabel,
                           cardFinishedCalls: finishedCalls.value, withCard: withCard)
        }
        let reread = try XCTUnwrap(load(root, sessionID), file: file, line: line)
        XCTAssertEqual(reread.statuses, returned.statuses, "the journal on disk says what the run ended with", file: file, line: line)
        XCTAssertEqual(reread.stagedRecords, returned.stagedRecords, file: file, line: line)
        return Attempt(summary: summary, state: reread, before: before, root: root, cutLabel: cut?.cutLabel,
                       cardFinishedCalls: finishedCalls.value, withCard: withCard)
    }

    private func isDone(_ status: ImportUnitStatus) -> Bool {
        if case .done = status { return true }
        return false
    }

    private func isAlready(_ status: ImportUnitStatus) -> Bool {
        if case .alreadyImported = status { return true }
        return false
    }

    /// No lost photos, no duplicates, nothing marked failed that did not fail, copies intact.
    private func checkInvariants(_ attempt: Attempt, units: [ImportUnit], photos: LockTestPhotos, _ context: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let state = attempt.state
        let staging = attempt.root.appendingPathComponent("staging")
            .appendingPathComponent(ImportJournal.folderName(state.header.sessionID), isDirectory: true)
        XCTAssertFalse(photos.sawMissingStagedFile, "\(context): Photos was handed a copy that is gone", file: file, line: line)
        for unit in units {
            let inPhotos = photos.library.count(unit.id)
            XCTAssertLessThanOrEqual(inPhotos, 1, "\(context): \(unit.name) is in Photos \(inPhotos) times", file: file, line: line)
            var needsCopy = false
            switch state.status(of: unit.id) {
            case .done, .alreadyImported:
                XCTAssertEqual(inPhotos, 1, "\(context): \(unit.name) is recorded as imported but is not in Photos", file: file, line: line)
            case .pending:
                XCTAssertEqual(inPhotos, 0, "\(context): \(unit.name) is in Photos but still to do (it would be added twice)", file: file, line: line)
            case .staged:
                XCTAssertEqual(inPhotos, 0, "\(context): \(unit.name) is in Photos but still waits to be added", file: file, line: line)
                needsCopy = true
            case .delivering:
                // In a Photos change when the app ended: Resume asks Photos before adding it.
                needsCopy = true
            case .rawCheckPending, .inPhotosRAWUnconfirmed:
                XCTAssertEqual(inPhotos, 1, "\(context): \(unit.name) waits for its RAW check but is not in Photos", file: file, line: line)
                needsCopy = true
            case .failed(let reason):
                let uncertain = !photos.canReadLibrary && state.mayAlreadyBeInDestination.contains(unit.id)
                XCTAssertTrue(uncertain, "\(context): \(unit.name) was marked failed: \(reason)", file: file, line: line)
            case .skippedForSpace(let reason):
                XCTFail("\(context): \(unit.name) was skipped for space: \(reason)", file: file, line: line)
            }
            guard needsCopy else { continue }
            guard let record = state.stagedRecords[unit.id] else {
                XCTFail("\(context): \(unit.name) waits for Photos without a copy", file: file, line: line)
                continue
            }
            for staged in record.files {
                let url = staging.appendingPathComponent(staged.stagedPath)
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
                XCTAssertEqual(size, staged.size, "\(context): the copy of \(staged.filename) is gone or incomplete", file: file, line: line)
            }
        }
    }

    /// The summary says what this run did; unfinished work is never shown as a success.
    private func checkCounts(_ attempt: Attempt, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let summary = attempt.summary else { return }
        let before = attempt.before
        let after = attempt.state
        let ids = after.unitIDs
        let newlyDone = ids.filter { isDone(after.status(of: $0)) && !isDone(before.status(of: $0)) }.count
        let newlyAlready = ids.filter { isAlready(after.status(of: $0)) && !isAlready(before.status(of: $0)) }.count
        XCTAssertEqual(summary.imported, newlyDone, "\(context): imported count: \(summary.line)", file: file, line: line)
        XCTAssertEqual(summary.skippedAlreadyImported, newlyAlready, "\(context): already-imported count: \(summary.line)", file: file, line: line)
        let remaining = after.remaining(includingFailed: true).count
        if remaining > 0 {
            XCTAssertFalse(summary.isSuccess, "\(context): \(remaining) not done, but it looks like a success: \(summary.line)", file: file, line: line)
            if summary.failed.isEmpty && summary.skippedForSpace.isEmpty {
                XCTAssertTrue(summary.stopReason != nil || summary.leftOnCard > 0 || !summary.leftByDisconnect.isEmpty,
                              "\(context): \(remaining) still to do and the summary does not say why: \(summary.line)", file: file, line: line)
            }
        } else {
            XCTAssertNil(summary.stopReason, "\(context): \(summary.line)", file: file, line: line)
            XCTAssertTrue(summary.failed.isEmpty, "\(context): \(summary.line)", file: file, line: line)
        }
        if !attempt.withCard {
            let notCopied = before.remaining(includingFailed: false).filter { before.stagedRecords[$0] == nil }.count
            XCTAssertEqual(summary.leftOnCard, notCopied, "\(context): items still on the card: \(summary.line)", file: file, line: line)
        }
        if attempt.cardFinishedCalls > 0 {
            for id in ids {
                XCTAssertTrue(ImportCardStage.isOffTheCard(id, state: after),
                              "\(context): said the card could be removed while \(id) is only on it", file: file, line: line)
            }
        }
    }

    /// The card is connected again and nothing interrupts: everything ends in Photos exactly once.
    @discardableResult
    private func finishImport(_ last: Attempt, units: [ImportUnit], card: LockTestCard, photos: LockTestPhotos,
                              mode: ImportPipelineMode, _ context: String,
                              file: StaticString = #filePath, line: UInt = #line) async throws -> Attempt {
        let final = try await attempt(last.root, last.state.header.sessionID, units: units, card: card, photos: photos,
                                      mode: mode, file: file, line: line)
        checkInvariants(final, units: units, photos: photos, "\(context), last resume", file: file, line: line)
        checkCounts(final, "\(context), last resume", file: file, line: line)
        XCTAssertTrue(final.state.isComplete, "\(context): \(final.state.remaining(includingFailed: true).count) left after the last resume", file: file, line: line)
        XCTAssertTrue(final.state.canBeForgotten, "\(context): copies still kept after the last resume", file: file, line: line)
        for unit in units {
            XCTAssertEqual(photos.library.count(unit.id), 1, "\(context): \(unit.name) ended in Photos \(photos.library.count(unit.id)) times", file: file, line: line)
        }
        let staging = final.root.appendingPathComponent("staging")
            .appendingPathComponent(ImportJournal.folderName(final.state.header.sessionID), isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path), "\(context): the copies were not cleaned up", file: file, line: line)
        let recorded = ImportLedger(fileURL: final.root.appendingPathComponent("ledger.jsonl")).entries().count
        XCTAssertEqual(recorded, units.reduce(0) { $0 + $1.items.count }, "\(context): every file is recorded as imported once", file: file, line: line)
        return final
    }

    private func steps(of mode: ImportPipelineMode) async throws -> Int {
        let card = makeCard()
        let photos = LockTestPhotos()
        let root = newRoot()
        let (sessionID, units) = try begin(root, card, photos)
        let counter = LockCutter(cutAt: 0, kind: .suspend)
        let run = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: mode, cut: counter)
        XCTAssertTrue(run.state.isComplete, "an uncut run imports everything")
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
        return counter.steps
    }

    // MARK: Cut at every step boundary

    func testSuspendOrKillAtEveryStepOfBothStagesThenResume() async throws {
        let cuts: [(LockCutter.Kind, Bool)] = [(.suspend, true), (.suspend, false), (.kill, true)]
        var scenarios = 0
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            let total = try await steps(of: mode)
            XCTAssertGreaterThan(total, 20, "\(mode.rawValue): step boundaries counted")
            for (kind, finishes) in cuts {
                for cutAt in 1...(total + 1) {
                    let card = makeCard()
                    let photos = LockTestPhotos()
                    photos.finishesChangeWhenSuspended = finishes
                    let root = newRoot()
                    let (sessionID, units) = try begin(root, card, photos)
                    let cutter = LockCutter(cutAt: cutAt, kind: kind)
                    let first = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: mode, cut: cutter)
                    let context = "\(mode.rawValue), \(kind) at step \(cutAt) (\(first.cutLabel ?? "no cut"))"
                        + (kind == .suspend && !finishes ? ", Photos reports the change interrupted" : "")
                    checkInvariants(first, units: units, photos: photos, context)
                    checkCounts(first, context)
                    if kind == .suspend, first.cutLabel != nil, !first.state.isComplete {
                        XCTAssertEqual(first.summary?.stopReason, .systemPaused, "\(context): \(first.summary?.line ?? "")")
                    }
                    try await finishImport(first, units: units, card: card, photos: photos, mode: mode, context)
                    try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
                    scenarios += 1
                }
            }
        }
        XCTAssertGreaterThan(scenarios, 100)
    }

    func testFiveInterruptionsInARowOnTheSameSession() async throws {
        for seed in 0..<12 {
            let mode: ImportPipelineMode = seed % 2 == 0 ? .pipelined : .oneAtATime
            var options = ImportOptions()
            // Some sessions delete from the card afterwards: every copy is checked against a second read.
            options.deleteAfterImport = seed % 4 == 1
            let card = makeCard()
            let photos = LockTestPhotos()
            photos.finishesChangeWhenSuspended = seed % 3 != 0
            let root = newRoot()
            let (sessionID, units) = try begin(root, card, photos, options: options)
            let initial = try XCTUnwrap(load(root, sessionID))
            var last = Attempt(summary: nil, state: initial, before: initial,
                               root: root, cutLabel: nil, cardFinishedCalls: 0, withCard: true)
            let listing = Dictionary(card.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for round in 0..<5 {
                let kind: LockCutter.Kind = (seed + round) % 2 == 0 ? .suspend : .kill
                let cutAt = 1 + (seed * 7 + round * 11) % 25
                // The third time the card is not connected: only the copies already made go to Photos.
                let withCard = round != 2
                let runUnits = ImportResumeUnits.build(state: last.state, listed: withCard ? listing : [:], cardIsOpen: withCard).units
                last = try await attempt(last.root, sessionID, units: units, card: card, photos: photos, mode: mode,
                                         cut: LockCutter(cutAt: cutAt, kind: kind), withCard: withCard, runUnits: runUnits)
                let context = "seed \(seed) (\(mode.rawValue)), interruption \(round + 1): \(kind) at step \(cutAt) (\(last.cutLabel ?? "no cut"))"
                    + (withCard ? "" : ", card not connected")
                checkInvariants(last, units: units, photos: photos, context)
                checkCounts(last, context)
                // What the banner says matches what is left.
                let message = ImportSessionWording.interruptedMessage(last.state)
                let awaiting = last.state.stagedAwaitingIDs.count
                let needCard = last.state.remaining(includingFailed: false).count - awaiting
                if awaiting > 0 { XCTAssertTrue(message.contains(awaiting == 1 ? "1 of its items is already copied" : "\(awaiting.formatted()) of its items are already copied"), "\(context): \(message)") }
                if needCard > 0 {
                    let count = needCard == 1 ? "1 photo is" : "\(needCard.formatted()) photos are"
                    XCTAssertTrue(message.contains("\(count) still on the card"), "\(context): \(message)")
                } else {
                    XCTAssertFalse(message.contains("still on the card"), "\(context): \(message)")
                }
            }
            try await finishImport(last, units: units, card: card, photos: photos, mode: mode, "seed \(seed)")
            for item in card.items {
                let expected = options.deleteAfterImport ? 2 : 1
                XCTAssertGreaterThanOrEqual(card.reads(item.id), expected, "seed \(seed): \(item.filename) was read")
            }
        }
    }

    // MARK: The card goes away

    func testCardPulledMidCopyThenConnectedAgain() async throws {
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            let card = makeCard()
            // Three reads go through; the fourth stops halfway and the card is gone after that.
            card.isPresent = { $0 < 3 }
            let photos = LockTestPhotos()
            let root = newRoot()
            let (sessionID, units) = try begin(root, card, photos)
            let first = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: mode)
            let context = "\(mode.rawValue), card pulled"
            checkInvariants(first, units: units, photos: photos, context)
            checkCounts(first, context)
            let summary = try XCTUnwrap(first.summary)
            XCTAssertEqual(summary.stopReason, .sourceDisconnected, context)
            XCTAssertFalse(summary.cardFinished, context)
            XCTAssertEqual(first.cardFinishedCalls, 0, "\(context): never says the card can be removed")
            XCTAssertEqual(summary.imported, 2, "\(context): the two units read completely went to Photos")
            let notInPhotos = units.filter { photos.library.count($0.id) == 0 }.map(\.id)
            XCTAssertEqual(first.state.remaining(includingFailed: false), notInPhotos, "\(context): everything else stays to do, nothing marked failed")
            // The half-read file is not kept as if it were a copy.
            let staging = root.appendingPathComponent("staging").appendingPathComponent(ImportJournal.folderName(sessionID))
            for (index, unit) in units.enumerated() where first.state.stagedRecords[unit.id] == nil {
                XCTAssertFalse(FileManager.default.fileExists(atPath: staging.appendingPathComponent("\(index)").path),
                               "\(context): a partial copy of \(unit.name) was left behind")
            }
            let message = ImportSessionWording.interruptedMessage(first.state)
            XCTAssertTrue(message.contains("4 photos are still on the card"), "\(context): \(message)")

            card.isPresent = { _ in true }
            let final = try await finishImport(first, units: units, card: card, photos: photos, mode: mode, context)
            XCTAssertEqual(final.summary?.imported, 4, "\(context): exactly what was left")
            XCTAssertEqual(card.reads(units[0].primary.id), 1, "\(context): what was imported is not read again")
        }
    }

    func testCardGoneForOneReadThenBackCarriesOn() async throws {
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            let card = makeCard()
            card.isPresent = { $0 != 3 }
            let photos = LockTestPhotos()
            let root = newRoot()
            let (sessionID, units) = try begin(root, card, photos)
            let first = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: mode)
            let context = "\(mode.rawValue), card gone for one read"
            checkInvariants(first, units: units, photos: photos, context)
            checkCounts(first, context)
            let summary = try XCTUnwrap(first.summary)
            XCTAssertEqual(summary.imported, 5, context)
            XCTAssertEqual(summary.leftByDisconnect.map(\.cause), [.sourceDisconnected], context)
            XCTAssertTrue(summary.failed.isEmpty, "\(context): left to do, counted once (not also failed)")
            XCTAssertFalse(summary.isSuccess, context)
            XCTAssertEqual(first.state.remaining(includingFailed: false), [units[2].id], "\(context): left to do, not failed")
            XCTAssertEqual(first.state.status(of: units[2].id), .pending, context)
            let final = try await finishImport(first, units: units, card: card, photos: photos, mode: mode, context)
            XCTAssertEqual(final.summary?.imported, 1, context)
        }
    }

    // MARK: The card comes back with an empty or failing listing (the field report's last screens)

    /// The field report: "217 still need OM SYSTEM: connect it and tap Resume" while the card listed 0
    /// files; Resume then showed "0 imported." styled as a success. A listing that fails ends the
    /// same way (the import screen clears the grid before reading the card).
    func testResumeWhileTheCardListsNothingIsNotAFinishedImport() async throws {
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            let card = makeCard()
            let photos = LockTestPhotos()
            let root = newRoot()
            let (sessionID, units) = try begin(root, card, photos)
            // iOS paused the import as it started reading the third unit; nothing copied after it.
            let paused = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: mode,
                                           cut: LockCutter(kind: .suspend, where: { $0 == "card: start of P1010003.JPG" }),
                                           photosWaitsForCard: true)
            let context = "\(mode.rawValue), resumed while the card lists nothing"
            checkInvariants(paused, units: units, photos: photos, context)
            checkCounts(paused, context)
            let awaiting = paused.state.stagedAwaitingIDs.count
            let needCard = paused.state.remaining(includingFailed: false).count - awaiting
            XCTAssertEqual(needCard, 4, context)
            XCTAssertTrue(ImportSessionWording.interruptedMessage(paused.state).contains("4 photos are still on the card. Connect the card, then tap Resume."))

            // The card is open again but lists nothing (or its listing failed): Resume.
            let plan = ImportResumeUnits.build(state: paused.state, listed: [:], cardIsOpen: true)
            XCTAssertEqual(plan.units.count, awaiting, "\(context): only the copies already made")
            XCTAssertEqual(plan.unlisted.count, 4, context)
            let resumed = try await attempt(paused.root, sessionID, units: units, card: card, photos: photos, mode: mode,
                                            runUnits: plan.units)
            checkInvariants(resumed, units: units, photos: photos, context)
            checkCounts(resumed, context)
            let summary = try XCTUnwrap(resumed.summary)
            XCTAssertEqual(summary.imported, awaiting, context)
            XCTAssertEqual(summary.leftOnCard, 4, "\(context): \(summary.line)")
            XCTAssertFalse(summary.isSuccess, "\(context): \(summary.line)")
            XCTAssertNotNil(summary.stopReason, "\(context): \(summary.line)")
            XCTAssertTrue(summary.line.contains("4 still on the card"), "\(context): \(summary.line)")
            XCTAssertFalse(summary.cardFinished, context)
            XCTAssertEqual(resumed.cardFinishedCalls, 0, "\(context): never says the card can be removed")
            XCTAssertEqual(Set(resumed.state.remaining(includingFailed: false)), Set(plan.unlisted), "\(context): exactly those stay to do")
            XCTAssertEqual(ImportHistoryEntry(state: resumed.state, summary: summary, destination: "Photos").outcome, .stopped, context)

            // The listing is back: the rest goes in, once.
            let final = try await finishImport(resumed, units: units, card: card, photos: photos, mode: mode, context)
            XCTAssertEqual(final.summary?.imported, 4, context)
        }
    }

    func testResumeUnitsComeFromTheListingOrTheCopies() throws {
        let card = makeCard()
        let photos = LockTestPhotos()
        let root = newRoot()
        let (sessionID, units) = try begin(root, card, photos)
        var state = try XCTUnwrap(load(root, sessionID))
        // Unit 1 done, unit 2 copied, the rest still on the card.
        state.apply(.init(unitID: units[0].id, status: .done(assetIdentifier: "x")))
        let record = StagedUnitRecord(files: units[1].items.map { StagedFileRecord(item: $0, stagedPath: "1/\($0.filename)", sha256: nil) })
        state.apply(.init(unitID: units[1].id, status: .staged(record)))
        let listing = Dictionary(card.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let full = ImportResumeUnits.build(state: state, listed: listing, cardIsOpen: true)
        XCTAssertEqual(full.units.map(\.id), units.map(\.id))
        XCTAssertEqual(full.unlisted, [])

        let empty = ImportResumeUnits.build(state: state, listed: [:], cardIsOpen: true)
        XCTAssertEqual(empty.units.map(\.id), [units[1].id], "only the copy")
        XCTAssertEqual(empty.unlisted, units[2...].map(\.id))

        // A listing that has the JPEG of a pair but not its RAW yet: the pair is not built from half.
        var partial = listing
        partial[units[3].items[1].id] = nil
        let half = ImportResumeUnits.build(state: state, listed: partial, cardIsOpen: true)
        XCTAssertTrue(half.unlisted.contains(units[3].id))
        XCTAssertFalse(half.units.contains { $0.id == units[3].id })

        // Another card is open: its listing is not used.
        let other = ImportResumeUnits.build(state: state, listed: listing, cardIsOpen: false)
        XCTAssertEqual(other.units.map(\.id), [units[1].id])
        XCTAssertEqual(other.unlisted.count, 4)
    }

    // MARK: Resume with or without the card

    func testResumeWhenEverythingLeftIsAlreadyCopiedNeedsNoCard() async throws {
        let card = makeCard()
        let photos = LockTestPhotos()
        photos.finishesChangeWhenSuspended = false
        let root = newRoot()
        let (sessionID, units) = try begin(root, card, photos)
        // Everything is copied off the card; iOS suspends the app as the first Photos change starts.
        let paused = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: .pipelined,
                                       cut: LockCutter(kind: .suspend, where: { $0.hasPrefix("photos: block") }),
                                       photosWaitsForCard: true)
        checkInvariants(paused, units: units, photos: photos, "all copied")
        checkCounts(paused, "all copied")
        XCTAssertEqual(paused.state.stagedAwaitingIDs.count, 6, "every unit waits for Photos, none marked failed")
        XCTAssertEqual(paused.state.remaining(includingFailed: false).count, 6)
        let message = ImportSessionWording.interruptedMessage(paused.state)
        XCTAssertTrue(message.contains("6 of its items are already copied"), message)
        XCTAssertFalse(message.contains("still on the card"), message)

        let readsBefore = card.totalReads
        let resumed = try await attempt(paused.root, sessionID, units: units, card: card, photos: photos, mode: .pipelined,
                                        withCard: false,
                                        runUnits: ImportResumeUnits.build(state: paused.state, listed: [:], cardIsOpen: false).units)
        checkInvariants(resumed, units: units, photos: photos, "all copied, no card")
        checkCounts(resumed, "all copied, no card")
        let summary = try XCTUnwrap(resumed.summary)
        XCTAssertEqual(summary.imported, 6)
        XCTAssertEqual(summary.leftOnCard, 0)
        XCTAssertTrue(summary.isSuccess, summary.line)
        XCTAssertTrue(resumed.state.isComplete)
        XCTAssertEqual(card.totalReads, readsBefore, "the card was not needed")
    }

    func testResumeWhenSomeItemsAreStillOnlyOnTheCard() async throws {
        for mode in [ImportPipelineMode.oneAtATime, .pipelined] {
            let card = makeCard()
            let photos = LockTestPhotos()
            photos.finishesChangeWhenSuspended = false
            let root = newRoot()
            let (sessionID, units) = try begin(root, card, photos)
            let paused = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: mode,
                                           cut: LockCutter(kind: .suspend, where: { $0 == "card: middle of P1010004.JPG" }),
                                           photosWaitsForCard: true)
            let context = "\(mode.rawValue), some still on the card"
            checkInvariants(paused, units: units, photos: photos, context)
            checkCounts(paused, context)
            let awaiting = paused.state.stagedAwaitingIDs.count
            let remaining = paused.state.remaining(includingFailed: false).count
            let needCard = remaining - awaiting
            XCTAssertEqual(needCard, 3, "\(context): units 4 to 6 were never copied")
            XCTAssertEqual(remaining + units.filter { photos.library.count($0.id) == 1 }.count, 6, context)
            let message = ImportSessionWording.interruptedMessage(paused.state)
            XCTAssertTrue(message.contains("3 photos are still on the card"), "\(context): \(message)")
            if awaiting > 0 { XCTAssertTrue(message.contains(awaiting == 1 ? "1 of its items is already copied" : "\(awaiting.formatted()) of its items are already copied"), "\(context): \(message)") }

            // Without the card: exactly the copies go in, exactly the rest stays.
            let cardless = try await attempt(paused.root, sessionID, units: units, card: card, photos: photos, mode: mode,
                                             withCard: false,
                                             runUnits: ImportResumeUnits.build(state: paused.state, listed: [:], cardIsOpen: false).units)
            checkInvariants(cardless, units: units, photos: photos, "\(context), no card")
            checkCounts(cardless, "\(context), no card")
            let summary = try XCTUnwrap(cardless.summary)
            XCTAssertEqual(summary.imported, awaiting, "\(context): \(summary.line)")
            XCTAssertEqual(summary.leftOnCard, 3, "\(context): \(summary.line)")
            XCTAssertFalse(summary.isSuccess, "\(context): \(summary.line)")
            XCTAssertEqual(cardless.state.remaining(includingFailed: false).count, 3, context)

            // With the card: exactly the rest.
            let final = try await finishImport(cardless, units: units, card: card, photos: photos, mode: mode, context)
            XCTAssertEqual(final.summary?.imported, 3, context)
        }
    }

    // MARK: Kills inside the Photos change

    func testKillInsideThePhotosChangeWithAddOnlyAccessNeverAddsTwice() async throws {
        for label in ["photos: handed over, not committed", "photos: committed, receipts not returned"] {
            let card = makeCard()
            let photos = LockTestPhotos()
            photos.canReadLibrary = false
            let root = newRoot()
            let (sessionID, units) = try begin(root, card, photos)
            let killed = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: .oneAtATime,
                                           cut: LockCutter(kind: .kill, where: { $0 == label }))
            checkInvariants(killed, units: units, photos: photos, "killed at \(label)")
            XCTAssertEqual(killed.state.status(of: units[0].id), .delivering(assetIdentifier: "lock-asset-1"))
            let resumed = try await attempt(killed.root, sessionID, units: units, card: card, photos: photos, mode: .oneAtATime)
            checkInvariants(resumed, units: units, photos: photos, "after the kill at \(label)")
            checkCounts(resumed, "after the kill at \(label)")
            let summary = try XCTUnwrap(resumed.summary)
            XCTAssertEqual(summary.imported, 5)
            XCTAssertEqual(summary.failed.map(\.unitID), [units[0].id], "it may already be in Photos: never added again on its own")
            XCTAssertTrue(summary.failed.first?.reason.contains("may already be in Photos") == true)
            XCTAssertFalse(summary.isSuccess)
            XCTAssertLessThanOrEqual(photos.library.count(units[0].id), 1)
        }
    }

    func testKillAfterTheLedgerBeforeTheJournalLineIsNotAddedTwice() async throws {
        let card = makeCard()
        let photos = LockTestPhotos()
        let root = newRoot()
        let (sessionID, units) = try begin(root, card, photos)
        let killed = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: .oneAtATime,
                                       cut: LockCutter(kind: .kill, where: { $0 == "photos: committed, receipts not returned" }))
        // The app got as far as recording the first unit as imported, not as far as the journal line.
        let ledger = ImportLedger(fileURL: killed.root.appendingPathComponent("ledger.jsonl"))
        try ledger.append(units[0].items.map {
            ImportLedger.Entry(identity: $0.identity, importedAt: Date(), destination: .photos, assetIdentifier: "lock-asset-1")
        })
        let resumed = try await attempt(killed.root, sessionID, units: units, card: card, photos: photos, mode: .oneAtATime)
        checkInvariants(resumed, units: units, photos: photos, "ledger written, journal not")
        checkCounts(resumed, "ledger written, journal not")
        XCTAssertEqual(resumed.summary?.skippedAlreadyImported, 1)
        XCTAssertEqual(resumed.summary?.imported, 5)
        XCTAssertEqual(photos.library.count(units[0].id), 1)
        XCTAssertTrue(resumed.state.isComplete)
    }

    /// When Photos reports an error for a change it did commit (possible when the app is suspended
    /// inside the change; to confirm on a device), what landed is taken as added and only the rest
    /// is added again, item by item.
    func testChangeReportedAsFailedAfterItWasCommittedIsNotAddedTwice() async throws {
        let card = makeCard()
        let photos = LockTestPhotos()
        photos.throwsAfterCommittingOnce = true
        let root = newRoot()
        let (sessionID, units) = try begin(root, card, photos)
        let run = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: .pipelined,
                                    photosWaitsForCard: true)
        for unit in units {
            XCTAssertEqual(photos.library.count(unit.id), 1, "\(unit.name) is in Photos \(photos.library.count(unit.id)) times")
        }
        XCTAssertTrue(run.state.isComplete)
    }

    // MARK: Background time ends mid-batch

    func testBackgroundTimeEndingInsideAPhotosChangePausesCleanly() async throws {
        // (Photos finishes the change, the app is in the background), (Photos reports the change
        // interrupted, background), (the app is in front: the expiry must not stop the import).
        let variants: [(Bool, Bool)] = [(true, false), (false, false), (true, true)]
        for (finishes, appActive) in variants {
            let context = "Photos \(finishes ? "finishes" : "interrupts") the change, app \(appActive ? "in front" : "in the background")"
            let card = makeCard()
            let photos = LockTestPhotos()
            photos.finishesChangeWhenSuspended = finishes
            let root = newRoot()
            let (sessionID, units) = try begin(root, card, photos)
            let flag = ImportCancelFlag()
            let holder = LockRunHolder()
            let handle = LockTaskHandle()
            let parts = await MainActor.run { () -> (FakeTaskScheduler, ImportBackgroundActivity) in
                let scheduler = FakeTaskScheduler()
                let work = BackgroundWork(kind: .importing, scheduler: scheduler, isAppActive: { appActive },
                                          now: { Date() }, heartbeatInterval: 3600, bundleID: "example.app")
                work.log = { _ in }
                let activity = ImportBackgroundActivity(work: work)
                activity.onExpire = {
                    flag.stop(.system)
                    holder.cancel()
                }
                activity.start(title: "Importing from OM SYSTEM", subtitle: "6 items", totalBytes: 2_000)
                scheduler.submissions[0].launched(handle)
                return (scheduler, activity)
            }
            let blocks = LockCounter()
            photos.onBlockStart = {
                guard blocks.increment() == 1 else { return }
                // A cutter marks the change as hit by the suspension (Photos may then interrupt it).
                await MainActor.run { parts.0.submissions[0].expired(handle) }
            }
            let suspension = LockCutter(kind: .suspend, where: { $0.hasPrefix("photos: block") && flag.isSet })
            var cutter: LockCutter?
            if !appActive { cutter = suspension }
            let run = try await attempt(root, sessionID, units: units, card: card, photos: photos, mode: .pipelined,
                                        cut: cutter, photosWaitsForCard: true,
                                        flag: flag, holder: holder)
            photos.onBlockStart = nil
            await MainActor.run { parts.1.finish(success: false) }
            // An expiry is not a failure: completed with success so iOS never shows "Task failed"; an
            // import paused by iOS says paused and never fills the bar (never reads as done).
            XCTAssertEqual(handle.completions.first, true, "\(context): the system task is completed")
            XCTAssertEqual(handle.titles.last, appActive ? "Importing photos" : "Import paused", context)
            XCTAssertFalse(handle.showedFullBar, "\(context): never shown as done")
            checkInvariants(run, units: units, photos: photos, context)
            checkCounts(run, context)
            let summary = try XCTUnwrap(run.summary)
            if appActive {
                XCTAssertNil(flag.stopRequest, "\(context): not paused")
                XCTAssertTrue(run.state.isComplete, "\(context): \(summary.line)")
                XCTAssertTrue(summary.isSuccess, "\(context): \(summary.line)")
            } else {
                XCTAssertEqual(flag.stopRequest, .system, context)
                if !run.state.isComplete {
                    XCTAssertEqual(summary.stopReason, .systemPaused, "\(context): \(summary.line)")
                    XCTAssertTrue(summary.stopReason?.resumesAutomatically == true, context)
                }
                XCTAssertTrue(summary.failed.isEmpty, "\(context): nothing is marked failed: \(summary.line)")
                // The app is back: it carries on (the card is still connected).
                try await finishImport(run, units: units, card: card, photos: photos, mode: .pipelined, context)
            }
        }
    }

    @MainActor
    func testItemBackgroundTimeEndingPausesOnlyWithoutAContinuedTask() throws {
        // No continued task (before iOS 26, or the system refused it): iOS is about to suspend the app,
        // so the import pauses cleanly and its read in progress stays to do.
        let plain = ImportBackgroundActivity(work: BackgroundWork(kind: .importing, scheduler: nil, isAppActive: { false }))
        var handlers: [@MainActor () -> Void] = []
        var ended: [UIBackgroundTaskIdentifier] = []
        var paused = 0
        plain.beginTask = { _, expired in
            handlers.append(expired)
            return UIBackgroundTaskIdentifier(rawValue: handlers.count)
        }
        plain.endTask = { ended.append($0) }
        plain.onExpire = { paused += 1 }
        plain.beginItem("P1010001.JPG")
        XCTAssertEqual(handlers.count, 1)
        handlers[0]()
        XCTAssertEqual(paused, 1, "paused before iOS suspends the app")
        XCTAssertEqual(ended, [UIBackgroundTaskIdentifier(rawValue: 1)], "the task is ended")
        plain.beginItem("P1010002.JPG")
        plain.finish(success: false)
        XCTAssertEqual(ended.count, 2)

        // A continued task keeps the app running: the import goes on.
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .importing, scheduler: scheduler, isAppActive: { false },
                                  now: { Date() }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        let continued = ImportBackgroundActivity(work: work)
        var continuedHandlers: [@MainActor () -> Void] = []
        var continuedPaused = 0
        continued.beginTask = { _, expired in
            continuedHandlers.append(expired)
            return UIBackgroundTaskIdentifier(rawValue: 10 + continuedHandlers.count)
        }
        continued.endTask = { _ in }
        continued.onExpire = { continuedPaused += 1 }
        continued.start(title: "Importing from OM SYSTEM", subtitle: "6 items", totalBytes: 100)
        scheduler.submissions[0].launched(LockTaskHandle())
        continued.beginItem("P1010001.JPG")
        continuedHandlers[0]()
        XCTAssertEqual(continuedPaused, 0, "the continued task keeps it running")
        continued.finish(success: true)
    }

    // MARK: Counts

    func testARunThatAddsNothingIsNeverASuccess() {
        var summary = ImportRunSummary()
        XCTAssertFalse(summary.isSuccess, "0 imported.")
        XCTAssertEqual(summary.line, "0 imported.")
        summary.leftOnCard = 217
        summary.stopCause = .sourceDisconnected
        summary.stopReason = .sourceDisconnected
        XCTAssertFalse(summary.isSuccess)
        XCTAssertEqual(summary.line, "0 imported, 217 still on the card. Stopped: the card was disconnected.")

        var done = ImportRunSummary()
        done.imported = 3
        done.importedFiles = 3
        XCTAssertTrue(done.isSuccess)
        done.leftOnCard = 1
        XCTAssertFalse(done.isSuccess, "something is still on the card")

        var already = ImportRunSummary()
        already.skippedAlreadyImported = 4
        XCTAssertTrue(already.isSuccess, "everything was already imported")
        already.cancelled = true
        XCTAssertFalse(already.isSuccess)
    }
}
