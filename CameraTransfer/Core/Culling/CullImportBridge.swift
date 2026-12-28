import Foundation

// The seam between culling decisions and an import queue ("Cull before import" and "Cull during
// import"). Culling owns the decisions; the importer asks, right before it copies a unit, whether to
// import it, and reports each unit it delivered so a later reject can be put in the Rejects album.
// Nothing here deletes anything: a reject that was already imported only goes into an album.

/// What culling says about one import unit.
enum CullImportVerdict: Equatable, Sendable {
    /// Import it (a keeper, or undecided while culling during import).
    case importUnit
    /// Leave it out: rejected (or, before import, not marked keep).
    case skip
    /// Culling does not know this unit (not on the card when it was scanned, or another camera).
    case notCulled
}

/// How decisions turn into verdicts.
enum CullImportMode: String, Codable, Sendable {
    /// Cull before import: only shots marked keep are imported.
    case keepersOnly
    /// Cull during import: everything is imported except shots already marked reject when their turn
    /// comes. Undecided shots are imported (the review may not have reached them yet).
    case allButRejects

    func verdict(for decision: CullDecision?) -> CullImportVerdict {
        guard let decision else { return self == .keepersOnly ? .skip : .notCulled }
        switch (self, decision) {
        case (.keepersOnly, .keep): return .importUnit
        case (.keepersOnly, _): return .skip
        case (.allButRejects, .reject): return .skip
        case (.allButRejects, _): return .importUnit
        }
    }
}

/// The protocol an import queue consults. Culling's own flows drive `ImportEngine` one unit at a time
/// through `CullImportQueue`. To let the Import screen's engine consult it too, `ImportEngine.run` would
/// need, inside its unit loop right after the "already imported" check:
///     if let feed = decisionFeed, await feed.verdict(for: unit) == .skip { record(unit, .skippedByCull); continue }
/// and after a successful delivery:
///     await decisionFeed?.unitImported(unit, assetIdentifier: receipt.assetIdentifier)
/// (a new optional `decisionFeed: CullDecisionFeed?` property and an `ImportUnitStatus.skippedByCull`
/// case that is not "finished", so a later run can still import it).
@MainActor
protocol CullDecisionFeed: AnyObject {
    /// Asked right before the unit's files are copied.
    func verdict(for unit: ImportUnit) -> CullImportVerdict
    /// Told after the unit was delivered (with its Photos asset when it went to Photos).
    func unitImported(_ unit: ImportUnit, assetIdentifier: String?)
}

/// Matches import files to culled shots: by the path below DCIM (the convention of card sources), then
/// by file name and size.
struct CullImportMatcher: Sendable {
    private var byPath: [String: CullContentID] = [:]
    private var byNameSize: [String: CullContentID] = [:]
    private var ambiguousNameSize: Set<String> = []

    init(items: [CullItem]) {
        for item in items {
            for file in item.files {
                byPath[CullImportMatcher.pathKey(file.relativePath)] = item.id
                let key = CullImportMatcher.nameSizeKey(file.filename, file.size)
                if let existing = byNameSize[key], existing != item.id {
                    ambiguousNameSize.insert(key)
                } else {
                    byNameSize[key] = item.id
                }
            }
        }
    }

    /// "DCIM/100OMSYS/P1.JPG" for "Card/DCIM/100omsys/p1.jpg" (from DCIM on, upper-cased); the whole
    /// path upper-cased when there is no DCIM folder.
    static func pathKey(_ relativePath: String) -> String {
        let parts = relativePath.split(separator: "/").map { $0.uppercased() }
        if let dcim = parts.firstIndex(of: "DCIM") {
            return parts[dcim...].joined(separator: "/")
        }
        return parts.joined(separator: "/")
    }

    static func nameSizeKey(_ filename: String, _ size: Int64) -> String {
        "\((filename as NSString).lastPathComponent.uppercased())|\(size)"
    }

