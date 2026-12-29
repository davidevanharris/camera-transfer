import Foundation

// "Already imported?" and the resumable session journal.

/// Why an item counts as already imported.
enum ImportedReason: Equatable, Sendable {
    /// Recorded by this importer.
    case importedByImporter
    /// Recorded by the old "Import from card or USB" flow.
    case legacyCardImport
    /// Added to Photos by this app before (auto-transfer, camera download, RAW catch-up).
    case addedByApp
    /// The user deleted this shot's photo from Photos, which means "I don't want it".
    case deletedByUser
    /// Found in the Photos library itself (Full library access).
    case inPhotosLibrary

    var label: String {
        switch self {
        case .importedByImporter: return "Imported before"
        case .legacyCardImport: return "Imported before (card import)"
        case .addedByApp: return "Already added by this app"
        case .deletedByUser: return "You deleted this shot from Photos"
        case .inPhotosLibrary: return "Already in Photos"
        }
    }
}

/// A source of "already imported" knowledge. More providers can be plugged in without changing the
/// importer (the whole-library index is one).
protocol ImportedItemProvider {
    func importedReason(for item: ImportItem) -> ImportedReason?
}

struct ImportedChecker {
    var providers: [ImportedItemProvider]

    /// The same checker with every Photos-library provider narrowed to the time offsets of the card
    /// whose files are `items` (`LibraryIndexProvider.restricted(to:)`).
    func restrictingLibraryOffsets(to items: [ImportItem]) -> ImportedChecker {
        ImportedChecker(providers: providers.map { provider in
            (provider as? LibraryIndexProvider).map { $0.restricted(to: items) } ?? provider
        })
    }

    func reason(for item: ImportItem) -> ImportedReason? {
        for provider in providers {
            if let reason = provider.importedReason(for: item) { return reason }
        }
        return nil
    }
}

// MARK: - Providers

/// Items this importer recorded.
struct LedgerProvider: ImportedItemProvider {
    private(set) var index: [String: [ContentIdentity]]

    init(identities: [ContentIdentity]) {
        index = Dictionary(grouping: identities, by: \.bucket)
    }

    /// Adds identities recorded after the index was built.
    mutating func add(_ identities: [ContentIdentity]) {
        for identity in identities { index[identity.bucket, default: []].append(identity) }
    }

    func importedReason(for item: ImportItem) -> ImportedReason? {
        let identity = item.identity
        guard let candidates = index[identity.bucket] else { return nil }
        return candidates.contains { $0.matches(identity) } ? .importedByImporter : nil
    }
}

/// Keys written by the old card import (`CardImportHistory`, path + size + modification second).
struct LegacyCardImportProvider: ImportedItemProvider {
    let keys: Set<String>

    func importedReason(for item: ImportItem) -> ImportedReason? {
        guard let key = item.legacyCardKey else { return nil }
        return keys.contains(key) ? .legacyCardImport : nil
    }

    /// Every camera's history (the old flow kept one per camera). The app's own files are read once per run (see
    /// `LegacyCardImportCache`); a given `directory` is read each time.
    static func loadAll(directory: URL? = nil) -> LegacyCardImportProvider {
        guard let directory else { return LegacyCardImportCache.live.provider() }
        return read(directory: directory).provider
    }

    /// Every camera's file in `directory` (nil: the app's own). `complete` is false when a file is there but could
    /// not be read (a phone not unlocked since it started): its keys are then missing from `provider`.
    static func read(directory: URL?, readFile: (URL) -> ChangeLog.Snapshot = ChangeLog.readSnapshot)
        -> (provider: LegacyCardImportProvider, complete: Bool) {
        var keys: Set<String> = []
        var complete = true
        for camera in CameraModel.allCases {
            switch readFile(CardImportHistory(camera: camera, directory: directory).fileURL) {
            case .missing:
                break
            case .unreadable:
                complete = false
            case .data(let data):
                // A damaged file reads the same later: no keys, as before.
                if let list = try? JSONDecoder().decode([String].self, from: data) { keys.formUnion(list) }
            }
        }
        return (LegacyCardImportProvider(keys: keys), complete)
    }
}

/// The old card import's records, read once per run: nothing writes them any more, and reading and decoding every
/// camera's file each time the import screen rebuilt its "already imported" check ran on the main thread. Only a
/// read that saw every file (or found it missing) is kept: one made before the phone was first unlocked is tried
/// again at the next use, or the old imports would look new for the whole run and be imported again.
final class LegacyCardImportCache: @unchecked Sendable {
    static let live = LegacyCardImportCache(directory: nil)

    let directory: URL?
    private let readFile: (URL) -> ChangeLog.Snapshot
    private let lock = NSLock()
    private var cached: LegacyCardImportProvider?

    init(directory: URL?, readFile: @escaping (URL) -> ChangeLog.Snapshot = ChangeLog.readSnapshot) {
        self.directory = directory
        self.readFile = readFile
    }

