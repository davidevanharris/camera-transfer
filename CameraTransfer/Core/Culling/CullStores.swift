import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// A frame that could not be analysed, remembered so it is not tried again on every open. Valid only for the
/// app version that wrote it: a new version retries (it may read the file better).
struct CullFailureMark: Codable, Hashable, Sendable {
    var app: String
    var why: String
}

/// Analysis results on disk, keyed by `CullItem.analysisKey` (content identity for files; local identifier
/// for Photos, plus the modification stamp only when the asset has adjustments, see `CullAnalysisKey`).
/// An append-only JSON-lines file, so a result survives the app being killed right after it was
/// computed; re-opening a card is then instant.
///
/// Durability: a result is buffered and appended after `batchSize` lines or `maxPendingAge` seconds,
/// whichever comes first, and on memory warnings, when the app resigns active and in the background. A
/// failed write keeps the lines and tries again at the next flush. Photos and files are never touched.
final class CullAnalysisCache: @unchecked Sendable {
    static let shared: CullAnalysisCache = {
        let cache = CullAnalysisCache()
        cache.observeSystemEvents()
        return cache
    }()

    /// "1.2(345)": a failure mark is valid for this string only.
    static var currentAppVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short)(\(build))"
    }


    let fileURL: URL
    let appVersion: String
    private let lock = NSLock()
    private var entries: [String: FrameAnalysis]?
    /// Results of an older analysis version, by key, where no current result exists yet. Shown until the photo is
    /// analysed again (after an update that changed the analysis, nothing has to be redone before the list
    /// shows), never counted as analysed, and kept on disk until replaced.
    private var staleEntries: [String: FrameAnalysis] = [:]
    private var failureMarks: [String: CullFailureMark] = [:]
    /// Failure marks were read from the file once; after `releaseMemory` they stay as they are in memory
    /// (marks forgotten by `forgetFailures` are not written to the file).
    private var marksLoaded = false
    private var pending: [Data] = []
    private var pendingSince: Date?
    private var timerGeneration = 0
    private var lineCount = 0
    /// The file may end in a torn or half-written line: the next write starts a new line.
    private var needsLeadingNewline = false
    private let appender: @Sendable (URL, Data) throws -> Void
    /// Runs the write-out after a delay (tests pass their own, so they fire it instead of waiting).
    private let timer: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void
    /// Lines buffered before they are appended to the file.
    var batchSize = 16
    /// Seconds the first buffered line may wait before everything buffered is appended.
    var maxPendingAge: TimeInterval
    /// Never keep more than this many unwritten lines when the disk keeps refusing writes.
    var maxPendingLines = 4000
    /// After a failed write the next try is by the timer or a flush, not on every new result.
    private var retryNotBefore: Date?

    private struct Record: Codable {
        var k: String
        var a: FrameAnalysis?
        var f: CullFailureMark?
    }

    init(directory: URL? = nil,
         appVersion: String = CullAnalysisCache.currentAppVersion,
         maxPendingAge: TimeInterval = 2,
         appender: (@Sendable (URL, Data) throws -> Void)? = nil,
         timer: (@Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void)? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("analysis.jsonl")
        self.appVersion = appVersion
        self.maxPendingAge = maxPendingAge
        self.appender = appender ?? { try CullAnalysisCache.appendToFile($0, $1) }
        self.timer = timer ?? { delay, fire in DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: fire) }
    }

    func analysis(forKey key: String) -> FrameAnalysis? {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        return entries?[key]
    }

    func analyses(forKeys keys: [String]) -> [String: FrameAnalysis] {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        var result: [String: FrameAnalysis] = [:]
        for key in keys {
            if let value = entries?[key] { result[key] = value }
        }
        return result
    }

    /// Older-version results for keys that have no current result (see `staleEntries`).
    func staleAnalyses(forKeys keys: [String]) -> [String: FrameAnalysis] {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        var result: [String: FrameAnalysis] = [:]
        for key in keys where entries?[key] == nil {
            if let value = staleEntries[key] { result[key] = value }
        }
        return result
    }

    /// Keys with an older-version result only (tests, the overnight planner).
    var staleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        return staleEntries.count
    }

    /// Frames that could not be analysed by this app version (for the keys given).
    func failures(forKeys keys: [String]) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        var result: [String: String] = [:]
        for key in keys {
            if let mark = failureMarks[key], mark.app == appVersion, entries?[key] == nil { result[key] = mark.why }
        }
        return result
    }

    func failure(forKey key: String) -> String? {
        failures(forKeys: [key])[key]
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        return entries?.count ?? 0
    }

    /// Number of failure marks for this app version.
    var failureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        return failureMarks.values.filter { $0.app == appVersion }.count
    }

    func store(_ analysis: FrameAnalysis, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        guard analysis.version == FrameAnalysis.currentVersion else {
            // An earlier result updated in place (e.g. the faces refresh on a photo not analysed again yet): it
            // stays an earlier result, so the photo is still analysed again.
            guard entries?[key] == nil, analysis.version < FrameAnalysis.currentVersion else { return }
            staleEntries[key] = analysis
            append(Record(k: key, a: analysis, f: nil))
            return
        }
        entries?[key] = analysis
        staleEntries[key] = nil
        failureMarks[key] = nil
        append(Record(k: key, a: analysis, f: nil))
    }

    /// Remembers that this frame could not be analysed (by this app version).
    func storeFailure(_ reason: String, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        let mark = CullFailureMark(app: appVersion, why: reason)
        failureMarks[key] = mark
        append(Record(k: key, a: nil, f: mark))
    }

    /// Forgets failure marks (a person asked to try those frames again). A later result for the key
    /// supersedes the mark on disk too.
    func forgetFailures(forKeys keys: [String]) {
        lock.lock()
        defer { lock.unlock() }
        ensureLoadedLocked()
        for key in keys { failureMarks[key] = nil }
    }

    func flush() {
        lock.lock()
        defer { lock.unlock() }
        writePendingLocked()
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries = [:]
        staleEntries = [:]
        failureMarks = [:]
        marksLoaded = true
        pending = []
        pendingSince = nil
        timerGeneration += 1
        lineCount = 0
        needsLeadingNewline = false
        retryNotBefore = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Lines waiting to be written (tests).
    var pendingLineCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return pending.count
    }

    /// Approximate size on disk.
    var byteSize: Int64 {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber
        return size?.int64Value ?? 0
    }

    /// Writes what is buffered, then lets the analyses in memory go (every photo ever analysed, a few KB
    /// each): they are read from the file again when next needed. Kept when lines could not be written.
    func releaseMemory() {
        lock.lock()
        defer { lock.unlock() }
        writePendingLocked()
        guard pending.isEmpty else { return }
        entries = nil
        staleEntries = [:]
    }

    /// Whether the analyses are in memory (tests).
    var isLoaded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries != nil
    }

    /// Writes what is buffered when the system is about to take memory or time away; on a memory warning
    /// also lets the analyses in memory go.
    func observeSystemEvents() {
        #if canImport(UIKit)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            // Not while photos are analysed: each result would read the whole file back at once.
            if AnalysisGate.shared.active == 0 { self?.releaseMemory() } else { self?.flush() }
        }
        let names: [Notification.Name] = [UIApplication.willResignActiveNotification,
                                          UIApplication.didEnterBackgroundNotification]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.flush()
            }
        }
        #endif
    }

    static func appendToFile(_ url: URL, _ blob: Data) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: url.path) {
            try blob.write(to: url)
        } else {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: blob)
        }
    }

    /// Encodes NaN and infinity as strings instead of failing: a result with one odd measurement used to be
    /// dropped silently (`JSONEncoder` refuses non-finite numbers), so that photo was analysed again on every
    /// open. Finite numbers are written as before, so older files read the same.
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return decoder
    }

    private func append(_ record: Record) {
        guard let line = try? CullAnalysisCache.makeEncoder().encode(record) else { return }
        pending.append(line)
        if pending.count > maxPendingLines { pending.removeFirst(pending.count - maxPendingLines) }
        if pending.count >= batchSize {
            if let retryNotBefore, retryNotBefore > Date() { return }
            writePendingLocked()
        } else if pendingSince == nil {
            pendingSince = Date()
            scheduleTimerLocked()
        }
    }

    /// A buffered line never waits longer than `maxPendingAge`, even when no further result arrives.
    private func scheduleTimerLocked() {
        timerGeneration += 1
        let generation = timerGeneration
        timer(maxPendingAge) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            guard generation == self.timerGeneration else { return }
            self.writePendingLocked()
        }
    }

    private func writePendingLocked() {
        guard !pending.isEmpty else { return }
        var blob = Data()
        if needsLeadingNewline { blob.append(0x0A) }
        for line in pending {
            blob.append(line)
            blob.append(0x0A)
        }
        do {
            try appender(fileURL, blob)
            lineCount += pending.count
            pending = []
            pendingSince = nil
            needsLeadingNewline = false
            retryNotBefore = nil
            timerGeneration += 1  // cancels the waiting timer
        } catch {
            // Keep the lines: the next flush (or the timer, set again now) tries again. A failed write may have
            // left half a line behind, so the next write starts on a new line.
            needsLeadingNewline = true
            if pending.count > maxPendingLines {
                pending.removeFirst(pending.count - maxPendingLines)
            }
            retryNotBefore = Date().addingTimeInterval(maxPendingAge)
            pendingSince = Date()
            scheduleTimerLocked()
        }
    }

    private func ensureLoadedLocked() {
        guard entries == nil else { return }
        var loaded: [String: FrameAnalysis] = [:]
        var stale: [String: FrameAnalysis] = [:]
        var marks: [String: CullFailureMark] = [:]
        var lines = 0
        // Mapped: the file's pages are read as needed and do not count as this app's memory.
        if let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) {
            let decoder = CullAnalysisCache.makeDecoder()
            for slice in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
                lines += 1
                // A torn last line (app killed mid-write) or an older format is skipped.
                guard let record = try? decoder.decode(Record.self, from: Data(slice)) else { continue }
                if let analysis = record.a {
                    // Results of an older analysis version are kept aside: shown until the photo is analysed again,
                    // never counted as analysed (see `FrameAnalysis.currentVersion`). A newer version (after going
                    // back to an older build) is ignored.
                    guard analysis.version == FrameAnalysis.currentVersion else {
                        if analysis.version < FrameAnalysis.currentVersion, analysis.version >= (stale[record.k]?.version ?? 0) {
                            stale[record.k] = analysis
                        }
                        continue
                    }
                    loaded[record.k] = analysis
                    marks[record.k] = nil
                } else if let mark = record.f, loaded[record.k] == nil {
                    marks[record.k] = mark
                }
            }
            if let last = data.last, last != 0x0A { needsLeadingNewline = true }
        }
        for key in loaded.keys { stale[key] = nil }
        entries = loaded
        staleEntries = stale
        if !marksLoaded {
            failureMarks = marks
            marksLoaded = true
        }
        lineCount = lines
        // Rewrite when mostly superseded or stale lines.
        if lines > 1000 && lines > (loaded.count + stale.count + marks.count) * 2 {
            compactLocked()
        }
    }

    private func compactLocked() {
        guard let entries else { return }
        var blob = Data()
        let encoder = CullAnalysisCache.makeEncoder()
        var written = 0
        for (key, value) in entries {
            if let line = try? encoder.encode(Record(k: key, a: value, f: nil)) {
                blob.append(line)
                blob.append(0x0A)
                written += 1
            }
        }
        // Older-version results stay until the photo is analysed again.
        for (key, value) in staleEntries where entries[key] == nil {
            if let line = try? encoder.encode(Record(k: key, a: value, f: nil)) {
                blob.append(line)
                blob.append(0x0A)
                written += 1
            }
        }
        for (key, mark) in failureMarks where mark.app == appVersion && entries[key] == nil {
            if let line = try? encoder.encode(Record(k: key, a: nil, f: mark)) {
                blob.append(line)
                blob.append(0x0A)
                written += 1
            }
        }
        if (try? blob.write(to: fileURL, options: .atomic)) != nil {
            lineCount = written
            needsLeadingNewline = false
        }
    }
}

