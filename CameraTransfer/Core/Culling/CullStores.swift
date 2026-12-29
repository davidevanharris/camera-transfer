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
        let cache = CullAnalysisCache(revisionDefaults: .standard)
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
    /// Writes made as the app leaves the screen, in order (`flushBeforeSuspending`).
    private let suspendQueue = DispatchQueue(label: "CullAnalysisCache.suspend", qos: .userInitiated)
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

    /// One change made while the analyses were not in memory, applied again once they are read back.
    private enum Change {
        case analysis(String, FrameAnalysis)
        case failure(String, CullFailureMark)
        case forget([String])
    }

    /// Changes made while `entries` is nil, in order; replayed over what the file holds when it is read back.
    private var changesWhileUnloaded: [Change] = []
    /// One whole-file read at a time. Taken before `lock`, never while holding it; only readers take it, so a
    /// change or a flush never waits for a read of the file.
    private let loadLock = NSLock()
    /// Raised by `clear`, so a read or a compaction of the file started before it is dropped.
    private var loadGeneration = 0
    /// Whether `needsLeadingNewline` reflects the file's end (unknown until the file was read or peeked at).
    private var tailKnown = false
    /// Lines appended while a compaction writes its new file; added to that file before it replaces the old one.
    /// Nil when no compaction runs.
    private var compactedLines: [Data]?
    /// Tests: runs just before the file is decoded (outside the lock).
    private let beforeDecode: (@Sendable () -> Void)?
    /// Tests: runs after a compaction wrote its new file, before it replaces the old one (outside the lock).
    private let beforeCompactionSwap: (@Sendable () -> Void)?

    init(directory: URL? = nil,
         appVersion: String = CullAnalysisCache.currentAppVersion,
         maxPendingAge: TimeInterval = 2,
         appender: (@Sendable (URL, Data) throws -> Void)? = nil,
         timer: (@Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void)? = nil,
         beforeDecode: (@Sendable () -> Void)? = nil,
         beforeCompactionSwap: (@Sendable () -> Void)? = nil,
         revisionDefaults: UserDefaults? = nil) {
        self.revisionDefaults = revisionDefaults
        revisionBase = revisionDefaults?.integer(forKey: Self.revisionKey) ?? 0
        self.beforeDecode = beforeDecode
        self.beforeCompactionSwap = beforeCompactionSwap
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("analysis.jsonl")
        self.appVersion = appVersion
        self.maxPendingAge = maxPendingAge
        self.appender = appender ?? { try CullAnalysisCache.appendToFile($0, $1) }
        self.timer = timer ?? { delay, fire in DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: fire) }
    }

    /// Reads (this and the ones below) may wait for a whole-file read in progress, and do one themselves after
    /// `releaseMemory`: call them off the main thread, as every caller does (pipeline, overnight run, Learn).
    func analysis(forKey key: String) -> FrameAnalysis? {
        withLoaded { entries?[key] }
    }

    func analyses(forKeys keys: [String]) -> [String: FrameAnalysis] {
        withLoaded {
            var result: [String: FrameAnalysis] = [:]
            for key in keys {
                if let value = entries?[key] { result[key] = value }
            }
            return result
        }
    }

    /// Older-version results for keys that have no current result (see `staleEntries`).
    func staleAnalyses(forKeys keys: [String]) -> [String: FrameAnalysis] {
        withLoaded {
            var result: [String: FrameAnalysis] = [:]
            for key in keys where entries?[key] == nil {
                if let value = staleEntries[key] { result[key] = value }
            }
            return result
        }
    }

    /// Keys with an older-version result only (tests, the overnight planner).
    var staleCount: Int {
        withLoaded { staleEntries.count }
    }

    /// Frames that could not be analysed by this app version (for the keys given).
    func failures(forKeys keys: [String]) -> [String: String] {
        withLoaded {
            var result: [String: String] = [:]
            for key in keys {
                if let mark = failureMarks[key], mark.app == appVersion, entries?[key] == nil { result[key] = mark.why }
            }
            return result
        }
    }

    func failure(forKey key: String) -> String? {
        failures(forKeys: [key])[key]
    }

    var count: Int {
        withLoaded { entries?.count ?? 0 }
    }

    /// Every current result by key (results sync builds this device's document from it). Off the main thread.
    func currentEntries() -> [String: FrameAnalysis] {
        withLoaded { entries ?? [:] }
    }

    /// Changes whenever an analysis is stored (results sync writes its analyses again only then). Never reads the
    /// analyses. With `revisionDefaults` it goes on across launches (saved each time stored lines reach the file),
    /// so results sync does not read every analysis back to send them again after each launch.
    var revision: Int {
        lock.lock()
        defer { lock.unlock() }
        return revisionBase &+ storedCount
    }
    private var storedCount = 0
    private var revisionBase = 0
    private let revisionDefaults: UserDefaults?
    static let revisionKey = "cullAnalysis.revision"

    private func saveRevisionLocked() {
        revisionDefaults?.set(revisionBase &+ storedCount, forKey: Self.revisionKey)
    }

    /// Number of failure marks for this app version.
    var failureCount: Int {
        withLoaded { failureMarks.values.filter { $0.app == appVersion }.count }
    }

    /// Changes never read the file: when the analyses are not in memory (after `releaseMemory`, or before the first
    /// read) the change is kept and applied when they are read back, so a caller on the main thread never waits
    /// for a whole-file decode.
    func store(_ analysis: FrameAnalysis, forKey requested: String) {
        // A result goes under the key of the detector that made it (Cull Settings › Subject detector).
        let key = CullAnalysisKey.storageKey(for: analysis, requested: requested)
        lock.lock()
        defer { lock.unlock() }
        storedCount &+= 1
        guard analysis.version == FrameAnalysis.currentVersion else {
            // An earlier result updated in place (e.g. the faces refresh on a photo not analysed again yet): it
            // stays an earlier result, so the photo is still analysed again.
            guard entries?[key] == nil, analysis.version < FrameAnalysis.currentVersion else { return }
            applyLocked(.analysis(key, analysis))
            append(Record(k: key, a: analysis, f: nil))
            return
        }
        applyLocked(.analysis(key, analysis))
        append(Record(k: key, a: analysis, f: nil))
    }

    /// Remembers that this frame could not be analysed (by this app version).
    func storeFailure(_ reason: String, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        let mark = CullFailureMark(app: appVersion, why: reason)
        applyLocked(.failure(key, mark))
        append(Record(k: key, a: nil, f: mark))
    }

    /// Forgets failure marks (a person asked to try those frames again). A later result for the key
    /// supersedes the mark on disk too.
    func forgetFailures(forKeys keys: [String]) {
        lock.lock()
        defer { lock.unlock() }
        applyLocked(.forget(keys))
    }

    func flush() {
        lock.lock()
        defer { lock.unlock() }
        writePendingLocked()
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        storedCount &+= 1
        saveRevisionLocked()
        entries = [:]
        staleEntries = [:]
        failureMarks = [:]
        marksLoaded = true
        changesWhileUnloaded = []
        loadGeneration += 1
        tailKnown = true
        compactedLines = nil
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
        observeLeavingTheApp(center: .default)
        #endif
    }

    #if canImport(UIKit)
    /// Resigning active and entering the background write what is buffered (`flushBeforeSuspending`). Leaving the
    /// screen with no photo being analysed also lets the analyses in memory go (every photo ever analysed, a few
    /// KB each, tens of MB for a large library), so a suspended app is small and less likely to be ended by iOS;
    /// read back from the file when next needed. A run being wound down releases them itself when its frames end
    /// (AnalysisWindDown).
    func observeLeavingTheApp(center: NotificationCenter) {
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.leavingTheApp(release: false)
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.leavingTheApp(release: AnalysisGate.shared.active == 0)
        }
    }

    private func leavingTheApp(release: Bool) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { flushBeforeSuspending(release: release) }
        } else if release {
            releaseMemory()
        } else {
            flush()
        }
    }

    /// The app is leaving the screen: what is buffered is written (and with `release`, the analyses in memory let
    /// go) on `suspendQueue`, never on the main thread, where a slow write of thousands of buffered lines used to
    /// hold up leaving the app. Background time from iOS (`GraceTime`) is taken before anything is queued and
    /// handed back once the lines are on disk, so the app is not suspended before they are. `done` (tests) runs
    /// after the write, before the time is handed back.
    @MainActor
    func flushBeforeSuspending(release: Bool, done: (@Sendable () -> Void)? = nil) {
        let grace = GraceTime.begin("Save photo analysis") {}
        suspendQueue.async { [weak self] in
            if release { self?.releaseMemory() } else { self?.flush() }
            done?()
            DispatchQueue.main.async { MainActor.assumeIsolated { GraceTime.end(grace) } }
        }
    }
    #endif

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
        if !tailKnown {
            needsLeadingNewline = CullAnalysisCache.endsWithoutNewline(fileURL)
            tailKnown = true
        }
        var blob = Data()
        if needsLeadingNewline { blob.append(0x0A) }
        for line in pending {
            blob.append(line)
            blob.append(0x0A)
        }
        do {
            try appender(fileURL, blob)
            lineCount += pending.count
            saveRevisionLocked()
            compactedLines?.append(contentsOf: pending)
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

    /// Whether the file's last byte is not a newline (a torn line): cheap, reads one byte.
    static func endsWithoutNewline(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end > 0 else { return false }
        guard (try? handle.seek(toOffset: end - 1)) != nil, let last = try? handle.read(upToCount: 1)?.first else { return false }
        return last != 0x0A
    }

    /// Applies one change to what is in memory; while the analyses are not in memory it is also kept, to be
    /// applied again over the file's contents when they are read back. Called with the lock held.
    private func applyLocked(_ change: Change) {
        if entries == nil { changesWhileUnloaded.append(change) }
        Self.apply(change, entries: &entries, stale: &staleEntries, marks: &failureMarks)
    }

    private static func apply(_ change: Change, entries: inout [String: FrameAnalysis]?, stale: inout [String: FrameAnalysis],
                              marks: inout [String: CullFailureMark]) {
        switch change {
        case let .analysis(key, analysis):
            if analysis.version == FrameAnalysis.currentVersion {
                entries?[key] = analysis
                stale[key] = nil
                marks[key] = nil
            } else if entries?[key] == nil, analysis.version < FrameAnalysis.currentVersion {
                stale[key] = analysis
            }
        case let .failure(key, mark):
            marks[key] = mark
        case let .forget(keys):
            for key in keys { marks[key] = nil }
        }
    }

    struct Decoded {
        var entries: [String: FrameAnalysis] = [:]
        var stale: [String: FrameAnalysis] = [:]
        var marks: [String: CullFailureMark] = [:]
        var lines = 0
        var tornTail = false
    }

    /// How many parts the file is decoded in at once: one in the background (iOS gives the app far less memory
    /// there, so nothing changes), otherwise the photo-analysis limit (`AnalysisLoad`, 2 to 4, lower when hot,
    /// in Low Power Mode or short of memory). Small files are decoded in one part.
    static func decodeParts(lines: Int) -> Int {
        guard lines >= 2000, !BackgroundCompute.isBackground else { return 1 }
        return max(1, min(AnalysisLoad.currentConcurrency(), lines / 1000))
    }

    /// Reads the whole file (no lock needed: it only reads the file). Decoding the JSON lines is the slow part
    /// of opening a large library's analyses, so the lines are split into `parts` runs decoded at once, then
    /// merged in file order: the result is the same as decoding every line in turn (`parts` 1).
    static func decodeFile(_ url: URL, parts: Int? = nil) -> Decoded {
        var result = Decoded()
        // Mapped: the file's pages are read as needed and do not count as this app's memory.
        if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            let slices = data.split(separator: 0x0A, omittingEmptySubsequences: true)
            let count = max(1, min(parts ?? decodeParts(lines: slices.count), slices.count))
            if count == 1 {
                result = decodeLines(slices[...])
            } else {
                let size = (slices.count + count - 1) / count
                let decodedParts = DecodedParts(count: count)
                DispatchQueue.concurrentPerform(iterations: count) { index in
                    let lower = min(slices.count, index * size)
                    let upper = min(slices.count, lower + size)
                    decodedParts.set(index, decodeLines(slices[lower..<upper]))
                }
                for part in decodedParts.take() { merge(part, into: &result) }
            }
            if let last = data.last, last != 0x0A { result.tornTail = true }
        }
        for key in result.entries.keys { result.stale[key] = nil }
        return result
    }

    private final class DecodedParts: @unchecked Sendable {
        private let lock = NSLock()
        private var parts: [Decoded]
        init(count: Int) { parts = Array(repeating: Decoded(), count: count) }
        func set(_ index: Int, _ part: Decoded) { lock.lock(); parts[index] = part; lock.unlock() }
        func take() -> [Decoded] { lock.lock(); defer { lock.unlock() }; let all = parts; parts = []; return all }
    }

    /// Decodes a run of lines in order, as if from an empty file (older-version results are not yet removed
    /// for keys with a current result; `decodeFile` does that once at the end).
    private static func decodeLines(_ slices: ArraySlice<Data>) -> Decoded {
        var result = Decoded()
        let decoder = CullAnalysisCache.makeDecoder()
        for slice in slices {
            result.lines += 1
            // A torn last line (app killed mid-write) or an older format is skipped.
            guard let record = try? decoder.decode(Record.self, from: Data(slice)) else { continue }
            if let analysis = record.a {
                // Results of an older analysis version are kept aside: shown until the photo is analysed again,
                // never counted as analysed (see `FrameAnalysis.currentVersion`). A newer version (after going
                // back to an older build) is ignored.
                guard analysis.version == FrameAnalysis.currentVersion else {
                    if analysis.version < FrameAnalysis.currentVersion, analysis.version >= (result.stale[record.k]?.version ?? 0) {
                        result.stale[record.k] = analysis
                    }
                    continue
                }
                result.entries[record.k] = analysis
                result.marks[record.k] = nil
            } else if let mark = record.f, result.entries[record.k] == nil {
                result.marks[record.k] = mark
            }
        }
        return result
    }

    /// Adds a later run of lines to what the earlier lines gave, exactly as decoding them after it would:
    /// a later current result wins and clears the mark; a later mark counts only where no current result
    /// exists yet; of older-version results the highest version wins, the later one on a tie.
    private static func merge(_ later: Decoded, into result: inout Decoded) {
        for (key, mark) in later.marks where result.entries[key] == nil { result.marks[key] = mark }
        for (key, analysis) in later.entries {
            result.entries[key] = analysis
            result.marks[key] = nil
        }
        for (key, analysis) in later.stale where analysis.version >= (result.stale[key]?.version ?? 0) {
            result.stale[key] = analysis
        }
        result.lines += later.lines
    }

    /// Runs `body` with the lock held and the analyses in memory. When they are not, the file is decoded first,
    /// outside the lock (one reader at a time), and swapped in with the changes made meanwhile applied over it.
    private func withLoaded<T>(_ body: () -> T) -> T {
        lock.lock()
        if entries != nil {
            defer { lock.unlock() }
            return body()
        }
        lock.unlock()
        loadLock.lock()
        lock.lock()
        if entries != nil {
            defer { lock.unlock(); loadLock.unlock() }
            return body()
        }
        let generation = loadGeneration
        lock.unlock()
        beforeDecode?()
        let decoded = Self.decodeFile(fileURL)
        lock.lock()
        var needsCompaction = false
        if entries == nil, generation == loadGeneration {
            var loaded: [String: FrameAnalysis]? = decoded.entries
            var stale = decoded.stale
            var marks = marksLoaded ? failureMarks : decoded.marks
            // Every change, in order. Marks kept in memory already have them, and replaying them all in order
            // leaves each key as its last change set it (replaying only some could undo a later mark).
            for change in changesWhileUnloaded {
                Self.apply(change, entries: &loaded, stale: &stale, marks: &marks)
            }
            changesWhileUnloaded = []
            entries = loaded
            staleEntries = stale
            failureMarks = marks
            marksLoaded = true
            if !tailKnown {
                needsLeadingNewline = decoded.tornTail
                tailKnown = true
            }
            lineCount = decoded.lines
            // Rewrite when mostly superseded or stale lines.
            needsCompaction = decoded.lines > 1000 && decoded.lines > (decoded.entries.count + decoded.stale.count + decoded.marks.count) * 2
        }
        let result = body()
        lock.unlock()
        loadLock.unlock()
        if needsCompaction { compact() }
        return result
    }

    /// Rewrites the file with one line per key. The encoding and writing run outside the lock; lines appended
    /// meanwhile are added to the new file before it replaces the old one, under the lock.
    private func compact() {
        lock.lock()
        guard compactedLines == nil, let snapshot = entries else { lock.unlock(); return }
        let stale = staleEntries
        let marks = failureMarks
        let generation = loadGeneration
        compactedLines = []
        lock.unlock()

        var blob = Data()
        let encoder = CullAnalysisCache.makeEncoder()
        var written = 0
        func add(_ record: Record) {
            if let line = try? encoder.encode(record) {
                blob.append(line)
                blob.append(0x0A)
                written += 1
            }
        }
        for (key, value) in snapshot { add(Record(k: key, a: value, f: nil)) }
        // Older-version results stay until the photo is analysed again.
        for (key, value) in stale where snapshot[key] == nil { add(Record(k: key, a: value, f: nil)) }
        for (key, mark) in marks where mark.app == appVersion && snapshot[key] == nil { add(Record(k: key, a: nil, f: mark)) }
        let temporary = fileURL.deletingLastPathComponent().appendingPathComponent("analysis.jsonl.compacting")
        let wrote = (try? blob.write(to: temporary)) != nil
        beforeCompactionSwap?()

        lock.lock()
        defer { lock.unlock() }
        let appended = compactedLines ?? []
        compactedLines = nil
        guard wrote, generation == loadGeneration else {
            try? FileManager.default.removeItem(at: temporary)
            return
        }
        var tail = Data()
        for line in appended {
            tail.append(line)
            tail.append(0x0A)
        }
        do {
            if !tail.isEmpty { try CullAnalysisCache.appendToFile(temporary, tail) }
            // rename(2) replaces the file in one step: a kill leaves either the old file or the new one.
            guard rename(temporary.path, fileURL.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            lineCount = written + appended.count
            needsLeadingNewline = false
            tailKnown = true
        } catch {
            try? FileManager.default.removeItem(at: temporary)
        }
    }
}