    func provider() -> LegacyCardImportProvider {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let read = LegacyCardImportProvider.read(directory: directory, readFile: readFile)
        if read.complete { cached = read.provider }
        return read.provider
    }
}

/// Photos the app added before (`PhotoLinkStore`): auto-transfer, downloads, the old card import and
/// RAW catch-up all record the original file name and capture time there.
struct PhotoLinkProvider: ImportedItemProvider {
    private let byPrimaryName: [String: [PhotoLink]]
    private let byRAWName: [String: [PhotoLink]]
    private let byStem: [String: [PhotoLink]]

    init(links: [PhotoLink]) {
        byPrimaryName = Dictionary(grouping: links.filter { !$0.originalFilename.isEmpty }, by: { $0.originalFilename.uppercased() })
        byRAWName = Dictionary(grouping: links.filter { $0.rawFilename != nil }, by: { ($0.rawFilename ?? "").uppercased() })
        byStem = Dictionary(grouping: links, by: \.stem)
    }

    /// Same shot by time: known on both sides and within seconds (or two minutes for approximate
    /// times), also across whole-hour time-zone offsets. Never by day only (findings 6 and 7): a
    /// file name that repeats on another body or in another year must not hide a card file.
    static func timeMatches(_ link: PhotoLink, _ item: ImportItem) -> Bool {
        guard let time = link.captureTime else { return false }
        let tolerance: Int64 = (time.isApproximate || item.captureDate == nil) ? Int64(RawPairing.approximateTolerance) : 2
        return ContentIdentity.timesAgree(Int64(time.date.timeIntervalSince1970.rounded(.down)),
                                          Int64(item.sortDate.timeIntervalSince1970.rounded(.down)),
                                          tolerance: tolerance)
    }

    func importedReason(for item: ImportItem) -> ImportedReason? {
        let name = item.filename.uppercased()
        let direct = (byPrimaryName[name] ?? []) + (item.kind == .raw ? (byRAWName[name] ?? []) : [])
        if let link = direct.first(where: { PhotoLinkProvider.timeMatches($0, item) }) {
            return link.state == .deletedByUser ? .deletedByUser : .addedByApp
        }
        // The user deleted the shot's field JPEG: its RAW (and other siblings) are unwanted too.
        if let link = (byStem[item.stem] ?? []).first(where: { $0.state == .deletedByUser && PhotoLinkProvider.timeMatches($0, item) }) {
            _ = link
            return .deletedByUser
        }
        return nil
    }

    /// A RAW whose field JPEG is in Photos (sent in the field): RAW catch-up can pair it.
    func hasFieldJPEG(_ item: ImportItem) -> Bool {
        guard item.kind == .raw else { return false }
        return (byStem[item.stem] ?? []).contains {
            $0.state == .jpegOnly && PhotoLinkProvider.timeMatches($0, item)
        }
    }
}

// MARK: - Ledger

/// Every file this importer verified, as an append-only JSON-lines file
/// (Application Support/Importer/ledger.jsonl). One line per file; written right after each item.
final class ImportLedger: @unchecked Sendable {
    struct Entry: Codable, Sendable {
        var identity: ContentIdentity
        var importedAt: Date
        var destination: ImportDestinationKind
        var assetIdentifier: String?
        /// SHA-256 of the copy that went to the destination, when it was computed (always for RAW
        /// files): "Safe to format?" compares it with the card file (finding 11).
        var sha256: String? = nil
        /// Photos: read back after adding (false: sent with add-only access; nil: older records).
        var confirmed: Bool? = nil
        /// The unit's staged copy is no longer complete: its record is dropped, so the unit counts as
        /// only on the card (audit finding 4). Older records never carry it.
        var dropsStagedCopy: Bool? = nil
    }

    /// Which recorded destinations count as "imported before" for an import to `destination`: a
    /// Photos import only counts what went to Photos (items saved to Files are never hidden from it);
    /// Share is never an import.
    static func counts(_ entry: ImportDestinationKind, forImportTo destination: ImportDestinationKind) -> Bool {
        switch destination {
        case .photos: return entry == .photos
        case .appFolder, .share: return entry == .photos || entry == .appFolder
        }
    }

    let fileURL: URL
    private let lock = NSLock()
    private var cache: [Entry]?
    /// Entries whose write failed (for example the device was full). They count as imported for the
    /// rest of this launch (they are in `cache`), and are written with the next append or
    /// `saveUnsaved()`. The session journal keeps what is needed to write them after a relaunch
    /// (`restore(from:)`).
    private var unsaved: [Entry] = []
    /// Entries recorded in this launch while the file could not be read (`loadLocked`), so they still count as
    /// imported until it can be.
    private var recordedWhileUnreadable: [Entry] = []
    /// The duplicate-check index, built once and kept up to date on append (building it from the
    /// whole ledger for every engine run was a cost per unit for culling imports).
    private var providerCache: LedgerProvider?