/// The user's keep / reject decisions, per content identity, across launches.
/// Application Support/Culling/decisions.json. This is the API other features (the importer's
/// "import keepers only") use to read decisions.
final class CullDecisionStore: @unchecked Sendable {

    let fileURL: URL
    private let lock = NSLock()
    private var entries: [String: CullDecision]?
    private let writeQueue = DispatchQueue(label: "CullDecisionStore.write", qos: .utility)
    private var generation = 0
    /// Every change is also written to the per-file record Import and the camera pages read, so a
    /// photo decided on in Cull is never presented as new again.
    let reviewHistory: ReviewHistoryStore?

    static let shared = CullDecisionStore(reviewHistory: .shared)

    init(directory: URL? = nil, reviewHistory: ReviewHistoryStore? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("decisions.json")
        self.reviewHistory = reviewHistory
    }

    func decision(for id: CullContentID) -> CullDecision {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()[id.rawValue] ?? .undecided
    }

    /// Decision for a file, by the same identity the culling sources use (see `CullContentID.file`).
    func decision(filename: String, captureDate: Date?, size: Int64, modified: Date? = nil) -> CullDecision {
        decision(for: .file(filename: filename, captureDate: captureDate, size: size, modified: modified))
    }

    /// Decision for a file on disk (reads its EXIF capture time).
    func decision(forFileAt url: URL) -> CullDecision {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let metadata = CullMetadataReader.read(url)
        return decision(filename: url.lastPathComponent, captureDate: metadata.date, size: Int64(values?.fileSize ?? 0),
                        modified: values?.contentModificationDate)
    }