/// The user's keep / reject decisions, per content identity, across launches.
/// Application Support/Culling/decisions.json, plus the marks made since it was last written in
/// decisions.changes.jsonl (`ChangeLog`): a mark appends one line instead of rewriting every decision ever made.
/// The file is written whole again at clean stops (`flush`, leaving the app) and once the log has grown. This is
/// the API other features (the importer's "import keepers only") use to read decisions.
final class CullDecisionStore: @unchecked Sendable {

    let fileURL: URL
    /// Marks made since `fileURL` was written, one line each.
    let logURL: URL
    private let lock = NSLock()
    private var entries: [String: CullDecision]?
    /// One serial queue per decisions file, shared by every store on it, so a store made after another one queued
    /// writes to the same file waits for them before it reads (see `init`).
    private let writeQueue: DispatchQueue
    private static let queuesLock = NSLock()
    nonisolated(unsafe) private static var queues: [String: DispatchQueue] = [:]
    private static func writeQueue(for url: URL) -> DispatchQueue {
        queuesLock.withLock {
            if let queue = queues[url.path] { return queue }
            let queue = DispatchQueue(label: "CullDecisionStore.write", qos: .utility)
            queue.setSpecific(key: queueKey, value: url.path)
            queues[url.path] = queue
            return queue
        }
    }

