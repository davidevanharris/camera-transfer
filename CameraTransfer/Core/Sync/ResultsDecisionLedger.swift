import Foundation

/// When each keep / reject mark was made or taken back (set to undecided), and by which install, for results sync. Cull's own decisions file
/// keeps only the mark; this keeps its time beside it (Application Support/ResultsSync/ledger.json, on this
/// device only, keyed like the decisions file). A mark's time is appended to ledger.changes.jsonl (`ChangeLog`)
/// instead of rewriting every mark's time; the file is written whole again once that log has grown.
///
/// Times come from a hybrid clock: a new mark is stamped with the later of this device's clock and one
/// millisecond past the latest time this device has seen in any mark, its own or another device's. So a mark
/// made after a mark from another device arrived always wins over it, even when this device's clock is
/// behind (clock skew), and marks from one device keep their order.
final class ResultsDecisionLedger: @unchecked Sendable {
    struct Stamp: Codable, Equatable, Sendable {
        var at: Int64
        var by: String
    }

    private struct Contents: Codable {
        var version = 1
        var stamps: [String: Stamp] = [:]
        var highWater: Int64 = 0
        var seeded = false
    }

    /// One change in the log: a shot's time (`k` and `s`), a shot's time forgotten (`k` alone), the latest time
    /// seen (`h`).
    private struct LogLine: Codable {
        var k: String?
        var s: Stamp?
        var h: Int64?
    }

    static let shared = ResultsDecisionLedger()

    let fileURL: URL
    /// Changes since `fileURL` was written, one line each.
    let logURL: URL
    let device: String
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var contents: Contents?
    private let writeQueue = DispatchQueue(label: "ResultsDecisionLedger.write", qos: .utility)
    private var observer: NSObjectProtocol?
    /// Write queue only: the two files' sizes (nil: not looked at yet), and whether the whole file must be written
    /// with the next write (an append failed).
    private var logBytes: Int?
    private var snapshotBytes: Int?
    private var needsSnapshot = false