    static let shared = ImportLedger(fileURL: ImportPaths.root.appendingPathComponent("ledger.jsonl"))

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func entries() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    func identities() -> [ContentIdentity] { entries().filter { $0.destination != .share }.map(\.identity) }

    /// Identities that count as imported for an import to `destination`.
    func identities(forImportTo destination: ImportDestinationKind) -> [ContentIdentity] {
        entries().filter { ImportLedger.counts($0.destination, forImportTo: destination) }.map(\.identity)
    }

    /// The duplicate index for an import to `destination` (Photos: Photos entries only).
    func provider(forImportTo destination: ImportDestinationKind) -> LedgerProvider {
        if destination == .photos { return LedgerProvider(identities: identities(forImportTo: .photos)) }
        return provider()
    }

    /// "Imported by this importer" index over the whole ledger (cached).
    func provider() -> LedgerProvider {
        lock.lock()
        defer { lock.unlock() }
        if let providerCache { return providerCache }
        let built = LedgerProvider(identities: loadLocked().filter { $0.destination != .share }.map(\.identity))
        // Kept only once the ledger was read (see `loadLocked`).
        if cache != nil { providerCache = built }
        return built
    }

    /// Writes `newEntries` (and any written earlier without success). When the write fails they still
    /// count as imported for the rest of this launch, are kept for the next try, and the error is thrown.
    func append(_ newEntries: [Entry]) throws {
        guard !newEntries.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var all = loadLocked()
        all.append(contentsOf: newEntries)
        // Not when the file could not be read: the whole ledger is read again next time.
        if cache != nil { cache = all } else { recordedWhileUnreadable.append(contentsOf: newEntries) }
        providerCache?.add(newEntries.filter { $0.destination != .share }.map(\.identity))
        unsaved.append(contentsOf: newEntries)
        try writeUnsavedLocked()
    }

    /// Whether some entries are known only in memory (their write failed).
    var hasUnsaved: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !unsaved.isEmpty
    }

    /// Tries again to write the entries whose write failed.
    func saveUnsaved() throws {
        lock.lock()
        defer { lock.unlock() }
        try writeUnsavedLocked()
    }

    private func writeUnsavedLocked() throws {
        guard !unsaved.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var data = Data()
        for entry in unsaved {
            data.append(try encoder.encode(entry))
            data.append(0x0A)
        }
        try JSONLines.append(data, to: fileURL)
        unsaved = []
    }

    /// The entries a session's journal proves were imported (done, with the file's record) that this
    /// ledger does not hold: an earlier write failed. Share is never an import.
    func missingEntries(for state: ImportSessionState, now: Date = Date()) -> [Entry] {
        let destination = state.header.options.destination
        guard destination != .share else { return [] }
        let known = LedgerProvider(identities: identities(forImportTo: destination))
        var entries: [Entry] = []
        for files in state.header.units {
            let unitID = files.joined(separator: "+")
            guard case .done(let asset) = state.status(of: unitID) else { continue }
            for fileID in files {
                guard let record = state.doneFileRecords[fileID] else { continue }
                let item = record.item
                guard known.importedReason(for: item) == nil else { continue }
                entries.append(Entry(identity: item.identity, importedAt: now, destination: destination,
                                     assetIdentifier: asset, sha256: record.copySHA256,
                                     confirmed: destination == .photos ? state.confirmedUnitIDs.contains(unitID) : true))
            }
        }
        return entries
    }

    /// Names of done units whose record this ledger lacks and whose files the journal does not describe
    /// (journals written before file details were kept with "done"): they cannot be recorded again, and
    /// the screen says so instead of letting them look new.
    func unrecordableUnitNames(for state: ImportSessionState) -> [String] {
        let destination = state.header.options.destination
        guard destination != .share else { return [] }
        let knownAssets = Set(entriesLocked().compactMap(\.assetIdentifier))
        var names: [String] = []
        for (index, files) in state.header.units.enumerated() {
            let unitID = files.joined(separator: "+")
            guard case .done(let asset) = state.status(of: unitID) else { continue }
            guard !files.allSatisfy({ state.doneFileRecords[$0] != nil }) else { continue }
            if let asset, knownAssets.contains(asset) { continue }
            names.append(index < state.header.unitNames.count ? state.header.unitNames[index] : unitID)
        }
        return names
    }

    private func entriesLocked() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    /// Writes what `missingEntries` finds. Throws when it cannot (the journal must then be kept).
    @discardableResult
    func restore(from state: ImportSessionState) throws -> Int {
        let missing = missingEntries(for: state)
        try append(missing)
        return missing.count
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        cache = []
        unsaved = []
        providerCache = nil
        recordedWhileUnreadable = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadLocked() -> [Entry] {
        if let cache { return cache }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let data: Data
        switch ChangeLog.readSnapshot(fileURL) {
        case .data(let contents): data = contents
        case .missing: data = Data()
        case .unreadable:
            // There but not readable yet (a phone locked since it started): not taken for "nothing imported" for
            // the rest of the launch; read again next time. What this launch records is kept with it.
            return recordedWhileUnreadable
        }
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        // With what could not be written yet (not in the file).
        let result: [Entry] = lines.compactMap { try? decoder.decode(Entry.self, from: Data($0)) } + unsaved
        cache = result
        recordedWhileUnreadable = []
        return result
    }
}