    /// Marks each file's write queue, so work already running on it never waits for that same queue (a deadlock).
    private static let queueKey = DispatchSpecificKey<String>()

    /// Whether the caller is running on this store's write queue now.
    private var isOnWriteQueue: Bool { DispatchQueue.getSpecific(key: Self.queueKey) == fileURL.path }
    /// Sizes of the two files, known on the write queue only (nil: not looked at yet).
    private var logBytes: Int?
    private var snapshotBytes: Int?
    /// A mark could not be appended: the whole file is written with the next write (write queue only).
    private var needsSnapshot = false
    /// decisions.json is there but could not be read (`ChangeLog.Snapshot.unreadable`): `entries` holds only the log
    /// and the marks made since, the whole file is never written from it, and the file is read again on the next
    /// look. Under `lock`.
    private var snapshotUnreadable = false
    /// While `snapshotUnreadable`: shots whose mark was taken away (in the log or since), so a mark only the file
    /// holds does not come back when it is read. Under `lock`.
    private var removedWhileUnreadable: Set<String> = []
    /// decisions.json was damaged and set aside in this run: the marks it held are gone from `entries`. Under `lock`.
    private var setAsideThisRun = false
    /// Every change is also written to the per-file record Import and the camera pages read, so a
    /// photo decided on in Cull is never presented as new again.
    let reviewHistory: ReviewHistoryStore?