    func cullID(for item: ImportItem) -> CullContentID? {
        if let id = byPath[CullImportMatcher.pathKey(item.relativePath)] { return id }
        let key = CullImportMatcher.nameSizeKey(item.filename, item.size)
        guard !ambiguousNameSize.contains(key) else { return nil }
        return byNameSize[key]
    }

    /// The shot a unit belongs to (its first matched file).
    func cullID(for unit: ImportUnit) -> CullContentID? {
        unit.items.lazy.compactMap { cullID(for: $0) }.first
    }
}

/// A feed backed by culling decisions (the session's, read live), remembering what was imported.
@MainActor
final class CullDecisionsFeed: CullDecisionFeed {
    let mode: CullImportMode
    private let matcher: CullImportMatcher
    private let decision: (CullContentID) -> CullDecision?
    /// Shot -> Photos asset, for everything imported in this run.
    private(set) var importedAssets: [CullContentID: String] = [:]
    private(set) var importedShots: Set<CullContentID> = []

    init(mode: CullImportMode, items: [CullItem], decision: @escaping (CullContentID) -> CullDecision?) {
        self.mode = mode
        self.matcher = CullImportMatcher(items: items)
        self.decision = decision
    }

    func verdict(for unit: ImportUnit) -> CullImportVerdict {
        guard let id = matcher.cullID(for: unit) else {
            return mode == .keepersOnly ? .skip : .notCulled
        }
        return mode.verdict(for: decision(id))
    }

    func unitImported(_ unit: ImportUnit, assetIdentifier: String?) {
        guard let id = matcher.cullID(for: unit) else { return }
        importedShots.insert(id)
        if let assetIdentifier { importedAssets[id] = assetIdentifier }
    }

    /// Imported shots the user has marked reject since: their assets belong in the Rejects album.
    func rejectedAfterImport() -> [String] {
        importedAssets.compactMap { id, asset in decision(id) == .reject ? asset : nil }.sorted()
    }
}

/// Keeps the "Cull – Rejects" album in step with rejects that were imported before they were rejected:
/// adds newly rejected assets, takes out those the user un-rejected (only ones this sync added).
struct CullLateRejectSync: Equatable, Sendable {
    /// Assets this sync has put in the album.
    private(set) var inAlbum: Set<String> = []

    /// What to add and remove so the album holds exactly `rejected` (of the assets this sync manages).
    mutating func plan(rejected: [String]) -> (add: [String], remove: [String]) {
        let target = Set(rejected)
        let add = target.subtracting(inAlbum).sorted()
        let remove = inAlbum.subtracting(target).sorted()
        return (add, remove)
    }

    mutating func applied(add: [String], remove: [String]) {
        inAlbum.formUnion(add)
        inAlbum.subtract(remove)
    }
}

/// Builds import units from culled shots (files on a card or folder): the JPEG first, then one RAW
/// (ORF preferred over ORI, as Photos keeps one RAW per item). Item ids are the paths below the source
/// root, the same convention the folder importer uses, so the import ledger recognises them.
enum CullImportPlanner {
    static func units(for items: [CullItem]) -> [ImportUnit] {
        items.compactMap { item in
            let files = CullActionPlanner.photosFiles(for: item)
            guard !files.isEmpty else { return nil }
            let importItems = files.map { file -> ImportItem in
                var importItem = ImportItem(id: file.relativePath,
                                            filename: file.filename,
                                            relativePath: file.relativePath,
                                            kind: file.role == .raw ? .raw : .photo,
                                            size: file.size,
                                            captureDate: item.captureDate,
                                            modified: file.modified,
                                            cameraModelName: item.cameraKey == "unknown" ? nil : item.cameraKey)
                if file.role == .jpeg {
                    importItem.pixelWidth = item.shot?.pixelWidth
                    importItem.pixelHeight = item.shot?.pixelHeight
                }
                return importItem
            }
            return ImportUnit(items: importItems)
        }
    }

    /// Files of each unit by item id (for the import source).
    static func urls(for items: [CullItem]) -> [String: URL] {
        var result: [String: URL] = [:]
        for item in items {
            for file in item.files { result[file.relativePath] = file.url }
        }
        return result
    }
}