    static var directory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("ResultsSync", isDirectory: true)
    }

    init(directory: URL? = nil, device: String = ResultsInstallID.current(), now: @escaping @Sendable () -> Date = { Date() }) {
        fileURL = (directory ?? ResultsDecisionLedger.directory).appendingPathComponent("ledger.json")
        logURL = (directory ?? ResultsDecisionLedger.directory).appendingPathComponent("ledger.changes.jsonl")
        self.device = device
        self.now = now
    }

    /// Stamps every mark Cull saves from now on (`CullDecisionStore.didChange`).
    func observe(_ store: CullDecisionStore) {
        lock.lock()
        defer { lock.unlock() }
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: CullDecisionStore.didChange, object: store, queue: nil) { [weak self] note in
            guard let changes = note.userInfo?[CullDecisionStore.changesKey] as? [CullContentID: CullDecision] else { return }
            // Marks from another device keep that device's time (`setExact`), never a new one from here.
            if note.userInfo?[CullDecisionStore.syncedKey] as? Bool == true { return }
            if note.userInfo?[CullDecisionStore.forgottenKey] as? Bool == true {
                // The shots are gone from this device: no clear is sent to other devices, whose marks stay.
                self?.drop(Array(changes.keys))
            } else {
                self?.recordLocal(Array(changes.keys))
            }
        }
    }

    /// Forgets the times of shots that are gone from this device (their marks are no longer this device's).
    func drop(_ ids: [CullContentID]) {
        guard !ids.isEmpty else { return }
        lock.lock()
        var loaded = loadLocked()
        for id in ids { loaded.stamps[id.rawValue] = nil }
        commitLocked(loaded, changes: ids.map { LogLine(k: $0.rawValue) })
    }

    /// Every time this ledger has (marks and clears: a shot with a time but no decision was cleared then).
    func allStamps() -> [String: Stamp] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().stamps
    }

    /// The next time for a mark made here (see the type's comment). Never earlier than one already given.
    func nextStamp() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return nextStampLocked()
    }

    /// Marks made on this device now.
    func recordLocal(_ ids: [CullContentID]) {
        guard !ids.isEmpty else { return }
        lock.lock()
        let at = nextStampLocked()
        var loaded = loadLocked()
        for id in ids { loaded.stamps[id.rawValue] = Stamp(at: at, by: device) }
        commitLocked(loaded, changes: ids.map { LogLine(k: $0.rawValue, s: Stamp(at: at, by: device)) } + [LogLine(h: loaded.highWater)])
    }

    /// A mark taken from another device: its own time and writer are kept, so this device's document says
    /// exactly what the other device's says. Never over a later time: a mark the person made here in the
    /// moment since (stamped after everything this device has seen) keeps its own.
    func setExact(_ stamps: [CullContentID: Stamp]) {
        guard !stamps.isEmpty else { return }
        lock.lock()
        var loaded = loadLocked()
        var lines: [LogLine] = []
        for (id, stamp) in stamps {
            if let existing = loaded.stamps[id.rawValue], existing.at > stamp.at { continue }
            loaded.stamps[id.rawValue] = stamp
            loaded.highWater = max(loaded.highWater, stamp.at)
            lines.append(LogLine(k: id.rawValue, s: stamp))
        }
        commitLocked(loaded, changes: lines + [LogLine(h: loaded.highWater)])
    }

    /// The clock has seen these times (marks that arrived for photos not on this device yet).
    func witness(_ times: [Int64]) {
        guard let latest = times.max() else { return }
        lock.lock()
        var loaded = loadLocked()
        guard latest > loaded.highWater else { lock.unlock(); return }
        loaded.highWater = latest
        commitLocked(loaded, changes: [LogLine(h: latest)])
    }

    func stamp(for id: CullContentID) -> Stamp? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().stamps[id.rawValue]
    }

    func stamps(for ids: [String]) -> [String: Stamp] {
        lock.lock()
        defer { lock.unlock() }
        let all = loadLocked().stamps
        var result: [String: Stamp] = [:]
        for id in ids { if let stamp = all[id] { result[id] = stamp } }
        return result
    }

    /// Marks saved before this ledger existed get the time the review record has for them, once. Marks
    /// without one keep time 0 (the oldest), so a dated mark from another device wins over them.
    func seedIfNeeded(from history: ReviewHistoryStore, decisions: [String: CullDecision]) {
        lock.lock()
        guard !loadLocked().seeded else { lock.unlock(); return }
        lock.unlock()
        // The record keys files by name, size and capture second; Cull keys them to the millisecond.
        func tuple(_ identity: ContentIdentity) -> String {
            "\(identity.filename)|\(identity.size)|\(identity.captureSecond.map(String.init) ?? "-")|\(identity.modifiedSecond.map(String.init) ?? "-")"
        }
        var byIdentity: [String: Int64] = [:]
        for record in history.records() {
            let key = record.assetIdentifier.map { "P|" + $0 } ?? tuple(record.identity)
            byIdentity[key] = max(byIdentity[key] ?? 0, ResultsTime.millis(record.at))
        }
        var latest: [String: Int64] = [:]
        for key in decisions.keys {
            let lookup: String?
            if key.hasPrefix("P|") {
                lookup = key
            } else {
                lookup = ReviewHistoryStore.identity(fromCullKey: key).map(tuple)
            }
            if let lookup, let at = byIdentity[lookup] { latest[key] = at }
        }
        lock.lock()
        var loaded = loadLocked()
        for (key, at) in latest where loaded.stamps[key] == nil {
            loaded.stamps[key] = Stamp(at: at, by: device)
            loaded.highWater = max(loaded.highWater, at)
        }
        loaded.seeded = true
        commitLocked(loaded)
    }

    /// Waits for the write in progress (tests, the app leaving the screen).
    func flush() {
        writeQueue.sync {}
    }

    func clear() {
        lock.lock()
        contents = Contents()
        lock.unlock()
        writeQueue.sync {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: logURL)
            logBytes = 0
            snapshotBytes = 0
            needsSnapshot = false
        }
    }

    // MARK: Private

    private func nextStampLocked() -> Int64 {
        var loaded = loadLocked()
        // Never past the largest time (a damaged ledger must not stop marks from being saved).
        let next = loaded.highWater < Int64.max ? loaded.highWater + 1 : loaded.highWater
        let stamp = max(ResultsTime.millis(now()), next)
        loaded.highWater = stamp
        contents = loaded
        return stamp
    }

    /// Saves and unlocks: `changes` appended to the log, or (nil) the whole file written.
    private func commitLocked(_ loaded: Contents, changes: [LogLine]? = nil) {
        contents = loaded
        lock.unlock()
        let encoder = JSONEncoder()
        let lines = changes.map { $0.compactMap { try? encoder.encode($0) } }
        writeQueue.async { [weak self] in
            guard let self else { return }
            guard let lines, !self.needsSnapshot else {
                self.writeSnapshotOnQueue()
                return
            }
            do {
                try ChangeLog.append(lines, to: self.logURL)
                self.logBytes = (self.logBytes ?? ChangeLog.size(self.logURL)) + lines.reduce(0) { $0 + $1.count + 1 }
            } catch {
                // The whole file is written instead (now, or with the next write when this one cannot be made either).
                self.needsSnapshot = true
                self.writeSnapshotOnQueue()
                return
            }
            let snapshot = self.snapshotBytes ?? ChangeLog.size(self.fileURL)
            self.snapshotBytes = snapshot
            if ChangeLog.shouldFold(logBytes: self.logBytes ?? 0, snapshotBytes: snapshot) { self.writeSnapshotOnQueue() }
        }
    }

    /// Writes the whole ledger and, once it is there, starts the log afresh. On the write queue only, so no line is
    /// appended between taking the snapshot and removing the log.
    private func writeSnapshotOnQueue() {
        lock.lock()
        let latest = contents
        lock.unlock()
        guard let latest, let data = try? JSONEncoder().encode(latest) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: fileURL, options: .atomic)) != nil else { return }
        snapshotBytes = data.count
        needsSnapshot = false
        try? FileManager.default.removeItem(at: logURL)
        logBytes = 0
    }

    private func loadLocked() -> Contents {
        if let contents { return contents }
        var loaded = Contents()
        if let data = try? Data(contentsOf: fileURL), let decoded = try? JSONDecoder().decode(Contents.self, from: data) {
            loaded = decoded
        }
        // Then what changed since, in order (a torn last line is skipped).
        let decoder = JSONDecoder()
        for line in ChangeLog.read(logURL) {
            guard let change = try? decoder.decode(LogLine.self, from: line) else { continue }
            if let key = change.k { loaded.stamps[key] = change.s }
            if let high = change.h { loaded.highWater = max(loaded.highWater, high) }
        }
        contents = loaded
        return loaded
    }
}
