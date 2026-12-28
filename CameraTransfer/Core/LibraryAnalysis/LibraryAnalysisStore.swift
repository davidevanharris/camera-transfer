import Foundation
import SQLite3

// Where Library Analysis keeps what it found: one small SQLite file (the system library, no packages) in
// Application Support/LibraryAnalysis, one row per photo keyed by its local identifier and modification
// date, so a rerun only reads new or changed photos and a photo deleted from Photos drops out. Rows are
// written one photo at a time (write-ahead log, so a write is cheap), which means stopping the app at any
// moment loses at most the photo being read. Nothing is held in memory but the rows a query asks for.
//
// A file that cannot be opened, fails SQLite's quick check, or was written by another schema version is
// set aside (renamed, never deleted) and a fresh file is started: the analysis begins again rather than
// stopping the app.

/// What the planner needs about a stored photo.
struct LAStoredKey: Equatable, Sendable {
    var modified: Double
    var favorite: Bool
    var status: LAStatus
    var attempts: Int
}

final class LibraryAnalysisStore: @unchecked Sendable {
    static let schemaVersion: Int32 = 1
    static let fileName = "library.sqlite"

    /// Application Support/LibraryAnalysis.
    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LibraryAnalysis", isDirectory: true)
    }

    static let shared = LibraryAnalysisStore(directory: defaultDirectory)

    let directory: URL
    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }
    private let lock = NSLock()
    private var db: OpaquePointer?
    /// Files set aside because they could not be used (for the log and tests).
    private(set) var setAside: [URL] = []
    var log: (String) -> Void = { _ in }

    init(directory: URL) {
        self.directory = directory
        lock.lock()
        openLocked()
        lock.unlock()
    }

    deinit {
        if let db { sqlite3_close_v2(db) }
    }

    // MARK: Opening

    private func openLocked() {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        lastOpenAttempt = ProcessInfo.processInfo.systemUptime
        for attempt in 0..<2 {
            switch tryOpenLocked() {
            case .ok:
                return
            case .unavailable:
                // Not readable now (the phone not unlocked since it started, busy, out of memory or space): the
                // file is left as it is and opened again later. Setting it aside lost every result.
                closeLocked()
                log("Library Analysis: its store cannot be opened now; trying again later")
                return
            case .damaged:
                // Damaged or from another version: set it aside and start a fresh file (the second try cannot
                // meet the same file).
                closeLocked()
                moveAsideLocked(reason: attempt == 0 ? "unreadable" : "unreadable-again")
            }
        }
        log("Library Analysis: could not open its store; results are not saved this time")
    }

    private enum OpenResult { case ok, damaged, unavailable }

    /// When the last open was tried (uptime), so a store that could not be opened is tried again now and then.
    private var lastOpenAttempt: TimeInterval = 0

    /// The store could not be opened before: tries again, at most every few seconds.
    private func reopenIfNeededLocked() {
        guard db == nil, ProcessInfo.processInfo.systemUptime - lastOpenAttempt > 5 else { return }
        openLocked()
    }

    private static func isDamage(_ code: Int32) -> Bool {
        let primary = code & 0xFF
        return primary == SQLITE_CORRUPT || primary == SQLITE_NOTADB
    }

    /// `.ok` when the file is open, checked and has the current schema; `.damaged` only when SQLite says the file
    /// itself is bad (or it is another version's); `.unavailable` for anything else.
    private func tryOpenLocked() -> OpenResult {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let opened = sqlite3_open_v2(fileURL.path, &handle, flags, nil)
        guard opened == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            return Self.isDamage(opened) ? .damaged : .unavailable
        }
        db = handle
        sqlite3_busy_timeout(handle, 2000)
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(handle, "PRAGMA quick_check", -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else { return Self.isDamage(prepared) ? .damaged : .unavailable }
        let stepped = sqlite3_step(statement)
        let check = stepped == SQLITE_ROW ? sqlite3_column_text(statement, 0).map { String(cString: $0) } : nil
        sqlite3_finalize(statement)
        guard stepped == SQLITE_ROW else { return Self.isDamage(stepped) ? .damaged : .unavailable }
        guard check == "ok" else { return .damaged }
        guard let version = queryIntLocked("PRAGMA user_version") else { return .unavailable }
        if version != 0 && version != Int(Self.schemaVersion) {
            log("Library Analysis: store from another version (\(version)); starting again")
            return .damaged
        }
        _ = execLocked("PRAGMA journal_mode=WAL")
        _ = execLocked("PRAGMA synchronous=NORMAL")
        if version == 0 {
            guard execLocked(Self.createSQL), execLocked("PRAGMA user_version = \(Self.schemaVersion)") else { return .unavailable }
        }
        return .ok
    }

    private func closeLocked() {
        if let db { sqlite3_close_v2(db) }
        db = nil
    }

    private func moveAsideLocked(reason: String) {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: fileURL.path + suffix)
            guard fm.fileExists(atPath: source.path) else { continue }
            let target = directory.appendingPathComponent("library-\(reason)-\(stamp).sqlite\(suffix)")
            try? fm.removeItem(at: target)
            if (try? fm.moveItem(at: source, to: target)) != nil {
                if suffix.isEmpty { setAside.append(target) }
            } else {
                // Cannot rename (should not happen in our own folder): remove so a fresh file can start.
                try? fm.removeItem(at: source)
            }
        }
        log("Library Analysis: set aside a store that could not be used (\(reason))")
    }

    /// After an error that says the file is damaged: set it aside and start again.
    private func recoverIfCorruptLocked(_ code: Int32) {
        let primary = code & 0xFF
        guard primary == SQLITE_CORRUPT || primary == SQLITE_NOTADB else { return }
        closeLocked()
        moveAsideLocked(reason: "damaged")
        if tryOpenLocked() != .ok { closeLocked() }
    }

    static let columns = """
        id, modified, created, year, favorite, burst, burstRep, subtypes, width, height, status, attempts, exifState, \
        make, model, lens, focal, focal35, fnumber, exposure, iso, hour, aesthetics, source, utility, notLocalImage, \
        calmSide, calmFraction, tone, subject, slideScore, crop
        """

    static let createSQL = """
        CREATE TABLE IF NOT EXISTS photos (
            id TEXT PRIMARY KEY NOT NULL, modified REAL NOT NULL, created REAL, year INTEGER NOT NULL,
            favorite INTEGER NOT NULL DEFAULT 0, burst TEXT, burstRep INTEGER NOT NULL DEFAULT 0,
            subtypes INTEGER NOT NULL DEFAULT 0, width INTEGER NOT NULL DEFAULT 0, height INTEGER NOT NULL DEFAULT 0,
            status INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, exifState INTEGER NOT NULL DEFAULT 0,
            make TEXT, model TEXT, lens TEXT, focal REAL, focal35 REAL, fnumber REAL, exposure REAL, iso INTEGER, hour INTEGER,
            aesthetics REAL, source INTEGER NOT NULL DEFAULT 0, utility INTEGER NOT NULL DEFAULT 0,
            notLocalImage INTEGER NOT NULL DEFAULT 0, calmSide INTEGER NOT NULL DEFAULT 0, calmFraction REAL,
            tone INTEGER NOT NULL DEFAULT 0, subject REAL, slideScore REAL, crop REAL);
        CREATE INDEX IF NOT EXISTS photos_year ON photos(year);
        CREATE INDEX IF NOT EXISTS photos_aesthetics ON photos(aesthetics);
        CREATE INDEX IF NOT EXISTS photos_slide ON photos(slideScore);
        CREATE TABLE IF NOT EXISTS dismissed (id TEXT NOT NULL, kind INTEGER NOT NULL, PRIMARY KEY (id, kind));
        """

    // MARK: Low-level helpers (lock held)

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    @discardableResult
    private func execLocked(_ sql: String) -> Bool {
        reopenIfNeededLocked()
        guard let db else { return false }
        let code = sqlite3_exec(db, sql, nil, nil, nil)
        if code != SQLITE_OK {
            log("Library Analysis: store error \(code)")
            recoverIfCorruptLocked(code)
            return false
        }
        return true
    }

    private func queryTextLocked(_ sql: String) -> String? {
        guard let db else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }

    private func queryIntLocked(_ sql: String) -> Int? {
        guard let db else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(statement, 0))
    }

    /// Runs `sql` with `bind`, calling `row` for each result row. Returns false on an error.
    @discardableResult
    private func runLocked(_ sql: String, bind: (OpaquePointer) -> Void = { _ in },
                           row: (OpaquePointer) -> Bool = { _ in true }) -> Bool {
        reopenIfNeededLocked()
        guard let db else { return false }
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else {
            recoverIfCorruptLocked(prepared)
            return false
        }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                if !row(statement) { return true }
                continue
            }
            if code == SQLITE_DONE { return true }
            log("Library Analysis: store step error \(code)")
            recoverIfCorruptLocked(code)
            return false
        }
    }

    private static func bindText(_ s: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value { sqlite3_bind_text(s, index, value, -1, transient) } else { sqlite3_bind_null(s, index) }
    }

    private static func bindDouble(_ s: OpaquePointer, _ index: Int32, _ value: Double?) {
        if let value, value.isFinite { sqlite3_bind_double(s, index, value) } else { sqlite3_bind_null(s, index) }
    }

    private static func bindInt(_ s: OpaquePointer, _ index: Int32, _ value: Int?) {
        if let value { sqlite3_bind_int64(s, index, Int64(value)) } else { sqlite3_bind_null(s, index) }
    }

    private static func text(_ s: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(s, index) != SQLITE_NULL, let pointer = sqlite3_column_text(s, index) else { return nil }
        return String(cString: pointer)
    }

    private static func double(_ s: OpaquePointer, _ index: Int32) -> Double? {
        sqlite3_column_type(s, index) == SQLITE_NULL ? nil : sqlite3_column_double(s, index)
    }

    private static func int(_ s: OpaquePointer, _ index: Int32) -> Int? {
        sqlite3_column_type(s, index) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, index))
    }

    private static func bindRecord(_ s: OpaquePointer, _ r: LARecord, calendar: Calendar) {
        bindText(s, 1, r.stub.id)
        sqlite3_bind_double(s, 2, r.stub.modified.isFinite ? r.stub.modified : 0)
        bindDouble(s, 3, r.stub.created)
        sqlite3_bind_int64(s, 4, Int64(r.stub.year(calendar: calendar)))
        sqlite3_bind_int64(s, 5, r.stub.favorite ? 1 : 0)
        bindText(s, 6, r.stub.burstID)
        sqlite3_bind_int64(s, 7, r.stub.burstRepresentative ? 1 : 0)
        sqlite3_bind_int64(s, 8, Int64(r.stub.subtypes.rawValue))
        sqlite3_bind_int64(s, 9, Int64(max(0, r.stub.pixelWidth)))
        sqlite3_bind_int64(s, 10, Int64(max(0, r.stub.pixelHeight)))
        sqlite3_bind_int64(s, 11, Int64(r.status.rawValue))
        sqlite3_bind_int64(s, 12, Int64(max(0, r.attempts)))
        sqlite3_bind_int64(s, 13, Int64(r.exifState.rawValue))
        bindText(s, 14, r.exif.make)
        bindText(s, 15, r.exif.model)
        bindText(s, 16, r.exif.lens)
        bindDouble(s, 17, r.exif.focalLength)
        bindDouble(s, 18, r.exif.focalLength35)
        bindDouble(s, 19, r.exif.fNumber)
        bindDouble(s, 20, r.exif.exposureTime)
        bindInt(s, 21, r.exif.iso)
        bindInt(s, 22, r.exif.hour)
        bindDouble(s, 23, r.pixels.aesthetics)
        sqlite3_bind_int64(s, 24, Int64(r.pixels.source.rawValue))
        sqlite3_bind_int64(s, 25, r.pixels.isUtility ? 1 : 0)
        sqlite3_bind_int64(s, 26, r.pixels.notOnDevice ? 1 : 0)
        sqlite3_bind_int64(s, 27, Int64(r.pixels.slide?.side.rawValue ?? 0))
        bindDouble(s, 28, r.pixels.slide?.calmFraction)
        sqlite3_bind_int64(s, 29, Int64(r.pixels.slide?.tone.rawValue ?? 0))
        bindDouble(s, 30, r.pixels.slide?.subjectStrength)
        bindDouble(s, 31, r.slideScore)
        bindDouble(s, 32, r.exif.cropFactor)
    }

    private static func readRecord(_ s: OpaquePointer) -> LARecord {
        var stub = LAAssetStub(id: text(s, 0) ?? "", modified: double(s, 1) ?? 0)
        stub.created = double(s, 2)
        stub.favorite = int(s, 4) == 1
        stub.burstID = text(s, 5)
        stub.burstRepresentative = int(s, 6) == 1
        stub.subtypes = LASubtypes(rawValue: int(s, 7) ?? 0)
        stub.pixelWidth = int(s, 8) ?? 0
        stub.pixelHeight = int(s, 9) ?? 0
        var record = LARecord(stub: stub)
        record.status = LAStatus(rawValue: int(s, 10) ?? 0) ?? .pending
        record.attempts = int(s, 11) ?? 0
        record.exifState = LAExifState(rawValue: int(s, 12) ?? 0) ?? .noDetails
        record.exif = LAExif(make: text(s, 13), model: text(s, 14), lens: text(s, 15), focalLength: double(s, 16),
                             focalLength35: double(s, 17), fNumber: double(s, 18), exposureTime: double(s, 19),
                             iso: int(s, 20), hour: int(s, 21))
        record.pixels.aesthetics = double(s, 22)
        record.pixels.source = LAScoreSource(rawValue: int(s, 23) ?? 0) ?? .none
        record.pixels.isUtility = int(s, 24) == 1
        record.pixels.notOnDevice = int(s, 25) == 1
        let side = LACalmSide(rawValue: int(s, 26) ?? 0) ?? .none
        if side != .none, let fraction = double(s, 27) {
            record.pixels.slide = LASlideMeasure(side: side, calmFraction: fraction,
                                                 tone: LATextTone(rawValue: int(s, 28) ?? 0) ?? .light,
                                                 subjectStrength: double(s, 29) ?? 0)
        }
        record.slideScore = double(s, 30)
        record.exif.cropFactor = double(s, 31)
        return record
    }

    // MARK: Writing

    /// Saves one photo's result (replacing any earlier row).
    func save(_ record: LARecord, calendar: Calendar = .current) {
        lock.lock()
        defer { lock.unlock() }
        let placeholders = Array(repeating: "?", count: 32).joined(separator: ",")
        runLocked("INSERT OR REPLACE INTO photos (\(Self.columns)) VALUES (\(placeholders))",
                  bind: { Self.bindRecord($0, record, calendar: calendar) })
    }

    /// Marks a photo as started before anything is read from it: if the app is stopped while it runs, the
    /// row stays `pending` with one more attempt, so a photo that stops the app is not tried forever.
    /// Returns the attempts now counted for it (this one included).
    @discardableResult
    func markStarted(_ stub: LAAssetStub, calendar: Calendar = .current) -> Int {
        let previous = key(for: stub.id)
        var record = LARecord(stub: stub, status: .pending)
        record.attempts = (previous?.modified == stub.modified ? previous?.attempts ?? 0 : 0) + 1
        record.exifState = .noDetails
        save(record, calendar: calendar)
        return record.attempts
    }

    /// Changes the favorite flag without analysing again (favoriting does not change the pixels).
    func updateFavorite(_ id: String, favorite: Bool) {
        lock.lock()
        defer { lock.unlock() }
        runLocked("UPDATE photos SET favorite = ? WHERE id = ?", bind: { s in
            sqlite3_bind_int64(s, 1, favorite ? 1 : 0)
            Self.bindText(s, 2, id)
        })
    }

    /// Removes rows of `year` whose photo is no longer in that year of the library (deleted, or moved to
    /// another year by a date change: it is filed again there). Returns how many were removed.
    @discardableResult
    func removeMissing(year: Int, keeping ids: Set<String>) -> Int {
        lock.lock()
        defer { lock.unlock() }
        var stale: [String] = []
        runLocked("SELECT id FROM photos WHERE year = ?", bind: { sqlite3_bind_int64($0, 1, Int64(year)) }) { s in
            if let id = Self.text(s, 0), !ids.contains(id) { stale.append(id) }
            return true
        }
        guard !stale.isEmpty else { return 0 }
        execLocked("BEGIN")
        for id in stale {
            runLocked("DELETE FROM photos WHERE id = ?", bind: { Self.bindText($0, 1, id) })
        }
        execLocked("COMMIT")
        return stale.count
    }

    /// Removes rows of years the library no longer has.
    @discardableResult
    func removeYears(notIn years: Set<Int>) -> Int {
        lock.lock()
        defer { lock.unlock() }
        var stored: [Int] = []
        runLocked("SELECT DISTINCT year FROM photos", bind: { _ in }) { s in
            stored.append(Self.int(s, 0) ?? 0)
            return true
        }
        var removed = 0
        for year in stored where !years.contains(year) {
            runLocked("DELETE FROM photos WHERE year = ?", bind: { sqlite3_bind_int64($0, 1, Int64(year)) })
            removed += Int(db.map { sqlite3_changes($0) } ?? 0)
        }
        return removed
    }

    /// Forgets every result (Start Over). Dismissed suggestions are kept: the person said no to them.
    func removeAllResults() {
        lock.lock()
        defer { lock.unlock() }
        execLocked("DELETE FROM photos")
    }

    func dismiss(_ id: String, kind: LASuggestionKind) {
        lock.lock()
        defer { lock.unlock() }
        runLocked("INSERT OR IGNORE INTO dismissed (id, kind) VALUES (?, ?)", bind: { s in
            Self.bindText(s, 1, id)
            sqlite3_bind_int64(s, 2, Int64(kind.rawValue))
        })
    }

    // MARK: Reading

    func key(for id: String) -> LAStoredKey? {
        lock.lock()
        defer { lock.unlock() }
        var found: LAStoredKey?
        runLocked("SELECT modified, favorite, status, attempts FROM photos WHERE id = ?", bind: { Self.bindText($0, 1, id) }) { s in
            found = LAStoredKey(modified: Self.double(s, 0) ?? 0, favorite: Self.int(s, 1) == 1,
                                status: LAStatus(rawValue: Self.int(s, 2) ?? 0) ?? .pending, attempts: Self.int(s, 3) ?? 0)
            return false
        }
        return found
    }

    /// The stored keys of one year (a few dozen bytes per photo).
    func keys(year: Int) -> [String: LAStoredKey] {
        lock.lock()
        defer { lock.unlock() }
        var result: [String: LAStoredKey] = [:]
        runLocked("SELECT id, modified, favorite, status, attempts FROM photos WHERE year = ?",
                  bind: { sqlite3_bind_int64($0, 1, Int64(year)) }) { s in
            if let id = Self.text(s, 0) {
                result[id] = LAStoredKey(modified: Self.double(s, 1) ?? 0, favorite: Self.int(s, 2) == 1,
                                         status: LAStatus(rawValue: Self.int(s, 3) ?? 0) ?? .pending,
                                         attempts: Self.int(s, 4) ?? 0)
            }
            return true
        }
        return result
    }

    func record(_ id: String) -> LARecord? {
        lock.lock()
        defer { lock.unlock() }
        var found: LARecord?
        runLocked("SELECT \(Self.columns) FROM photos WHERE id = ?", bind: { Self.bindText($0, 1, id) }) { s in
            found = Self.readRecord(s)
            return false
        }
        return found
    }

    /// Every finished row, ordered by camera and time so bursts come together. Read a page at a time with
    /// the store free in between, and `body` runs outside the lock: the statistics take seconds on a large
    /// library, and a heart tap or "Not This One" on the main thread waited for all of it.
    func enumerateDone(pageSize: Int = 2_000, _ body: (LARecord) -> Void) {
        let order = "COALESCE(make, ''), COALESCE(model, ''), COALESCE(created, -1e300), id"
        var after: (make: String, model: String, created: Double, id: String)?
        while true {
            var page: [LARecord] = []
            let cursor = after
            let condition = cursor == nil ? "" : " AND (\(order)) > (?, ?, ?, ?)"
            lock.lock()
            runLocked("SELECT \(Self.columns) FROM photos WHERE status = 1\(condition) ORDER BY \(order) LIMIT \(max(1, pageSize))",
                      bind: { s in
                          guard let cursor else { return }
                          Self.bindText(s, 1, cursor.make)
                          Self.bindText(s, 2, cursor.model)
                          sqlite3_bind_double(s, 3, cursor.created)
                          Self.bindText(s, 4, cursor.id)
                      }) { s in
                page.append(Self.readRecord(s))
                return true
            }
            lock.unlock()
            page.forEach(body)
            guard page.count >= max(1, pageSize), let last = page.last else { return }
            after = (last.exif.make ?? "", last.exif.model ?? "", last.stub.created ?? -1e300, last.stub.id)
        }
    }

    /// The best-scoring photos that are not favorites (candidates for suggested favorites).
    func favoriteCandidates(limit: Int) -> [LARecord] {
        query("SELECT \(Self.columns) FROM photos WHERE status = 1 AND favorite = 0 AND utility = 0 AND aesthetics IS NOT NULL "
              + "AND (subtypes & 33) = 0 AND id NOT IN (SELECT id FROM dismissed WHERE kind = 0) "
              + "ORDER BY aesthetics DESC LIMIT ?", limit: limit)
    }

    /// The best slide backgrounds.
    func slideCandidates(limit: Int) -> [LARecord] {
        query("SELECT \(Self.columns) FROM photos WHERE status = 1 AND slideScore IS NOT NULL "
              + "AND id NOT IN (SELECT id FROM dismissed WHERE kind = 1) ORDER BY slideScore DESC LIMIT ?", limit: limit)
    }

    private func query(_ sql: String, limit: Int) -> [LARecord] {
        lock.lock()
        defer { lock.unlock() }
        var result: [LARecord] = []
        runLocked(sql, bind: { sqlite3_bind_int64($0, 1, Int64(max(0, limit))) }) { s in
            result.append(Self.readRecord(s))
            return true
        }
        return result
    }

    /// Counts for the progress line. `analysed` counts finished and failed photos (both are done with).
    func counts() -> (analysed: Int, notOnDevice: Int, failed: Int, rows: Int) {
        lock.lock()
        defer { lock.unlock() }
        var result = (analysed: 0, notOnDevice: 0, failed: 0, rows: 0)
        runLocked("SELECT COUNT(*), SUM(status = 1 OR status = 2), SUM(status = 1 AND exifState = 1), SUM(status = 2) FROM photos", bind: { _ in }) { s in
            result.rows = Self.int(s, 0) ?? 0
            result.analysed = Self.int(s, 1) ?? 0
            result.notOnDevice = Self.int(s, 2) ?? 0
            result.failed = Self.int(s, 3) ?? 0
            return false
        }
        return result
    }

    func dismissedCount(kind: LASuggestionKind) -> Int {
        lock.lock()
        defer { lock.unlock() }
        var count = 0
        runLocked("SELECT COUNT(*) FROM dismissed WHERE kind = ?", bind: { sqlite3_bind_int64($0, 1, Int64(kind.rawValue)) }) { s in
            count = Self.int(s, 0) ?? 0
            return false
        }
        return count
    }
}