    static let shared = CullDecisionStore(reviewHistory: .shared)
    /// Posted after `set` (on the thread that made the change); `changesKey` holds `[CullContentID: CullDecision]`.
    static let didChange = Notification.Name("CullDecisionStore.didChange")
    static let changesKey = "changes"

    /// Writes the encoded file (tests pass their own to hold or watch a write).
    private let writer: @Sendable (Data, URL) throws -> Void
    /// Appends marks to the log (tests pass their own to hold or watch a write).
    private let appender: @Sendable ([Data], URL) throws -> Void

    /// One mark in the log; `.undecided` takes the shot's mark away.
    private struct LogLine: Codable {
        var k: String
        var d: CullDecision
    }

    init(directory: URL? = nil, reviewHistory: ReviewHistoryStore? = nil,
         writer: (@Sendable (Data, URL) throws -> Void)? = nil,
         appender: (@Sendable ([Data], URL) throws -> Void)? = nil,
         betweenReads: (@Sendable () -> Void)? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("decisions.json")
        logURL = base.appendingPathComponent("decisions.changes.jsonl")
        self.reviewHistory = reviewHistory
        self.betweenReads = betweenReads
        let queue = Self.writeQueue(for: fileURL)
        writeQueue = queue
        self.writer = writer ?? { data, url in try data.write(to: url, options: .atomic) }
        self.appender = appender ?? { lines, url in try ChangeLog.append(lines, to: url) }
        // Readers see the writes queued before them: a cull closed a moment ago (its marks still being appended or
        // folded on the queue) and opened again reads them all. Made from work on that queue (an end-of-background
        // step), it reads what is on disk now: waiting would wait for itself.
        if DispatchQueue.getSpecific(key: Self.queueKey) != fileURL.path { queue.sync {} }
    }