/// Where the import queue is: counts for the progress line.
struct CullImportProgress: Equatable, Sendable {
    var total = 0
    /// Units handled (imported, skipped or failed).
    var done = 0
    var imported = 0
    var skippedByCull = 0
    var alreadyImported = 0
    var skippedForSpace = 0
    var failed: [String] = []
    var currentName = ""
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0
    var cancelled = false
    var finished = false

    var line: String {
        var parts = ["\(imported) imported"]
        if skippedByCull > 0 { parts.append("\(skippedByCull) rejected, not imported") }
        if alreadyImported > 0 { parts.append("\(alreadyImported) already imported") }
        if skippedForSpace > 0 { parts.append("\(skippedForSpace) skipped (space)") }
        if !failed.isEmpty { parts.append("\(failed.count) failed") }
        return parts.joined(separator: " · ")
    }
}

/// One unit's result from the importer.
enum CullUnitOutcome: Equatable, Sendable {
    case imported(assetIdentifier: String?)
    case alreadyImported
    case skippedForSpace(String)
    case failed(String)
    case cancelled
}

/// The import side the queue drives: the real `ImportEngine` in the app (`CullEngineImporter`), a
/// fake in tests.
@MainActor
protocol CullUnitImporting: AnyObject {
    func begin(units: [ImportUnit]) throws
    func importUnit(_ unit: ImportUnit, isCancelled: @escaping () -> Bool,
                    bytes: @escaping (Int64) -> Void) async -> CullUnitOutcome
}

/// Imports units one by one, asking the feed before each, so decisions made while it runs are applied
/// to every unit not copied yet.
@MainActor
final class CullImportQueue {
    let units: [ImportUnit]
    private let importer: CullUnitImporting
    private let feed: CullDecisionFeed

    init(units: [ImportUnit], importer: CullUnitImporting, feed: CullDecisionFeed) {
        self.units = units
        self.importer = importer
        self.feed = feed
    }

    func run(isCancelled: @escaping () -> Bool,
             progress: @escaping (CullImportProgress) -> Void,
             afterUnit: @escaping () async -> Void = {}) async -> CullImportProgress {
        var state = CullImportProgress(total: units.count, bytesTotal: units.reduce(0) { $0 + $1.totalSize })
        do {
            try importer.begin(units: units)
        } catch {
            state.failed.append(PlainError.line("The import could not start. Nothing was copied; the card is unchanged.", detail: error.localizedDescription))
            state.finished = true
            progress(state)
            return state
        }
        progress(state)
        for unit in units {
            if isCancelled() {
                state.cancelled = true
                break
            }
            let bytesBefore = state.bytesDone
            if feed.verdict(for: unit) == .skip {
                state.skippedByCull += 1
                state.done += 1
                state.bytesDone = bytesBefore + unit.totalSize
                progress(state)
                continue
            }
            state.currentName = unit.name
            progress(state)
            let unitName = unit.name
            let outcome = await importer.importUnit(unit, isCancelled: isCancelled) { bytes in
                // Late byte reports of a finished unit are ignored.
                guard state.currentName == unitName, !state.finished else { return }
                state.bytesDone = bytesBefore + bytes
                progress(state)
            }
            switch outcome {
            case .imported(let asset):
                state.imported += 1
                feed.unitImported(unit, assetIdentifier: asset)
            case .alreadyImported:
                state.alreadyImported += 1
            case .skippedForSpace:
                state.skippedForSpace += 1
            case .failed(let reason):
                state.failed.append("\(unit.name): \(reason)")
            case .cancelled:
                state.cancelled = true
            }
            state.currentName = ""
            if state.cancelled { break }
            state.done += 1
            state.bytesDone = bytesBefore + unit.totalSize
            progress(state)
            await afterUnit()
        }
        state.currentName = ""
        state.finished = true
        progress(state)
        return state
    }
}