    func decisions(for ids: [CullContentID]) -> [CullContentID: CullDecision] {
        lock.lock()
        defer { lock.unlock() }
        let all = loadLocked()
        var result: [CullContentID: CullDecision] = [:]
        for id in ids {
            if let value = all[id.rawValue] { result[id] = value }
        }
        return result
    }

    /// Sets one decision for all `ids` (e.g. every file of a RAW+JPEG pair). `.undecided` removes them.
    func set(_ decision: CullDecision, for ids: [CullContentID]) {
        guard !ids.isEmpty else { return }
        set(Dictionary(ids.map { ($0, decision) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Sets many decisions at once ("Accept Suggestions" for a burst): one lock, one saved snapshot, one
    /// review-history record per verdict and one change notification, instead of one of each per frame.
    /// `.undecided` removes a key.
    func set(_ changes: [CullContentID: CullDecision]) {
        guard !changes.isEmpty else { return }
        if let reviewHistory {
            var byDecision: [CullDecision: [CullContentID]] = [:]
            for (id, decision) in changes { byDecision[decision, default: []].append(id) }
            for decision in [CullDecision.keep, .reject, .undecided] {
                if let ids = byDecision[decision] { reviewHistory.record(decision, for: ids) }
            }
        }
        lock.lock()
        var all = loadLocked()
        for (id, decision) in changes {
            if decision == .undecided {
                all.removeValue(forKey: id.rawValue)
            } else {
                all[id.rawValue] = decision
            }
        }
        entries = all
        generation += 1
        let snapshot = all
        let current = generation
        let url = fileURL
        lock.unlock()
        writeQueue.async { [weak self] in
            // Skip superseded snapshots.
            guard let self else { return }
            self.lock.lock()
            let latest = self.generation == current
            self.lock.unlock()
            guard latest else { return }
            CullDecisionStore.write(snapshot, to: url)
        }
    }

    /// Removes decisions (e.g. after the files were deleted).
    func forget(_ ids: [CullContentID]) {
        set(.undecided, for: ids)
    }

    /// Waits for pending writes (tests, app going to the background).
    func flush() {
        writeQueue.sync {}
        reviewHistory?.flush()
        lock.lock()
        let snapshot = entries
        lock.unlock()
        if let snapshot { CullDecisionStore.write(snapshot, to: fileURL) }
    }

    /// Every decision, for an undo of "Forget all decisions".
    func snapshot() -> [String: CullDecision] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    /// Puts back decisions from `snapshot()` (decisions made since are kept unless the snapshot has
    /// the same shot).
    func restore(_ snapshot: [String: CullDecision]) {
        guard !snapshot.isEmpty else { return }
        lock.lock()
        var all = loadLocked()
        let current = all
        all.merge(snapshot) { _, old in old }
        if let reviewHistory {
            // Only the shots put back (a shot decided since keeps its newer decision).
            var putBack: [CullDecision: [CullContentID]] = [:]
            for (key, decision) in snapshot where current[key] == nil {
                putBack[decision, default: []].append(CullContentID(rawValue: key))
            }
            for (decision, ids) in putBack { reviewHistory.record(decision, for: ids) }
        }
        entries = all
        generation += 1
        lock.unlock()
        flush()
    }

    func clearAll() {
        reviewHistory?.clearAll()
        lock.lock()
        entries = [:]
        generation += 1
        lock.unlock()
        writeQueue.sync {}
        try? FileManager.default.removeItem(at: fileURL)
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().count
    }

    private static func write(_ entries: [String: CullDecision], to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        } catch {
            // Kept in memory; written with the next change.
        }
    }

    private func loadLocked() -> [String: CullDecision] {
        if let entries { return entries }
        var loaded: [String: CullDecision] = [:]
        if let data = try? Data(contentsOf: fileURL) {
            if let decoded = try? JSONDecoder().decode([String: CullDecision].self, from: data) {
                loaded = decoded
            } else {
                // Unreadable: kept for inspection, never silently replaced by an empty list (finding 20).
                let aside = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("decisions.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: aside)
            }
        }
        entries = loaded
        return loaded
    }
}