    /// Tests: runs after the log is read and before the whole file is (another writer folds the log meanwhile).
    private let betweenReads: (@Sendable () -> Void)?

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

    /// The decision of each shot: under its own id, else under any other file or asset of it (a mark that
    /// came from another device for one half of a pair only, e.g. where that device had the RAW alone).
    func decisions(forItems items: [CullItem]) -> [CullContentID: CullDecision] {
        lock.lock()
        defer { lock.unlock() }
        let all = loadLocked()
        var result: [CullContentID: CullDecision] = [:]
        for item in items {
            if let value = all[item.id.rawValue] ?? item.memberIDs.lazy.compactMap({ all[$0.rawValue] }).first {
                result[item.id] = value
            }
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
        set(changes, forgotten: false)
    }

    /// `forgotten`: the shots are gone from this device (deleted or moved after Finish), so results sync
    /// does not tell other devices to clear their marks (`forgottenKey` in the change notification).
    private func set(_ changes: [CullContentID: CullDecision], forgotten: Bool) {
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
        for (id, decision) in changes { applyLocked(decision, key: id.rawValue, to: &all) }
        entries = all
        // Queued under the lock, so the log has the marks in the order they were made (two threads marking the
        // same shot at once must not leave the earlier mark last in the log).
        queueAppend(changes)
        lock.unlock()
        // Results sync stamps the time of each mark (ResultsDecisionLedger). Outside the lock.
        postChange(changes, forgotten: forgotten)
    }

    /// One mark into `all` (`.undecided` takes it away), remembering a taking-away while the file cannot be read.
    private func applyLocked(_ decision: CullDecision, key: String, to all: inout [String: CullDecision]) {
        if decision == .undecided {
            all.removeValue(forKey: key)
            if snapshotUnreadable { removedWhileUnreadable.insert(key) }
        } else {
            all[key] = decision
            removedWhileUnreadable.remove(key)
        }
    }

    /// Sets each decision only if the shot's decision is still `expected[id]` (missing: undecided), all under
    /// one lock, and returns what was set. Results sync uses it so a mark that arrives from another device
    /// never overwrites a mark the person made here a moment earlier.
    @discardableResult
    func set(_ changes: [CullContentID: CullDecision], ifStill expected: [CullContentID: CullDecision]) -> [CullContentID: CullDecision] {
        guard !changes.isEmpty else { return [:] }
        lock.lock()
        var all = loadLocked()
        var applied: [CullContentID: CullDecision] = [:]
        for (id, decision) in changes {
            let now = all[id.rawValue] ?? .undecided
            guard now == (expected[id] ?? .undecided), now != decision else { continue }
            applyLocked(decision, key: id.rawValue, to: &all)
            applied[id] = decision
        }
        guard !applied.isEmpty else {
            lock.unlock()
            return [:]
        }
        entries = all
        queueAppend(applied)
        lock.unlock()
        if let reviewHistory {
            var byDecision: [CullDecision: [CullContentID]] = [:]
            for (id, decision) in applied { byDecision[decision, default: []].append(id) }
            for decision in [CullDecision.keep, .reject, .undecided] {
                if let ids = byDecision[decision] { reviewHistory.record(decision, for: ids) }
            }
        }
        postChange(applied, forgotten: false, synced: true)
        return applied
    }

    /// Set in the change notification's user info when the shots were forgotten because they are gone.
    static let forgottenKey = "forgotten"
    /// Set when the marks came from another device (`set(_:ifStill:)`): results sync keeps their own times.
    static let syncedKey = "synced"

    private func postChange(_ changes: [CullContentID: CullDecision], forgotten: Bool, synced: Bool = false) {
        var info: [String: Any] = [CullDecisionStore.changesKey: changes]
        if forgotten { info[CullDecisionStore.forgottenKey] = true }
        if synced { info[CullDecisionStore.syncedKey] = true }
        NotificationCenter.default.post(name: CullDecisionStore.didChange, object: self, userInfo: info)
    }

    /// Appends the marks to the log, in order, on the write queue; writes the whole file again once the log has
    /// grown (`ChangeLog.shouldFold`). Called with `lock` held.
    private func queueAppend(_ changes: [CullContentID: CullDecision]) {
        let encoder = JSONEncoder()
        let lines = changes.compactMap { try? encoder.encode(LogLine(k: $0.key.rawValue, d: $0.value)) }
        writeQueue.async { [weak self] in
            guard let self else { return }
            // The whole file has this mark in it; when it cannot be written (or not yet: the file cannot be
            // read), the mark goes to the log as usual.
            if self.needsSnapshot, self.writeSnapshotOnQueue() { return }
            do {
                try self.appender(lines, self.logURL)
                self.logBytes = (self.logBytes ?? ChangeLog.size(self.logURL)) + lines.reduce(0) { $0 + $1.count + 1 }
            } catch {
                // Kept in memory: the whole file is written instead, with this mark in it (now, or with the next
                // write when this one cannot be made either).
                self.needsSnapshot = true
                self.writeSnapshotOnQueue()
                return
            }
            let snapshot = self.snapshotBytes ?? ChangeLog.size(self.fileURL)
            self.snapshotBytes = snapshot
            if ChangeLog.shouldFold(logBytes: self.logBytes ?? 0, snapshotBytes: snapshot) { self.writeSnapshotOnQueue() }
        }
    }

    /// Writes every decision to the file and, once it is there, starts the log afresh. On the write queue only, so
    /// no mark's line is appended between taking the snapshot and removing the log. False when nothing was written:
    /// no decisions loaded, a write that failed, or a file that could not be read (what is in memory then lacks
    /// the marks only that file holds, and writing it would lose them).
    @discardableResult
    private func writeSnapshotOnQueue() -> Bool {
        lock.lock()
        let snapshot = entries
        let unreadable = snapshotUnreadable
        lock.unlock()
        guard let snapshot, !unreadable else { return false }
        guard let size = write(snapshot, to: fileURL) else { return false }
        snapshotBytes = size
        needsSnapshot = false
        try? FileManager.default.removeItem(at: logURL)
        logBytes = 0
        return true
    }

    /// Waits for the writes already queued (tests).
    func waitForWrites() {
        guard !isOnWriteQueue else { return }
        writeQueue.sync {}
    }

    /// Removes decisions (e.g. after the files were deleted).
    func forget(_ ids: [CullContentID]) {
        guard !ids.isEmpty else { return }
        set(Dictionary(ids.map { ($0, CullDecision.undecided) }, uniquingKeysWith: { first, _ in first }), forgotten: true)
    }

    /// Waits for pending writes, then writes the whole file (closing a cull, tests).
    func flush() {
        if isOnWriteQueue { writeSnapshotOnQueue() } else { writeQueue.sync { writeSnapshotOnQueue() } }
        reviewHistory?.flush()
    }

    /// Ends a background-task assertion; safe to call from any thread, more than once.
    typealias KeepAliveEnd = @Sendable () -> Void

    /// The app is leaving the screen: everything decided is written as `flush` does, but on the write queue,
    /// never on the caller's (main) thread. `keepAlive` starts a background-task assertion before anything is
    /// queued and the returned closure ends it once the file is on disk, so iOS does not suspend the app
    /// before the decisions are saved. `done` (tests) runs after that.
    @MainActor
    func flushBeforeSuspending(keepAlive: @MainActor () -> KeepAliveEnd = CullDecisionStore.applicationKeepAlive,
                               done: (@Sendable () -> Void)? = nil) {
        let end = keepAlive()
        let history = reviewHistory
        // After the writes already queued; it writes everything decided up to the moment it runs.
        writeQueue.async { [weak self] in
            self?.writeSnapshotOnQueue()
            history?.flush()
            end()
            done?()
        }
    }

    /// A UIKit background-task assertion, ended once by whichever comes first: the closure or iOS's expiry.
    @MainActor
    static func applicationKeepAlive() -> KeepAliveEnd {
        #if canImport(UIKit)
        let task = KeepAliveTask()
        task.start(UIApplication.shared.beginBackgroundTask(withName: "Save Cull decisions") { task.end() })
        return { task.end() }
        #else
        return {}
        #endif
    }

    #if canImport(UIKit)
    /// One background-task identifier, ended exactly once by whichever comes first (tests pass their own `endTask`).
    final class KeepAliveTask: @unchecked Sendable {
        private let lock = NSLock()
        private var identifier: UIBackgroundTaskIdentifier = .invalid
        private let endTask: @Sendable (UIBackgroundTaskIdentifier) -> Void

        init(endTask: @escaping @Sendable (UIBackgroundTaskIdentifier) -> Void = { id in
            MainActor.assumeIsolated { UIApplication.shared.endBackgroundTask(id) }
        }) {
            self.endTask = endTask
        }

        /// iOS called the expiry handler before `beginBackgroundTask` returned (the app had no background time
        /// left): `end` came before `start`, so `start` hands the identifier back at once. Before, it was stored and
        /// held until the write finished, long after iOS had ended it, and iOS ends the app for that.
        private var endedBeforeStart = false
        private var started = false

        func start(_ id: UIBackgroundTaskIdentifier) {
            lock.lock()
            started = true
            guard !endedBeforeStart else {
                lock.unlock()
                if id != .invalid { endTask(id) }
                return
            }
            identifier = id
            lock.unlock()
        }

        func end() {
            // From iOS's expiry handler (main thread) the task must end before the handler returns, or iOS
            // ends the app: so at once there. From the write queue the identifier is taken only on the main
            // queue, so an expiry that comes first still finds it and ends it itself.
            guard Thread.isMainThread else {
                DispatchQueue.main.async { self.end() }
                return
            }
            lock.lock()
            if !started { endedBeforeStart = true }
            let ending = identifier
            identifier = .invalid
            lock.unlock()
            guard ending != .invalid else { return }
            endTask(ending)
        }
    }
    #endif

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
        // Only the shots put back (a shot decided since keeps its newer decision). Recorded after unlocking:
        // the history posts a change notification, and observers must not run under this lock.
        var putBack: [CullDecision: [CullContentID]] = [:]
        if reviewHistory != nil {
            for (key, decision) in snapshot where current[key] == nil {
                putBack[decision, default: []].append(CullContentID(rawValue: key))
            }
        }
        var changed: [CullContentID: CullDecision] = [:]
        for (key, decision) in snapshot where current[key] != decision { changed[CullContentID(rawValue: key)] = decision }
        for key in snapshot.keys { removedWhileUnreadable.remove(key) }
        entries = all
        // Also in the log: when the whole file cannot be written now, the marks put back are not lost with the app.
        if !changed.isEmpty { queueAppend(changed) }
        lock.unlock()
        if let reviewHistory {
            for (decision, ids) in putBack { reviewHistory.record(decision, for: ids) }
        }
        // The whole file after the writes already queued, on the write queue: waiting for it here held the main
        // thread (Undo in Cull Settings) for every queued write and an encode of every decision.
        writeQueue.async { [weak self] in _ = self?.writeSnapshotOnQueue() }
        // Results sync: the marks put back are new marks (they win over the Forget All clear they undo).
        if !changed.isEmpty { postChange(changed, forgotten: false) }
    }