enum ImportPaths {
    static var root: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Importer", isDirectory: true)
    }

    /// Files copied off the card wait here until Photos confirms them. Application Support (not the
    /// temporary folder, which iOS may empty) so they survive the app being closed; excluded from
    /// backups.
    static var staging: URL {
        root.appendingPathComponent("Staging", isDirectory: true)
    }

    /// The old temporary staging folder (removed when a new import starts).
    static var legacyStaging: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ImportStaging", isDirectory: true)
    }

    static var shareStaging: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ImportShare", isDirectory: true)
    }
}

/// Append-only JSON-lines helpers. A torn last line (crash mid-write) is ignored when reading.
enum JSONLines {
    /// `sync`: flush to storage before returning (the journal and ledger; not the diagnostic log).
    /// `fullSync`: also ask the storage to flush its own cache (F_FULLFSYNC), for records that
    /// must survive the device losing power right after.
    static func append(_ data: Data, to url: URL, sync: Bool = true, fullSync: Bool = false) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: url.path) {
            fileManager.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            // The app may have ended in the middle of writing the last line: end that torn line first,
            // so this one is not glued to it and lost with it when the file is read.
            try handle.seek(toOffset: end - 1)
            let last = try handle.read(upToCount: 1)
            try handle.seekToEnd()
            if let last, last.first != 0x0A { try handle.write(contentsOf: Data([0x0A])) }
        }
        try handle.write(contentsOf: data)
        if sync { try handle.synchronize() }
        if fullSync { _ = fcntl(handle.fileDescriptor, F_FULLFSYNC) }
    }

    static func read(_ url: URL) -> [Data] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: 0x0A, omittingEmptySubsequences: true).map { Data($0) }
    }
}

// MARK: - Session journal (resume)

enum ImportUnitStatus: Codable, Equatable, Sendable {
    case pending
    case done(assetIdentifier: String?)
    case alreadyImported
    case skippedForSpace(String)
    case failed(String)
    /// Copied off the card into the app's staging folder (complete and verified); not in Photos yet.
    case staged(StagedUnitRecord)
    /// Handed to Photos in a change that may or may not have been committed (the app ended in
    /// between). Resume checks whether the asset exists before adding it again.
    case delivering(assetIdentifier: String?)
    /// In Photos (found under the identifier, right media type); a RAW+JPEG pair whose RAW is not
    /// checked yet. Not imported (never offered for deletion from the card), never added again;
    /// its staged copy stays until the check passes.
    case rawCheckPending(assetIdentifier: String)
    /// In Photos (the asset exists, its photo is there), but the RAW could not be confirmed after
    /// repeated checks. Counted as added to Photos; its staged copies are kept. Never added again by
    /// anything (Resume, Try Again, auto-resume): only a later RAW check can settle it.
    case inPhotosRAWUnconfirmed(assetIdentifier: String)

    var isFinished: Bool {
        switch self {
        case .done, .alreadyImported: return true
        case .pending, .skippedForSpace, .failed, .staged, .delivering, .rawCheckPending, .inPhotosRAWUnconfirmed: return false
        }
    }
}

/// One staged file: what the card listing said about it, where its copy is, and its checksum when
/// it was verified (needed before it may ever be deleted from the card).
struct StagedFileRecord: Codable, Equatable, Sendable {
    var id: String
    var filename: String
    var relativePath: String
    var kind: ImportMediaKind
    var size: Int64
    var captureDate: Date?
    var modified: Date?
    var cameraModelName: String?
    /// Path below the session's staging folder.
    var stagedPath: String
    /// SHA-256 of the copy, which matched a second read of the card (only with delete-from-card).
    var sha256: String?
    /// SHA-256 of the copy as read once (RAW files, or `sha256` when verified), for the ledger.
    var copySHA256: String?

    init(item: ImportItem, stagedPath: String, sha256: String?, copySHA256: String? = nil) {
        id = item.id
        filename = item.filename
        relativePath = item.relativePath
        kind = item.kind
        size = item.size
        captureDate = item.captureDate
        modified = item.modified
        cameraModelName = item.cameraModelName
        self.stagedPath = stagedPath
        self.sha256 = sha256
        self.copySHA256 = copySHA256 ?? sha256
    }

