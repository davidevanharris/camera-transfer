import Foundation
import CoreGraphics

/// A thread-safe stop flag (read from the importer's executor, set from the UI).
final class CullCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

/// Culled shots on a card or folder as an import source for the app's `ImportEngine`: the engine copies
/// (chunked, size-verified, cancellable), delivers to Photos with the importer's album choice, and
/// records every import in the shared import ledger, so the Import screen knows these files are in.
final class CullFilesImportSource: ImportSource {
    let id: String
    let displayName: String
    let kindLabel = "Folder"
    let supportsDelete = false
    private let urlByID: [String: URL]
    private let items: [ImportItem]

    init(root: URL, title: String, units: [ImportUnit], urls: [String: URL]) {
        id = "cull:" + root.standardizedFileURL.path
        displayName = title
        urlByID = urls
        items = units.flatMap(\.items)
    }

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] {
        progress(items.count)
        return items
    }

    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {}

    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? { nil }

    func metadata(for item: ImportItem) async -> ImportMetadata? { nil }

    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        guard let source = urlByID[item.id] else { throw ImportSourceError.unknownItem(item.filename) }
        let size = item.size
        let task = Task.detached(priority: .userInitiated) {
            try ChunkedFileCopier.copy(from: source, to: destination, expectedSize: size,
                                       isCancelled: { Task.isCancelled }, progress: progress)
        }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func delete(_ items: [ImportItem]) async -> ImportDeleteReport {
        ImportDeleteReport(deleted: [], failed: items.map { ($0.filename, ImportSourceError.deleteNotSupported.localizedDescription) })
    }
}

/// Drives the real `ImportEngine` one unit at a time, so the queue can consult culling decisions before
/// each unit. Uses its own journal (the Import screen's resumable session is left alone) and the shared
/// ledger (duplicate check: units already imported by the importer are skipped).
@MainActor
final class CullEngineImporter: CullUnitImporting {
    let engine: ImportEngine
    private var state: ImportSessionState?
    /// Where copies left by earlier culling imports go (Files, "Recovered imports").
    let documentsURL: URL
    /// How many files of earlier culling imports, never confirmed in Photos, `begin` moved to Files.
    private(set) var recoveredFromEarlier = 0

    /// Culling's own import journal (Application Support/Culling/ImportSession).
    static var journal: ImportJournal {
        ImportJournal(directory: CullStorage.directory.appendingPathComponent("ImportSession", isDirectory: true))
    }

    init(engine: ImportEngine, documentsURL: URL = LibraryStore.shared.documentsURL) {
        self.engine = engine
        self.documentsURL = documentsURL
    }

    /// Photos import of culled files with the importer's album choice.
    convenience init(source: CullFilesImportSource) {
        // Its own staging folder: a new culling session must never clear the Import screen's staged files.
        self.init(engine: ImportEngine(source: source, destination: PhotosImportDestination(), journal: CullEngineImporter.journal,
                                       stagingRoot: CullStorage.directory.appendingPathComponent("ImportStaging", isDirectory: true)))
    }

    /// Options for culling imports: into Photos, RAW + JPEG as one item, nothing deleted from the card.
    static func options() -> ImportOptions {
        var options = ImportOptions()
        options.what = .everything
        options.rawJPEG = .pairAsOne
        options.destination = .photos
        options.alsoKeepCopy = false
        options.deleteAfterImport = false
        return options
    }

    /// The card import's own storage (its journal folder and staging folder). Culling never clears these:
    /// `begin` below closes earlier sessions of ITS journal only. Tests point this at their own folders.
    nonisolated(unsafe) static var cardImportStores: () -> (journal: URL, staging: URL) = {
        (ImportJournal.shared.directory, ImportPaths.staging)
    }

    /// True when this importer's engine uses the card import's journal or staging folder (it never should:
    /// `init(source:)` gives culling its own). Then nothing is retired: a card import's session is never closed
    /// from here.
    private var usesCardImportStorage: Bool {
        let stores = CullEngineImporter.cardImportStores()
        func same(_ a: URL, _ b: URL) -> Bool { a.standardizedFileURL.path == b.standardizedFileURL.path }
        return same(engine.journal.directory, stores.journal) || same(engine.stagingRoot, stores.staging)
    }

    func begin(units: [ImportUnit]) throws {
        if usesCardImportStorage {
            engine.log.append("Culling import: this engine shares the card import's storage, so earlier import records are left as they are")
            state = try engine.begin(units: units, options: CullEngineImporter.options())
            return
        }
        // Culling keeps one session at a time. An earlier session's staged copies are files Photos never
        // confirmed (failed, rejected, the app ended); the card they came from may since have been
        // erased, so they can be the only copies: they are moved to Files, never deleted (audit M2).
        let retired = CullEngineImporter.retireEarlierSessions(journal: engine.journal, stagingRoot: engine.stagingRoot,
                                                               documents: documentsURL)
        recoveredFromEarlier = retired.recovered
        if retired.recovered > 0 || retired.sessions > 0 {
            engine.log.append("Culling import: \(retired.sessions) earlier culling import record(s) closed; "
                              + "\(retired.recovered) copied file(s) that never reached Photos moved to "
                              + "\(ImportStagingJanitor.recoveredFolderName).")
        }
        state = try engine.begin(units: units, options: CullEngineImporter.options())
    }

