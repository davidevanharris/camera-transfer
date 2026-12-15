import Foundation

/// One finished, stopped or interrupted import, kept so its outcome is visible later (also when it
/// ended while the app was in the background).
struct ImportHistoryEntry: Codable, Identifiable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable {
        case finished
        case finishedWithProblems
        case stopped
        /// The app ended before the import did (found on the next launch).
        case interrupted
    }

    struct Problem: Codable, Equatable, Sendable {
        var name: String
        var reason: String
        var cause: ImportFailureCause?
        var detail: ImportErrorDetail?
    }

    var id: String
    var sourceName: String
    var startedAt: Date
    var endedAt: Date
    var outcome: Outcome
    /// "Photos library, album “X”" and the like.
    var destination: String
    var imported: Int
    var alreadyImported: Int
    var notImported: Int
    var remaining: Int
    var cause: ImportFailureCause?
    var problems: [Problem]
    /// Why it stopped, in words (nil when it ran through; absent in older records).
    var stopReason: ImportStopReason?
    /// Where the time went (absent in older records).
    var timings: ImportTimings?
    /// What happened, per kind ("18 photos added to Photos (album “X”) · 4 videos kept in this app");
    /// Wi-Fi sessions and newer imports (absent in older records).
    var summaryLine: String?
    /// "22 items (26 files: 4 RAW+JPEG pairs, 4 videos)".
    var countsLine: String?
    /// Items sent to Photos with add-only access (cannot be confirmed).
    var unconfirmed: Int?
    /// "N items added to Photos, but not to album “X”: <reason>".
    var albumProblem: String?
    /// "download", "autoTransfer" or "finishing" for Wi-Fi sessions; nil for card and USB imports.
    var origin: String?

    static let maxProblems = 300

    init(id: String, sourceName: String, startedAt: Date, endedAt: Date, outcome: Outcome, destination: String,
         imported: Int, alreadyImported: Int, notImported: Int, remaining: Int, cause: ImportFailureCause?, problems: [Problem]) {
        self.id = id
        self.sourceName = sourceName
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.outcome = outcome
        self.destination = destination
        self.imported = imported
        self.alreadyImported = alreadyImported
        self.notImported = notImported
        self.remaining = remaining
        self.cause = cause
        self.problems = Array(problems.prefix(ImportHistoryEntry.maxProblems))
    }

    /// Builds the entry for a run's summary.
    init(state: ImportSessionState, summary: ImportRunSummary, destination: String, endedAt: Date = Date(),
         suspendedBySystem: Bool = false) {
        let cause: ImportFailureCause? = suspendedBySystem ? .suspended : summary.mainCause
        let outcome: Outcome
        if summary.cancelled || summary.stopCause != nil || suspendedBySystem || summary.stopReason != nil {
            outcome = .stopped
        } else if summary.notImportedCount > 0 {
            outcome = .finishedWithProblems
        } else {
            outcome = .finished
        }
        let problems = (summary.skippedForSpace + summary.failed).map {
            Problem(name: $0.name, reason: $0.reason, cause: $0.cause, detail: $0.detail)
        }
        // Pairs in Photos whose RAW check is still to do are added to Photos too: the headline counts
        // them with the items that are done (one item per pair), as the import screen does.
        let pendingPairs = summary.rawCheckPending
        let addedItems = summary.imported + pendingPairs
        self.init(id: state.header.sessionID, sourceName: state.header.sourceName, startedAt: state.header.startedAt,
                  endedAt: endedAt, outcome: outcome, destination: destination,
                  imported: addedItems, alreadyImported: summary.skippedAlreadyImported,
                  notImported: summary.notImportedCount, remaining: state.remaining(includingFailed: false).count,
                  cause: cause, problems: problems)
        stopReason = suspendedBySystem ? .systemPaused : summary.stopReason
        timings = summary.timings.isEmpty ? nil : summary.timings
        if pendingPairs > 0 {
            let pendingFiles = max(state.filesAwaitingRAWCheck, pendingPairs * 2)
            countsLine = ImportCounts.line(items: addedItems, files: summary.importedFiles + pendingFiles,
                                           pairs: summary.importedPairs + pendingPairs, videos: summary.importedVideos)
        } else {
            countsLine = summary.countsLine
        }
        unconfirmed = summary.unconfirmed > 0 ? summary.unconfirmed : nil
        albumProblem = summary.albumProblem
    }

    var isWireless: Bool { origin != nil }

    var isResumable: Bool { remaining > 0 && outcome != .finished }

    var headline: String {
        if let summaryLine, outcome != .interrupted { return summaryLine }
        switch outcome {
        case .finished: return "Imported \(imported)"
        case .finishedWithProblems: return "Imported \(imported), \(notImported) didn't import"
        case .stopped: return stopReason == .systemPaused ? "Paused after \(imported)" : "Stopped after \(imported)"
        case .interrupted: return "Interrupted"
        }
    }

    /// A plain-text report to share (no personal paths: card-relative names only).
    func reportText() -> String {
        var lines: [String] = []
        let formatter = ISO8601DateFormatter()
        lines.append("Import from \(sourceName)")
        lines.append("Started \(formatter.string(from: startedAt)), ended \(formatter.string(from: endedAt))")
        lines.append("Outcome: \(outcome.rawValue)")
        lines.append("Went to: \(destination)")
        if let summaryLine { lines.append(summaryLine) }
        if let countsLine { lines.append("Counts: \(countsLine)") }
        lines.append("Imported: \(imported); already imported: \(alreadyImported); not imported: \(notImported); still to do: \(remaining)")
        if let unconfirmed, unconfirmed > 0 { lines.append("\(unconfirmed) \(PhotosWording.addOnlyNote)") }
        if let albumProblem { lines.append(albumProblem) }
        if let stopReason { lines.append(stopReason.sentence) }
        if let timings {
            if !timings.line.isEmpty { lines.append("Speed: \(timings.line)") }
            lines.append(timings.logLine)
        }
        if let cause {
            lines.append("Cause: \(cause.summary)")
            lines.append("Next step: \(cause.nextStep)")
        }
        for problem in problems {
            var line = "- \(problem.name): \(problem.reason)"
            if let cause = problem.cause { line += " [\(cause.title)]" }
            if let detail = problem.detail { line += " (\(detail.domain) \(detail.code))" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}

/// The last imports, newest first, stored as JSON next to the import journal.
final class ImportHistoryStore: @unchecked Sendable {
    static let shared = ImportHistoryStore(fileURL: ImportPaths.root.appendingPathComponent("import-history.json"))
    static let limit = 40

    let fileURL: URL
    private let lock = NSLock()

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func entries() -> [ImportHistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        return load().entries
    }

    /// How many entries in the file this build cannot read (damaged, or written by a newer build). They
    /// are kept in the file as they are and never counted among `entries()`.
    func unreadableCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return load().damaged.count
    }

    /// Adds or replaces (same id) an entry and keeps the newest `limit`. Entries this build cannot
    /// read are written back unchanged.
    func record(_ entry: ImportHistoryEntry) {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        var all = loaded.entries.filter { $0.id != entry.id }
        all.insert(entry, at: 0)
        all.sort { $0.endedAt > $1.endedAt }
        save(Array(all.prefix(ImportHistoryStore.limit)), keeping: loaded.damaged, setAside: loaded.wholeFileUnreadable)
    }

    func contains(_ id: String) -> Bool {
        entries().contains { $0.id == id }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private struct Loaded {
        var entries: [ImportHistoryEntry] = []
        /// The JSON of each element that could not be decoded, as it was.
        var damaged: [Any] = []
        /// The file exists but is not a JSON array at all.
        var wholeFileUnreadable = false
    }

    /// Reads the file entry by entry: an unreadable entry is skipped and kept in `damaged`, the rest is
    /// still returned.
    private func load() -> Loaded {
        guard let data = try? Data(contentsOf: fileURL) else { return Loaded() }
        guard let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return Loaded(wholeFileUnreadable: true)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result = Loaded()
        for element in elements {
            if JSONSerialization.isValidJSONObject(element),
               let elementData = try? JSONSerialization.data(withJSONObject: element),
               let entry = try? decoder.decode(ImportHistoryEntry.self, from: elementData) {
                result.entries.append(entry)
            } else {
                result.damaged.append(element)
            }
        }
        return result
    }

    private func save(_ entries: [ImportHistoryEntry], keeping damaged: [Any], setAside: Bool) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let encoded = try? encoder.encode(entries),
              let objects = try? JSONSerialization.jsonObject(with: encoded) as? [Any] else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: objects + damaged) else { return }
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if setAside {
            // A file that is not a list at all is moved aside, not overwritten.
            let aside = fileURL.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            guard (try? fileManager.moveItem(at: fileURL, to: aside)) != nil else { return }
        }
        try? data.write(to: fileURL, options: .atomic)
    }
}