    var item: ImportItem {
        ImportItem(id: id, filename: filename, relativePath: relativePath, kind: kind, size: size,
                   captureDate: captureDate, modified: modified, cameraModelName: cameraModelName)
    }
}

/// The staged files of one unit (primary first), enough to add it to Photos without the card.
struct StagedUnitRecord: Codable, Equatable, Sendable {
    var files: [StagedFileRecord]

    var unit: ImportUnit { ImportUnit(items: files.map(\.item)) }
    var isVerified: Bool { !files.isEmpty && files.allSatisfy { $0.sha256 != nil } }
}

/// What the journal knows about one import session. Pure state; `apply` is the state machine.
struct ImportSessionState: Codable, Equatable, Sendable {
    struct Header: Codable, Equatable, Sendable {
        var sessionID: String
        var sourceID: String
        var sourceName: String
        var options: ImportOptions
        /// Unit ids in import order, each with the ids of its files.
        var units: [[String]]
        var unitNames: [String]
        var startedAt: Date
        /// The card's volume identity when the session started (volume UUID, else a fingerprint; nil
        /// when the source cannot tell). Delete-from-card requires the same card (finding 4).
        var sourceVolume: String? = nil
        /// Bytes of each unit (parallel to `units`), so the size of the import stays the same through
        /// every run and relaunch. nil for records written before this was kept.
        var unitBytes: [Int64]? = nil
        /// Capture time of each unit (parallel to `units`; the camera's clock stored as if it were UTC), so
        /// the list of photos only on the card can say when they were taken. nil for records written
        /// before this was kept; an entry is nil when the file had no capture or modification time.
        var unitCaptureDates: [Date?]? = nil
    }

    struct Event: Codable, Equatable, Sendable {
        var unitID: String
        var status: ImportUnitStatus
        /// With `.done` for Photos: the item was read back (existence, media type and, for a RAW+JPEG
        /// pair, its RAW resource). Only such units may ever be deleted from the card.
        var confirmed: Bool? = nil
        /// The unit's staged copy is no longer complete: its record is dropped, so the unit counts as
        /// only on the card (audit finding 4). Older records never carry it.
        var dropsStagedCopy: Bool? = nil
        /// With `.done` for the app's folder: where each file's copy went (file id -> path below the
        /// folder's root), so Delete from Card can check the copy is still there. Older records never
        /// carry it (their files then stay on the card).
        var deliveredFiles: [String: String]? = nil
    }

    var header: Header
    var statuses: [String: ImportUnitStatus] = [:]
    var cancelled = false
    /// Units whose files are in the staging folder (kept after a failed Photos attempt, so Try
    /// Again does not need the card; removed once the unit is done).
    var stagedRecords: [String: StagedUnitRecord] = [:]
    /// Done units whose copy matched a second read of the card by SHA-256 before it went to Photos.
    var checksumVerifiedUnitIDs: Set<String> = []
    /// What the card listing said about each file of a done unit when it was copied (size, dates,
    /// checksum), by file id. Delete-from-card compares the card's current file with it (finding 4).
    var doneFileRecords: [String: StagedFileRecord] = [:]
    /// Units handed to Photos in a change that may have been committed (the app ended inside it) and
    /// never confirmed either way. Try Again does not add them again (finding 12).
    var mayAlreadyBeInDestination: Set<String> = []
    /// Units recorded done with a read-back confirmation (`Event.confirmed`).
    var confirmedUnitIDs: Set<String> = []
    /// The newest Photos asset identifier journaled for each unit (never forgotten).
    var knownAssets: [String: String] = [:]
    /// App's folder: each done file's copy, as a path below the folder's root (`Event.deliveredFiles`).
    var deliveredFiles: [String: String] = [:]

    var unitIDs: [String] { header.units.map { $0.joined(separator: "+") } }

    mutating func apply(_ event: Event) {
        // Every Photos asset identifier ever journaled for a unit, so a unit that later failed or went
        // back to "to do" is never added again while its asset is in Photos.
        switch event.status {
        case .delivering(let asset?), .rawCheckPending(let asset), .inPhotosRAWUnconfirmed(let asset), .done(let asset?):
            knownAssets[event.unitID] = asset
        default: break
        }
        // A unit in Photos with its RAW unconfirmed only ever moves to done (RAW confirmed or saved to
        // Files) or is checked again: nothing else may put it back to "to do" or "failed".
        if case .inPhotosRAWUnconfirmed? = statuses[event.unitID] {
            switch event.status {
            case .done, .alreadyImported, .rawCheckPending, .inPhotosRAWUnconfirmed: break
            default: return
            }
        }
        // A finished unit never goes back to pending or failed.
        if let current = statuses[event.unitID], current.isFinished, !event.status.isFinished { return }
        switch event.status {
        case .staged(let record): stagedRecords[event.unitID] = record
        case .done:
            if event.confirmed == true { confirmedUnitIDs.insert(event.unitID) }
            if let delivered = event.deliveredFiles { deliveredFiles.merge(delivered) { _, new in new } }
            if let staged = stagedRecords[event.unitID] {
                if staged.isVerified { checksumVerifiedUnitIDs.insert(event.unitID) }
                for file in staged.files { doneFileRecords[file.id] = file }
            }
            stagedRecords[event.unitID] = nil
        case .alreadyImported: stagedRecords[event.unitID] = nil
        case .pending, .skippedForSpace, .failed, .rawCheckPending, .inPhotosRAWUnconfirmed: break
        case .delivering: mayAlreadyBeInDestination.insert(event.unitID)
        }
        switch event.status {
        case .staged, .done, .alreadyImported, .pending, .rawCheckPending, .inPhotosRAWUnconfirmed: mayAlreadyBeInDestination.remove(event.unitID)
        case .delivering, .failed, .skippedForSpace: break
        }
        statuses[event.unitID] = event.status
        if event.dropsStagedCopy == true { stagedRecords[event.unitID] = nil }
    }