    func clearAll() {
        reviewHistory?.clearAll()
        lock.lock()
        let cleared = loadLocked()
        entries = [:]
        // Both files go: nothing the file held can come back.
        snapshotUnreadable = false
        removedWhileUnreadable = []
        setAsideThisRun = false
        // After the writes already queued, never waited for on the caller's (main) thread. Queued before the lock is
        // let go: a mark made on another thread right after is then queued after the removal, so its line stays.
        let fileURL = fileURL, logURL = logURL
        writeQueue.async { [weak self] in
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: logURL)
            self?.logBytes = 0
            self?.snapshotBytes = 0
        }
        lock.unlock()
        // Results sync: every mark was taken back now (another device clears it too, unless marked later there).
        if !cleared.isEmpty {
            postChange(Dictionary(cleared.keys.map { (CullContentID(rawValue: $0), CullDecision.undecided) },
                                  uniquingKeysWith: { first, _ in first }), forgotten: false)
        }
    }

    /// Whether every mark on this device is known: the file was read whole (not set aside as damaged, not waiting
    /// to be readable). Results sync sends a missing mark as a clear only then.
    var loadedCleanly: Bool {
        lock.lock()
        defer { lock.unlock() }
        _ = loadLocked()
        return !snapshotUnreadable && !setAsideThisRun
    }

    /// Every decision and `loadedCleanly`, read together under one lock (results sync: read apart, the file could
    /// become readable in between and marks only it holds would look cleared).
    func snapshotWithCleanliness() -> (decisions: [String: CullDecision], clean: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let all = loadLocked()
        return (all, !snapshotUnreadable && !setAsideThisRun)
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().count
    }

    /// The size written, or nil when it could not be (kept in memory and in the log; written again later).
    @discardableResult
    private func write(_ entries: [String: CullDecision], to url: URL) -> Int? {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(entries)
            try writer(data, url)
            return data.count
        } catch {
            return nil
        }
    }

    private func loadLocked() -> [String: CullDecision] {
        if let entries {
            guard snapshotUnreadable else { return entries }
            return retrySnapshotLocked(entries)
        }
        var loaded: [String: CullDecision] = [:]
        // The log is read before the whole file. A fold writes the file (with every logged mark in it) and only then
        // removes the log, so whenever that happens between the two reads, the marks are in what was read. Read the
        // other way round, a fold in between gave the file from before and no log: a Keep made just before a cull was
        // closed was gone when it was opened again.
        let logLines = ChangeLog.read(logURL)
        // A log that cannot be read is not "no marks": the store waits for it like for the file (review rv-cullcore 1).
        if logLines == nil { snapshotUnreadable = true }
        betweenReads?()
        switch ChangeLog.readSnapshot(fileURL) {
        case .data(let data):
            if let decoded = try? JSONDecoder().decode([String: CullDecision].self, from: data) {
                loaded = decoded
            } else {
                // Unreadable: kept for inspection, never silently replaced by an empty list (finding 20).
                let aside = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("decisions.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: aside)
                setAsideThisRun = true
            }
        case .unreadable:
            // The phone is locked since it started (or a read error): the file is left as it is and read later.
            snapshotUnreadable = true
        case .missing:
            break
        }
        // Then the marks made since the file was written, in order (a torn last line is skipped).
        let decoder = JSONDecoder()
        for line in logLines ?? [] {
            guard let change = try? decoder.decode(LogLine.self, from: line) else { continue }
            applyLocked(change.d, key: change.k, to: &loaded)
        }
        entries = loaded
        return loaded
    }

    /// The file could not be read before: tries again, and once it can be, puts its marks under the ones made
    /// since (the log's and this run's, which are newer).
    private func retrySnapshotLocked(_ partial: [String: CullDecision]) -> [String: CullDecision] {
        // The log first, as in `loadLocked`; both must be readable.
        guard let logLines = ChangeLog.read(logURL) else { return partial }
        let read = ChangeLog.readSnapshot(fileURL)
        if case .unreadable = read { return partial }
        var merged: [String: CullDecision] = [:]
        if case .data(let data) = read, let decoded = try? JSONDecoder().decode([String: CullDecision].self, from: data) {
            merged = decoded
        } else if case .data = read {
            // Damaged: kept for inspection, as when it is first read (finding 20).
            let aside = fileURL.deletingLastPathComponent()
                .appendingPathComponent("decisions.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: fileURL, to: aside)
            setAsideThisRun = true
        }
        // Then the log's marks in order (some were made before the file could be read and are only there), then this
        // run's (newer) over them. A log line already in `partial` is put back by it.
        let decoder = JSONDecoder()
        for line in logLines {
            guard let change = try? decoder.decode(LogLine.self, from: line) else { continue }
            if change.d == .undecided { merged.removeValue(forKey: change.k) } else { merged[change.k] = change.d }
        }
        merged.merge(partial) { _, newer in newer }
        for key in removedWhileUnreadable { merged.removeValue(forKey: key) }
        snapshotUnreadable = false
        removedWhileUnreadable = []
        entries = merged
        return merged
    }
}