/// Which list a "Not this one" belongs to.
enum LASuggestionKind: Int, Sendable {
    case favorite = 0
    case slide = 1
}

// MARK: - Run state file

/// run.json beside the store: the run's phase and counts, written atomically after every chunk. A file that
/// cannot be read or has another schema is set aside and a fresh state starts (the store keeps the results,
/// so nothing already analysed is lost).
final class LibraryAnalysisRunStore: @unchecked Sendable {
    static let shared = LibraryAnalysisRunStore(directory: LibraryAnalysisStore.defaultDirectory)

    let fileURL: URL
    private let lock = NSLock()
    private(set) var setAside: [URL] = []

    init(directory: URL) {
        fileURL = directory.appendingPathComponent("run.json")
    }

    func load() -> LARunState {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    private func loadLocked() -> LARunState {
        guard let data = try? Data(contentsOf: fileURL) else { return LARunState() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let state = try? decoder.decode(LARunState.self, from: data), state.schema == LARunState.currentSchema {
            return state
        }
        let target = fileURL.deletingLastPathComponent()
            .appendingPathComponent("run-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.removeItem(at: target)
        if (try? FileManager.default.moveItem(at: fileURL, to: target)) != nil {
            setAside.append(target)
        } else {
            try? FileManager.default.removeItem(at: fileURL)
        }
        return LARunState()
    }

    func save(_ state: LARunState) {
        lock.lock()
        defer { lock.unlock() }
        saveLocked(state)
    }

    private func saveLocked(_ state: LARunState) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(state) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Reads, changes and writes under one lock.
    @discardableResult
    func update(_ change: (inout LARunState) -> Void) -> LARunState {
        lock.lock()
        defer { lock.unlock() }
        var state = loadLocked()
        change(&state)
        saveLocked(state)
        return state
    }
}