    /// Closes earlier culling sessions before a new one: their records are forgotten and every complete
    /// staged file is moved to `documents/Recovered imports/` (`ImportStagingJanitor.recoverOrphans`).
    /// Only partial copies (".part", ".verify-") are discarded. Returns the sessions closed and the files moved.
    static func retireEarlierSessions(journal: ImportJournal, stagingRoot: URL, documents: URL) -> (sessions: Int, recovered: Int) {
        let sessions = journal.sessionIDs().count
        journal.clear()
        let recovered = ImportStagingJanitor.recoverOrphans(stagingRoot: stagingRoot, referencedSessionIDs: [],
                                                            documents: documents)
        return (sessions, recovered)
    }

    /// Shown after the run when `begin` moved earlier copies to Files.
    var recoveredNote: String? {
        guard recoveredFromEarlier > 0 else { return nil }
        let files = recoveredFromEarlier == 1 ? "1 file" : "\(recoveredFromEarlier) files"
        return "\(files) copied by an earlier culling import never reached Photos. "
            + "\(recoveredFromEarlier == 1 ? "It was" : "They were") kept, not deleted: "
            + "\(AppIdentity.filesPath(ImportStagingJanitor.recoveredFolderName))."
    }

    func importUnit(_ unit: ImportUnit, isCancelled: @escaping () -> Bool,
                    bytes: @escaping (Int64) -> Void) async -> CullUnitOutcome {
        guard let current = state else { return .failed("The import was not started.") }
        let unitBytes = unit.totalSize
        let (summary, next) = await engine.run(state: current, units: [unit], isCancelled: isCancelled,
                                               onProgress: { snapshot, _ in
                                                   let done = min(unitBytes, snapshot.bytesDone)
                                                   DispatchQueue.main.async { bytes(done) }
                                               })
        state = next
        if summary.cancelled { return .cancelled }
        switch next.status(of: unit.id) {
        case .done(let asset): return .imported(assetIdentifier: asset)
        case .alreadyImported: return .alreadyImported
        case .skippedForSpace(let reason): return .skippedForSpace(reason)
        case .failed(let reason): return .failed(reason)
        case .pending: return .cancelled
        case .rawCheckPending(let asset), .inPhotosRAWUnconfirmed(let asset): return .imported(assetIdentifier: asset)
        case .staged, .delivering:
            // Copied, but Photos did not take it (for example access was turned off).
            return .failed(summary.failed.last?.reason ?? "It was copied but not added to Photos.")
        }
    }
}

/// "Already in Photos" before importing keepers: the importer's ledger, plus, when Full library access
/// is on, the Photos items at these files' times (`cardLibrary`, one bounded read: a photo another
/// device added through iCloud Photos is found without the whole-library index) and the whole-library
/// index (the same checks the Import screen makes).
enum CullImportDuplicates {
    static func checker(includeLibraryIndex: Bool, cardLibrary: [LibraryAssetRecord] = [],
                        indexRecords: () -> [LibraryAssetRecord] = { LibraryIndexStore.shared.records() }) -> ImportedChecker {
        var providers: [ImportedItemProvider] = [LedgerProvider(identities: ImportLedger.shared.identities(forImportTo: .photos))]
        if includeLibraryIndex {
            if !cardLibrary.isEmpty { providers.append(LibraryIndexProvider(records: cardLibrary)) }
            let records = indexRecords()
            if !records.isEmpty { providers.append(LibraryIndexProvider(records: records)) }
        }
        return ImportedChecker(providers: providers)
    }

    /// The Photos items whose times can match the files of `units` (`CardLibraryLookup`: one fetch
    /// bounded by their days, file names read only for the times that can match, never image data),
    /// off the main thread. Empty without Full library access (nothing is read, nothing is asked), and
    /// when Photos does not answer in `seconds`: the import then goes on as before.
    static func libraryRecords(for units: [ImportUnit], canRead: Bool = PhotoAccess.hasFullLibrary(), seconds: TimeInterval = 20,
                               fetch: @escaping @Sendable ([ClosedRange<Date>], @escaping (Date?) -> Bool) -> [LibraryAssetRecord]
                                   = { ranges, keep in CardLibraryLookup.live(ranges, keep: keep) }) async -> [LibraryAssetRecord] {
        guard canRead else { return [] }
        let items = units.flatMap(\.items)
        let ranges = CardLibraryLookup.ranges(for: items)
        guard !ranges.isEmpty else { return [] }
        let keep = CardLibraryLookup.timeFilter(for: items)
        let answered = await PhotosWatchdog.run(seconds: seconds) {
            await withCheckedContinuation { continuation in
                CardLibraryLookup.queue.async { continuation.resume(returning: fetch(ranges, keep)) }
            }
        }
        // Counts only: never file names or dates.
        ImportLog.shared.append(answered == nil
            ? "Culling import: Photos did not answer the library check in \(Int(seconds)) s; checked against this app's records only"
            : "Culling import: \(answered?.count ?? 0) Photos items at the times of \(units.count) photos")
        return answered ?? []
    }

    /// Units whose every file is already imported or in Photos, and the rest. When only some files
    /// of a shot are (its JPEG was imported earlier, its RAW never), the others still go in (finding 21).
    /// A match in Photos by name and time counts only at these files' own whole-hour offset (audit
    /// finding 2, as on the Import screen).
    static func split(_ units: [ImportUnit], checker: ImportedChecker) -> (new: [ImportUnit], already: [ImportUnit]) {
        let checker = checker.restrictingLibraryOffsets(to: units.flatMap(\.items))
        var new: [ImportUnit] = []
        var already: [ImportUnit] = []
        for unit in units {
            let missing = unit.items.filter { checker.reason(for: $0) == nil }
            if missing.isEmpty {
                already.append(unit)
            } else if missing.count == unit.items.count {
                new.append(unit)
            } else {
                new.append(ImportUnit(items: missing))
            }
        }
        return (new, already)
    }
}
