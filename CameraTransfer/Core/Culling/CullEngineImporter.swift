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

    /// Culling's own import journal (Application Support/Culling/ImportSession).
    static var journal: ImportJournal {
        ImportJournal(directory: CullStorage.directory.appendingPathComponent("ImportSession", isDirectory: true))
    }

    init(engine: ImportEngine) {
        self.engine = engine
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

    func begin(units: [ImportUnit]) throws {
        // Culling keeps one session at a time, as before: its imports never delete from the card, so
        // the card still holds anything an earlier culling import left staged.
        engine.journal.clear()
        let started = try engine.begin(units: units, options: CullEngineImporter.options())
        engine.removeUnreferencedStaging(except: started.header.sessionID)
        state = started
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
        case .rawCheckPending(let asset): return .imported(assetIdentifier: asset)
        case .staged, .delivering:
            // Copied, but Photos did not take it (for example access was turned off).
            return .failed(summary.failed.last?.reason ?? "It was copied but not added to Photos.")
        }
    }
}

/// "Already in Photos" before importing keepers: the importer's ledger, plus the whole-library index
/// when Full library access is on (the same checks the Import screen makes).
enum CullImportDuplicates {
    static func checker(includeLibraryIndex: Bool) -> ImportedChecker {
        var providers: [ImportedItemProvider] = [LedgerProvider(identities: ImportLedger.shared.identities(forImportTo: .photos))]
        if includeLibraryIndex {
            let records = LibraryIndexStore.shared.records()
            if !records.isEmpty { providers.append(LibraryIndexProvider(records: records)) }
        }
        return ImportedChecker(providers: providers)
    }

    /// Units whose every file is already imported or in Photos, and the rest. When only some files
    /// of a shot are (its JPEG was imported earlier, its RAW never), the others still go in (finding 21).
    static func split(_ units: [ImportUnit], checker: ImportedChecker) -> (new: [ImportUnit], already: [ImportUnit]) {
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