    /// Staged units not finished yet (they can go to Photos without the card).
    var stagedPendingIDs: [String] {
        unitIDs.filter { stagedRecords[$0] != nil && !status(of: $0).isFinished }
    }

    func status(of unitID: String) -> ImportUnitStatus { statuses[unitID] ?? .pending }

    /// Units still to do when resuming (never the finished ones). Failed and skipped units are
    /// retried only when asked to.
    func remaining(includingFailed: Bool) -> [String] {
        unitIDs.filter { id in
            switch status(of: id) {
            case .pending, .staged, .delivering: return true
            case .failed, .skippedForSpace: return includingFailed
            case .done, .alreadyImported, .rawCheckPending, .inPhotosRAWUnconfirmed: return false
            }
        }
    }

    var isComplete: Bool { remaining(includingFailed: false).isEmpty }

    /// Pairs in Photos whose RAW could not be confirmed after repeated checks.
    var rawUnconfirmedIDs: [String] {
        unitIDs.filter { if case .inPhotosRAWUnconfirmed = status(of: $0) { return true } else { return false } }
    }

    /// Pairs in Photos whose RAW is pending or unconfirmed: their staged copies may hold the only RAW.
    var rawHeldIDs: [String] {
        unitIDs.filter {
            switch status(of: $0) {
            case .rawCheckPending, .inPhotosRAWUnconfirmed: return true
            default: return false
            }
        }
    }

    /// Files of `rawHeldIDs` in staging.
    var filesHeldForRAW: Int {
        rawHeldIDs.reduce(0) { $0 + (stagedRecords[$1]?.files.count ?? 0) }
    }

    /// Pairs in Photos whose RAW check is still to be done (`rawCheckPending`).
    var rawCheckPendingIDs: [String] {
        unitIDs.filter { if case .rawCheckPending = status(of: $0) { return true } else { return false } }
    }

    /// Whether the session's record may be forgotten: nothing left to do, no copy kept in the
    /// staging folder (a unit Photos rejected keeps its only copy there; finding 2) and no photo that
    /// exists only on the card. A unit that failed or was skipped with no copy on this device keeps
    /// the record: it is the only thing that still knows the photo is on the card, so the card
    /// warning and the Missing Photos list survive a relaunch. The record goes when the unit is
    /// imported or the person discards the import.
    var canBeForgotten: Bool {
        isComplete && stagedRecords.isEmpty && CardRemovalSafety.photosOnlyOnCard(self) == 0
    }

    /// Staged units that still go to Photos on Resume (not the failed ones, which wait for Try Again).
    var stagedAwaitingIDs: [String] {
        let remainingIDs = Set(remaining(includingFailed: false))
        return unitIDs.filter { stagedRecords[$0] != nil && remainingIDs.contains($0) }
    }

    /// Units that failed (for example Photos rejected them) but whose copy is kept in staging.
    var stagedFailedIDs: [String] {
        unitIDs.filter { id in
            guard stagedRecords[id] != nil else { return false }
            if case .failed = status(of: id) { return true }
            if case .skippedForSpace = status(of: id) { return true }
            return false
        }
    }

    /// Files whose only copy on this device is in the app's staging folder (not in Photos yet).
    /// Pairs whose RAW check is pending are counted apart (`filesAwaitingRAWCheck`).
    var filesOnlyInStaging: Int {
        stagedPendingIDs.filter { id in
            switch status(of: id) {
            case .rawCheckPending, .inPhotosRAWUnconfirmed: return false
            default: return true
            }
        }.reduce(0) { $0 + (stagedRecords[$1]?.files.count ?? 0) }
    }

    /// Staged files of pairs in Photos whose RAW is not checked yet (their RAW may exist only here).
    var filesAwaitingRAWCheck: Int {
        rawCheckPendingIDs.reduce(0) { $0 + (stagedRecords[$1]?.files.count ?? 0) }
    }

