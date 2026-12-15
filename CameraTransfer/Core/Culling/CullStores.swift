import Foundation

/// Analysis results on disk, keyed by `CullItem.analysisKey` (content identity for files; local identifier
/// + modification date for Photos). An append-only JSON-lines file, so a result survives the app being
/// killed right after it was computed; re-opening a card is then instant.
final class CullAnalysisCache: @unchecked Sendable {
    static let shared = CullAnalysisCache()

    let fileURL: URL
    private let lock = NSLock()
    private var entries: [String: FrameAnalysis]?
    private var pending: [Data] = []
    private var lineCount = 0
    /// Lines buffered before they are appended to the file.
    var batchSize = 16

    private struct Record: Codable {
        var k: String
        var a: FrameAnalysis
    }

    init(directory: URL? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("analysis.jsonl")
    }

    func analysis(forKey key: String) -> FrameAnalysis? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()[key]
    }

    func analyses(forKeys keys: [String]) -> [String: FrameAnalysis] {
        lock.lock()
        defer { lock.unlock() }
        let all = loadLocked()
        var result: [String: FrameAnalysis] = [:]
        for key in keys {
            if let value = all[key] { result[key] = value }
        }
        return result
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().count
    }

    func store(_ analysis: FrameAnalysis, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = loadLocked()
        all[key] = analysis
        entries = all
        if let line = try? JSONEncoder().encode(Record(k: key, a: analysis)) {
            pending.append(line)
        }
        if pending.count >= batchSize {
            writePendingLocked()
        }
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
        pending = []
        lineCount = 0
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Approximate size on disk.
    var byteSize: Int64 {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber
        return size?.int64Value ?? 0
    }

    private func writePendingLocked() {
        guard !pending.isEmpty else { return }
        var blob = Data()
        for line in pending {
            blob.append(line)
            blob.append(0x0A)
        }
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fileManager.fileExists(atPath: fileURL.path) {
                try blob.write(to: fileURL)
            } else {
                let handle = try FileHandle(forWritingTo: fileURL)
                defer { try? handle.close() }
                _ = try handle.seekToEnd()
                try handle.write(contentsOf: blob)
            }
            lineCount += pending.count
            pending = []
        } catch {
            pending = []  // a cache: dropping a few results only means analysing those frames again
        }
    }

    private func loadLocked() -> [String: FrameAnalysis] {
        if let entries { return entries }
        var loaded: [String: FrameAnalysis] = [:]
        var lines = 0
        if let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            for slice in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
                lines += 1
                // A torn last line (app killed mid-write) or an older format is skipped.
                guard let record = try? decoder.decode(Record.self, from: Data(slice)),
                      record.a.version == FrameAnalysis.currentVersion else { continue }
                loaded[record.k] = record.a
            }
        }
        entries = loaded
        lineCount = lines
        // Rewrite when mostly superseded or stale lines.
        if lines > 1000 && lines > loaded.count * 2 {
            compactLocked(loaded)
        }
        return loaded
    }

    private func compactLocked(_ all: [String: FrameAnalysis]) {
        var blob = Data()
        let encoder = JSONEncoder()
        for (key, value) in all {
            if let line = try? encoder.encode(Record(k: key, a: value)) {
                blob.append(line)
                blob.append(0x0A)
            }
        }
        if (try? blob.write(to: fileURL, options: .atomic)) != nil {
            lineCount = all.count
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
        reviewHistory?.record(decision, for: ids)
        lock.lock()
        var all = loadLocked()
        for id in ids {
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
