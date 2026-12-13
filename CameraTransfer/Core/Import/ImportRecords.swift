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
    let index: [String: [ContentIdentity]]

    init(identities: [ContentIdentity]) {
        index = Dictionary(grouping: identities, by: \.bucket)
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

    /// Every camera's history (the old flow kept one per camera).
    static func loadAll(directory: URL? = nil) -> LegacyCardImportProvider {
        var keys: Set<String> = []
        for camera in CameraModel.allCases {
            keys.formUnion(CardImportHistory(camera: camera, directory: directory).importedKeys())
        }
        return LegacyCardImportProvider(keys: keys)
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

    static func timeMatches(_ link: PhotoLink, _ item: ImportItem) -> Bool {
        guard let time = link.captureTime else { return false }
        if time.isApproximate || item.captureDate == nil {
            return RawPairing.utcCalendar.isDate(time.date, inSameDayAs: item.sortDate)
        }
        guard let captured = item.captureDate else { return false }
        return ContentIdentity.timesAgree(Int64(time.date.timeIntervalSince1970.rounded(.down)),
                                          Int64(captured.timeIntervalSince1970.rounded(.down)),
                                          tolerance: 2)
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
    }

    let fileURL: URL
    private let lock = NSLock()
    private var cache: [Entry]?

    static let shared = ImportLedger(fileURL: ImportPaths.root.appendingPathComponent("ledger.jsonl"))

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func entries() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    func identities() -> [ContentIdentity] { entries().map(\.identity) }

    func append(_ newEntries: [Entry]) throws {
        guard !newEntries.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var all = loadLocked()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var data = Data()
        for entry in newEntries {
            data.append(try encoder.encode(entry))
            data.append(0x0A)
        }
        try JSONLines.append(data, to: fileURL)
        all.append(contentsOf: newEntries)
        cache = all
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        cache = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadLocked() -> [Entry] {
        if let cache { return cache }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let result: [Entry] = JSONLines.read(fileURL).compactMap { try? decoder.decode(Entry.self, from: $0) }
        cache = result
        return result
    }
}

enum ImportPaths {
    static var root: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Importer", isDirectory: true)
    }

    static var staging: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ImportStaging", isDirectory: true)
    }

    static var shareStaging: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ImportShare", isDirectory: true)
    }
}

/// Append-only JSON-lines helpers. A torn last line (crash mid-write) is ignored when reading.
enum JSONLines {
    static func append(_ data: Data, to url: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: url.path) {
            fileManager.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        try handle.synchronize()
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

    var isFinished: Bool {
        switch self {
        case .done, .alreadyImported: return true
        case .pending, .skippedForSpace, .failed: return false
        }
    }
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
    }

    struct Event: Codable, Equatable, Sendable {
        var unitID: String
        var status: ImportUnitStatus
    }

    var header: Header
    var statuses: [String: ImportUnitStatus] = [:]
    var cancelled = false

    var unitIDs: [String] { header.units.map { $0.joined(separator: "+") } }

    mutating func apply(_ event: Event) {
        // A finished unit never goes back to pending or failed.
        if let current = statuses[event.unitID], current.isFinished, !event.status.isFinished { return }
        statuses[event.unitID] = event.status
    }

    func status(of unitID: String) -> ImportUnitStatus { statuses[unitID] ?? .pending }

    /// Units still to do when resuming (never the finished ones). Failed and skipped units are
    /// retried only when asked to.
    func remaining(includingFailed: Bool) -> [String] {
        unitIDs.filter { id in
            switch status(of: id) {
            case .pending: return true
            case .failed, .skippedForSpace: return includingFailed
            case .done, .alreadyImported: return false
            }
        }
    }

    var isComplete: Bool { remaining(includingFailed: false).isEmpty }

    /// File ids whose import was verified in this session (eligible for deletion from the card).
    var verifiedFileIDs: Set<String> {
        var result: Set<String> = []
        for files in header.units {
            if case .done = status(of: files.joined(separator: "+")) { result.formUnion(files) }
        }
        return result
    }
}

/// Persists a session: header written atomically once, then one appended line per unit.
final class ImportJournal: @unchecked Sendable {
    let directory: URL
    private let lock = NSLock()

    static let shared = ImportJournal(directory: ImportPaths.root.appendingPathComponent("Session", isDirectory: true))

    init(directory: URL) {
        self.directory = directory
    }

    private var headerURL: URL { directory.appendingPathComponent("header.json") }
    private var eventsURL: URL { directory.appendingPathComponent("events.jsonl") }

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

    func begin(_ header: ImportSessionState.Header) throws {
        lock.lock()
        defer { lock.unlock() }
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try ImportJournal.encoder.encode(header).write(to: headerURL, options: .atomic)
    }

    func record(_ event: ImportSessionState.Event) throws {
        lock.lock()
        defer { lock.unlock() }
        var data = try ImportJournal.encoder.encode(event)
        data.append(0x0A)
        try JSONLines.append(data, to: eventsURL)
    }

    func load() -> ImportSessionState? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: headerURL),
              let header = try? ImportJournal.decoder.decode(ImportSessionState.Header.self, from: data) else {
            return nil
        }
        var state = ImportSessionState(header: header)
        for line in JSONLines.read(eventsURL) {
            if let event = try? ImportJournal.decoder.decode(ImportSessionState.Event.self, from: line) {
                state.apply(event)
            }
        }
        return state
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: directory)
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
        lock.lock()
        defer { lock.unlock() }
        let text = ImportLog.formatter.string(from: Date()) + "  " + line + "\n"
        try? JSONLines.append(Data(text.utf8), to: fileURL)
        if let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber,
           size.int64Value > 2_000_000,
           let data = try? Data(contentsOf: fileURL) {
            try? Data(data.suffix(1_000_000)).write(to: fileURL, options: .atomic)
        }
    }

    func lines(limit: Int = 2000) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        return Array(text.split(separator: "\n").suffix(limit).map(String.init))
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