    /// File ids whose import was verified in this session (eligible for deletion from the card):
    /// confirmed by the destination (a Photos asset identifier for Photos) and, when the session was
    /// started with "Delete from the card", checksum-verified against a second read of the card.
    var verifiedFileIDs: Set<String> {
        var result: Set<String> = []
        for files in header.units {
            let id = files.joined(separator: "+")
            guard case .done(let asset) = status(of: id) else { continue }
            // Photos: only what was read back (with its RAW for a pair), never an item sent with
            // add-only access or found by existence, name or time alone.
            if header.options.destination == .photos && (asset == nil || !confirmedUnitIDs.contains(id)) { continue }
            if header.options.deleteAfterImport && !checksumVerifiedUnitIDs.contains(id) { continue }
            result.formUnion(files)
        }
        return result
    }
}

/// Persists import sessions: one folder per session (`<directory>/<session id>/`), its header written
/// atomically once, then one appended line per unit. Several unfinished sessions can coexist: starting
/// a new one never touches another's record (finding 3).
final class ImportJournal: @unchecked Sendable {
    /// Holds one sub-folder per session.
    let directory: URL
    /// The old single-session folder (header.json and events.jsonl directly inside); moved into
    /// `directory` the first time sessions are read.
    let legacyDirectory: URL?
    private let lock = NSLock()
    /// The session `record(_:)` writes to when no session id is given (the last one begun here).
    private var lastBegunID: String?

    static let shared = ImportJournal(directory: ImportPaths.root.appendingPathComponent("Sessions", isDirectory: true),
                                      legacyDirectory: ImportPaths.root.appendingPathComponent("Session", isDirectory: true))

    init(directory: URL, legacyDirectory: URL? = nil) {
        self.directory = directory
        self.legacyDirectory = legacyDirectory
    }

    private func sessionDirectory(_ sessionID: String) -> URL {
        directory.appendingPathComponent(ImportJournal.folderName(sessionID), isDirectory: true)
    }

