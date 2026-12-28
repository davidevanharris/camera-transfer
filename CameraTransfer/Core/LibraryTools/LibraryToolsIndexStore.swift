import Foundation

/// The library tools' on-device index, stored by month in
/// `Application Support/LibraryTools/` (excluded from backups). Files:
/// - `manifest.json`: the Photos change token, months and progress of an unfinished first pass;
/// - `meta/<month>.json`: compact records (`LTAsset`) of that month;
/// - `prints/<month>.plist`: quantised Vision feature prints (768 bytes per photo; empty = unreadable);
/// - `subjects/<month>.json`: subject classification results;
/// - `subject-corrections.json`: your corrections.
/// Only one month is held in memory at a time by the scans. Thread-safe.
final class LTIndexStore: @unchecked Sendable {
    static let shared = LTIndexStore(directory: LTIndexStore.defaultDirectory)

    static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("LibraryTools", isDirectory: true)
    }

    struct Manifest: Codable, Equatable, Sendable {
        static let currentVersion = 1

        var version = Manifest.currentVersion
        /// Archived `PHPersistentChangeToken` from the start of the last full pass or update.
        var token: Data?
        /// The first full pass finished.
        var complete = false
        /// Unfinished first pass: items without a date are done.
        var undatedDone = false
        /// Unfinished first pass: the last month written completely.
        var lastMonthDone: String?
        /// Unfinished first pass: where the month in progress was last saved. Optional so manifests written
        /// before it existed still decode (the version stays 1).
        var cursor: LTResumeCursor?
        /// Items per month.
        var counts: [String: Int] = [:]
        var updated: Date?

        var total: Int { counts.values.reduce(0, +) }
        var months: [String] { counts.keys.sorted() }
    }

    let directory: URL
    private let lock = NSLock()

    init(directory: URL) {
        self.directory = directory
    }

    private var manifestURL: URL { directory.appendingPathComponent("manifest.json") }
    private var correctionsURL: URL { directory.appendingPathComponent("subject-corrections.json") }

    private func url(_ folder: String, _ key: String, _ ext: String) -> URL {
        let safe = key.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return directory.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(safe + "." + ext)
    }

    private func ensureDirectory(_ folder: String? = nil) {
        var target = directory
        if let folder { target = directory.appendingPathComponent(folder, isDirectory: true) }
        guard !FileManager.default.fileExists(atPath: target.path) else { return }
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var root = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
    }

    private func write(_ data: Data, to url: URL, folder: String?) {
        ensureDirectory(folder)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            ImportLog.shared.append("Library tools: could not save \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    // MARK: Manifest

    func manifest() -> Manifest {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.version == Manifest.currentVersion else { return Manifest() }
        return manifest
    }

    func saveManifest(_ manifest: Manifest) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(manifest) else { return }
        write(data, to: manifestURL, folder: nil)
    }

    // MARK: Records

    func assets(_ month: String) -> [LTAsset] {
        assets(month, folder: "meta")
    }

    private func assets(_ month: String, folder: String) -> [LTAsset] {
        readAssets(month, folder: folder) ?? []
    }

    /// The month's records; nil when its file is there but cannot be read now or decoded (not "none": a write
    /// based on it would replace the whole month with only the records being added).
    private func readAssets(_ month: String, folder: String) -> [LTAsset]? {
        lock.lock()
        defer { lock.unlock() }
        switch ChangeLog.readSnapshot(url(folder, month, "json")) {
        case .missing: return []
        case .unreadable: return nil
        case .data(let data): return try? JSONDecoder().decode([LTAsset].self, from: data)
        }
    }

    func saveAssets(_ assets: [LTAsset], month: String) {
        lock.lock()
        defer { lock.unlock() }
        let target = url("meta", month, "json")
        if assets.isEmpty {
            try? FileManager.default.removeItem(at: target)
            return
        }
        guard let data = try? JSONEncoder().encode(assets) else { return }
        write(data, to: target, folder: "meta")
    }

    // MARK: Feature prints

    func prints(_ month: String) -> [String: Data] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url("prints", month, "plist")) else { return [:] }
        return (try? PropertyListDecoder().decode([String: Data].self, from: data)) ?? [:]
    }

    func savePrints(_ prints: [String: Data], month: String) {
        lock.lock()
        defer { lock.unlock() }
        let target = url("prints", month, "plist")
        if prints.isEmpty {
            try? FileManager.default.removeItem(at: target)
            return
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(prints) else { return }
        write(data, to: target, folder: "prints")
    }

    // MARK: Subjects

    func subjects(_ month: String) -> [String: LTSubjectResult] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url("subjects", month, "json")) else { return [:] }
        return (try? JSONDecoder().decode([String: LTSubjectResult].self, from: data)) ?? [:]
    }

    func saveSubjects(_ results: [String: LTSubjectResult], month: String) {
        lock.lock()
        defer { lock.unlock() }
        let target = url("subjects", month, "json")
        if results.isEmpty {
            try? FileManager.default.removeItem(at: target)
            return
        }
        guard let data = try? JSONEncoder().encode(results) else { return }
        write(data, to: target, folder: "subjects")
    }

    func corrections() -> [String: LTSubjectCorrection] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: correctionsURL) else { return [:] }
        return (try? JSONDecoder().decode([String: LTSubjectCorrection].self, from: data)) ?? [:]
    }

    func saveCorrections(_ corrections: [String: LTSubjectCorrection]) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(corrections) else { return }
        write(data, to: correctionsURL, folder: nil)
    }

    // MARK: Library Check

    private var dismissedURL: URL { directory.appendingPathComponent("check-dismissed.json") }

    /// Findings you marked as not a problem.
    func dismissedChecks() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: dismissedURL) else { return [] }
        return (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
    }

    func saveDismissedChecks(_ ids: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(ids) else { return }
        write(data, to: dismissedURL, folder: nil)
    }

    // MARK: Changes

    /// Removes items from every month (deleted in Photos, or about to be re-recorded). Prints and subject
    /// results go too for `dropAnalysisOf`. Returns the old records of the removed items.
    @discardableResult
    func remove(_ identifiers: Set<String>, dropAnalysisOf: Set<String>, manifest: inout Manifest) -> [String: LTAsset] {
        guard !identifiers.isEmpty else { return [:] }
        var removed: [String: LTAsset] = [:]
        for month in manifest.months {
            let records = assets(month)
            let kept = records.filter { !identifiers.contains($0.id) }
            if kept.count != records.count {
                for record in records where identifiers.contains(record.id) { removed[record.id] = record }
                saveAssets(kept, month: month)
                manifest.counts[month] = kept.isEmpty ? nil : kept.count
            }
        }
        dropAnalysis(of: dropAnalysisOf, in: manifest.months)
        return removed
    }

    /// Forgets prints and subject results of `identifiers` in `months` (the picture changed).
    func dropAnalysis(of identifiers: Set<String>, in months: [String]) {
        guard !identifiers.isEmpty else { return }
        for month in months {
            var monthPrints = prints(month)
            let printCount = monthPrints.count
            for id in identifiers { monthPrints[id] = nil }
            if monthPrints.count != printCount { savePrints(monthPrints, month: month) }
            var monthSubjects = subjects(month)
            let subjectCount = monthSubjects.count
            for id in identifiers { monthSubjects[id] = nil }
            if monthSubjects.count != subjectCount { saveSubjects(monthSubjects, month: month) }
        }
    }

    /// Adds or replaces records, by month.
    func insert(_ records: [LTAsset], manifest: inout Manifest) {
        guard !records.isEmpty else { return }
        let byMonth = Dictionary(grouping: records, by: { LTShardKey.key(for: $0.created) })
        for (month, list) in byMonth {
            let ids = Set(list.map(\.id))
            // A month that cannot be read now is left as it is (the next full rebuild adds these records).
            guard let current = readAssets(month, folder: "meta") else { continue }
            var existing = current.filter { !ids.contains($0.id) }
            existing.append(contentsOf: list)
            saveAssets(existing, month: month)
            manifest.counts[month] = existing.count
        }
    }

    /// Starts the records again from scratch while keeping prints and subject results (hours of work on a
    /// large library): the old records are set aside, and when the new pass is complete
    /// `finishRebuild()` keeps the results of every item whose picture is the same. Used when Photos no
    /// longer accepts the saved change token. Set-aside records of an earlier unfinished rebuild are kept
    /// (they are what the results were made from).
    func rebuildKeepingAnalysis() {
        lock.lock()
        defer { lock.unlock() }
        let meta = directory.appendingPathComponent("meta", isDirectory: true)
        let previous = directory.appendingPathComponent("meta-previous", isDirectory: true)
        if FileManager.default.fileExists(atPath: previous.path) {
            try? FileManager.default.removeItem(at: meta)
        } else {
            try? FileManager.default.moveItem(at: meta, to: previous)
        }
        try? FileManager.default.removeItem(at: manifestURL)
    }

    /// After a complete pass: results stay only for an item recorded in the same month with the same picture
    /// as when they were made; the set-aside records are then deleted. Nothing to do after a normal pass.
    func finishRebuild(months: [String]) {
        let previousFolder = directory.appendingPathComponent("meta-previous", isDirectory: true)
        guard FileManager.default.fileExists(atPath: previousFolder.path) else { return }
        let previousMonths = ((try? FileManager.default.contentsOfDirectory(atPath: previousFolder.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
        for month in Set(months + previousMonths) {
            let before = Dictionary(assets(month, folder: "meta-previous").map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            let now = Dictionary(assets(month).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            func keep(_ id: String) -> Bool {
                guard let old = before[id], let new = now[id] else { return false }
                return old.samePicture(as: new)
            }
            let monthPrints = prints(month)
            let keptPrints = monthPrints.filter { keep($0.key) }
            if keptPrints.count != monthPrints.count { savePrints(keptPrints, month: month) }
            let monthSubjects = subjects(month)
            let keptSubjects = monthSubjects.filter { keep($0.key) }
            if keptSubjects.count != monthSubjects.count { saveSubjects(keptSubjects, month: month) }
        }
        lock.lock()
        try? FileManager.default.removeItem(at: previousFolder)
        lock.unlock()
    }

    /// Deletes the whole index (corrections are kept).
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        for folder in ["meta", "meta-previous", "prints", "subjects"] {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(folder, isDirectory: true))
        }
        try? FileManager.default.removeItem(at: manifestURL)
    }
}

/// Where an interrupted first pass stops inside a month: everything created before `created` is saved,
/// and of the items created in that same second only those already in the month's file are. The pass
/// resumes by fetching from `created` and skipping identifiers it already holds, so items with identical
/// dates are neither lost nor doubled. `id` is the last item saved (a reference point for diagnostics).
struct LTResumeCursor: Codable, Equatable, Sendable {
    var month: String
    var created: Int64
    var id: String
}