    /// Session ids are UUIDs; anything else is made safe for a folder name.
    static func folderName(_ sessionID: String) -> String {
        let cleaned = sessionID.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
        return cleaned.isEmpty ? "session" : String(cleaned)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()

    /// Starts a session's record. Other sessions are left alone.
    func begin(_ header: ImportSessionState.Header) throws {
        lock.lock()
        defer { lock.unlock() }
        migrateLegacyLocked()
        let fileManager = FileManager.default
        let folder = sessionDirectory(header.sessionID)
        try? fileManager.removeItem(at: folder)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try ImportJournal.encoder.encode(header).write(to: folder.appendingPathComponent("header.json"), options: .atomic)
        lastBegunID = header.sessionID
    }

    /// Points a session at the same card under a new source id (its picked folder came back under another
    /// path). Only the header's source id and name change, written atomically; units, events and ids are
    /// untouched, so nothing is imported twice. Returns the session as now recorded, or nil when it is gone.
    @discardableResult
    func rebindSource(sessionID: String, to newSourceID: String, name: String) -> ImportSessionState? {
        lock.lock()
        defer { lock.unlock() }
        let folder = sessionDirectory(sessionID)
        let headerURL = folder.appendingPathComponent("header.json")
        guard var header = (try? Data(contentsOf: headerURL)).flatMap({ try? ImportJournal.decoder.decode(ImportSessionState.Header.self, from: $0) }) else {
            return nil
        }
        header.sourceID = newSourceID
        header.sourceName = name
        guard let data = try? ImportJournal.encoder.encode(header), (try? data.write(to: headerURL, options: .atomic)) != nil else {
            return nil
        }
        return loadLocked(folder: folder)
    }

    /// Appends one unit's new status to `sessionID`'s record (nil: the session last begun here, else
    /// the newest one on disk).
    func record(_ event: ImportSessionState.Event, sessionID: String? = nil) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let id = sessionID ?? lastBegunID ?? newestIDLocked() else {
            throw CocoaError(.fileNoSuchFile)
        }
        let folder = sessionDirectory(id)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("header.json").path) else {
            // Never recreate a session that was discarded.
            throw CocoaError(.fileNoSuchFile)
        }
        var data = try ImportJournal.encoder.encode(event)
        data.append(0x0A)
        try JSONLines.append(data, to: folder.appendingPathComponent("events.jsonl"))
    }

    /// Appends several units' statuses in ONE write, synced to storage before it returns (with
    /// `fullSync` also the storage's own cache, F_FULLFSYNC): a Photos change block's identifiers
    /// are all on disk before Photos commits it.
    func record(events: [ImportSessionState.Event], sessionID: String? = nil, fullSync: Bool = true) throws {
        guard !events.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let id = sessionID ?? lastBegunID ?? newestIDLocked() else {
            throw CocoaError(.fileNoSuchFile)
        }
        let folder = sessionDirectory(id)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("header.json").path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        var data = Data()
        for event in events {
            data.append(try ImportJournal.encoder.encode(event))
            data.append(0x0A)
        }
        try JSONLines.append(data, to: folder.appendingPathComponent("events.jsonl"), fullSync: fullSync)
    }

    /// The newest session (by start time), finished or not.
    func load() -> ImportSessionState? {
        loadAll().first
    }

    func load(sessionID: String) -> ImportSessionState? {
        lock.lock()
        defer { lock.unlock() }
        migrateLegacyLocked()
        return loadLocked(folder: sessionDirectory(sessionID))
    }

    /// Every recorded session, newest first.
    func loadAll() -> [ImportSessionState] {
        lock.lock()
        defer { lock.unlock() }
        migrateLegacyLocked()
        return allLocked()
    }

    /// Ids of every recorded session (their staging folders must be kept). Reads each session's header only: the
    /// same sessions `loadAll()` returns (a folder counts once its header reads), without decoding every event of
    /// every import, which ran on the main thread as the app started.
    func sessionIDs() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        migrateLegacyLocked()
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return Set(folders.compactMap { headerLocked(folder: $0)?.sessionID })
    }

    /// Forgets one session.
    func clear(sessionID: String) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: sessionDirectory(sessionID))
        if lastBegunID == sessionID { lastBegunID = nil }
    }

    /// Forgets every session.
    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: directory)
        if let legacyDirectory { try? FileManager.default.removeItem(at: legacyDirectory) }
        lastBegunID = nil
    }

    private func allLocked() -> [ImportSessionState] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { loadLocked(folder: $0) }
            .sorted { $0.header.startedAt > $1.header.startedAt }
    }

    private func newestIDLocked() -> String? {
        allLocked().first?.header.sessionID
    }

    private func headerLocked(folder: URL) -> ImportSessionState.Header? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("header.json")) else { return nil }
        return try? ImportJournal.decoder.decode(ImportSessionState.Header.self, from: data)
    }

    private func loadLocked(folder: URL) -> ImportSessionState? {
        guard let header = headerLocked(folder: folder) else { return nil }
        var state = ImportSessionState(header: header)
        for line in JSONLines.read(folder.appendingPathComponent("events.jsonl")) {
            if let event = try? ImportJournal.decoder.decode(ImportSessionState.Event.self, from: line) {
                state.apply(event)
            }
        }
        return state
    }

    /// Moves the old single-session record into its own folder (never drops it).
    private func migrateLegacyLocked() {
        guard let legacyDirectory else { return }
        let fileManager = FileManager.default
        let headerURL = legacyDirectory.appendingPathComponent("header.json")
        guard let data = try? Data(contentsOf: headerURL),
              let header = try? ImportJournal.decoder.decode(ImportSessionState.Header.self, from: data) else {
            return
        }
        let target = sessionDirectory(header.sessionID)
        guard !fileManager.fileExists(atPath: target.path) else { return }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fileManager.moveItem(at: legacyDirectory, to: target)
    }
}

// MARK: - Import log

/// Persistent, shareable import log (Application Support/Importer/import-log.txt), trimmed to ~1 MB.
final class ImportLog: @unchecked Sendable {
    static let shared = ImportLog(fileURL: ImportPaths.root.appendingPathComponent("import-log.txt"))

    let fileURL: URL
    private let lock = NSLock()
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func append(_ line: String) {
        append(lines: [line])
    }

    /// Several lines in one write (each write dirties at least a whole page of storage: a Photos block's
    /// "Imported" lines go together, not one write per photo).
    func append(lines: [String]) {
        guard !lines.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        let stamp = ImportLog.formatter.string(from: Date())
        let text = lines.map { stamp + "  " + $0 + "\n" }.joined()
        try? JSONLines.append(Data(text.utf8), to: fileURL, sync: false)
        if let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber,
           size.int64Value > 2_000_000,
           let data = try? Data(contentsOf: fileURL) {
            try? ImportLog.trimmed(data, keeping: 1_000_000).write(to: fileURL, options: .atomic)
        }
    }

    /// The last `keeping` bytes, from the first whole line on: a cut at an arbitrary byte could start inside
    /// a multi-byte character (·, …, curly quotes), and the strict decoder then read the whole log as empty.
    static func trimmed(_ data: Data, keeping: Int) -> Data {
        let tail = data.suffix(keeping)
        guard tail.count < data.count, let newline = tail.firstIndex(of: 0x0A) else { return Data(tail) }
        return Data(tail[tail.index(after: newline)...])
    }

    func lines(limit: Int = 2000) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        // Read leniently: trimming keeps the last megabyte by bytes, which can start inside a character (a name
        // with an accent); a strict UTF-8 read then failed and the whole log showed as empty.
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        return Array(text.split(separator: "\n").suffix(limit).map(String.init))
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
