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
    /// "What happened: ..." plain facts about why it stopped (absent when it did not stop, and in older records).
    var whatHappened: String?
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
    /// The card's stable id (`CardRecord.id`) when it was known; absent in older records and Wi-Fi sessions.
    var cardID: String?
    /// Pairs counted in `imported` whose RAW check was still to do when this entry was written (nil or 0:
    /// none; absent in older records). Once the checks have run, `resolvingRAWChecks` replaces them with
    /// the real result.
    var rawCheckPendingPairs: Int?
    /// The files of those pairs, as counted in `countsLine`.
    var rawCheckPendingFiles: Int?
    /// The parts `countsLine` was made from (files, RAW+JPEG pairs, videos among `imported`), kept so a
    /// later RAW check can correct them. Absent in older records and in Wi-Fi sessions.
    var countedFiles: Int?
    var countedPairs: Int?
    var countedVideos: Int?
    /// Items in Photos per capture day ("2026-12-20", the camera's clock read in UTC), for Trips. Written
    /// from the journal with every run; absent in older records and in Wi-Fi sessions.
    var captureDays: [String: Int]?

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
        whatHappened = summary.stopDiagnostics?.line
        if pendingPairs > 0 {
            let pendingFiles = max(state.filesAwaitingRAWCheck, pendingPairs * 2)
            countsLine = ImportCounts.line(items: addedItems, files: summary.importedFiles + pendingFiles,
                                           pairs: summary.importedPairs + pendingPairs, videos: summary.importedVideos)
            rawCheckPendingPairs = pendingPairs
            rawCheckPendingFiles = pendingFiles
            countedFiles = summary.importedFiles + pendingFiles
            countedPairs = summary.importedPairs + pendingPairs
            countedVideos = summary.importedVideos
        } else {
            countsLine = summary.countsLine
            if summary.countsLine != nil {
                countedFiles = summary.importedFiles
                countedPairs = summary.importedPairs
                countedVideos = summary.importedVideos
            }
        }
        unconfirmed = summary.unconfirmed > 0 ? summary.unconfirmed : nil
        albumProblem = summary.albumProblem
    }

    var isWireless: Bool { origin != nil }

    /// This entry still counts pairs whose RAW check was to do.
    var hasPendingRAWChecks: Bool { (rawCheckPendingPairs ?? 0) > 0 }

    /// The entry after a later run of the same import has checked RAW files that were pending: the
    /// pairs counted as pending are replaced by what that run found (confirmed ones stay added, ones
    /// found missing become "didn't import"). `later` is the entry built from that run alone;
    /// `alreadyImported` and `notImported` are the session's totals now (read from its journal), since
    /// the later run only knows its own part. Returns `later` unchanged when this entry had no pending
    /// pairs or was written by an older build (nothing to correct).
    func resolvingRAWChecks(with later: ImportHistoryEntry, alreadyImported: Int, notImported: Int) -> ImportHistoryEntry {
        guard hasPendingRAWChecks, later.id == id, !isWireless, !later.isWireless else { return later }
        let pendingPairs = rawCheckPendingPairs ?? 0
        let pendingFiles = rawCheckPendingFiles ?? pendingPairs * 2
        var merged = self
        merged.endedAt = max(endedAt, later.endedAt)
        merged.imported = max(0, imported - pendingPairs) + later.imported
        merged.alreadyImported = alreadyImported
        merged.notImported = notImported
        merged.remaining = later.remaining
        merged.stopReason = later.stopReason
        merged.whatHappened = later.whatHappened ?? whatHappened
        // The headline says how it ended: a later run that only checked RAW files does not turn a
        // stopped import into a finished one while items are still to do.
        if later.outcome == .stopped {
            merged.outcome = .stopped
        } else if outcome == .stopped && later.remaining > 0 {
            merged.outcome = .stopped
            merged.stopReason = stopReason
            merged.whatHappened = whatHappened
        } else {
            merged.outcome = notImported > 0 ? .finishedWithProblems : .finished
        }
        merged.cause = notImported > 0 || merged.outcome == .stopped ? (later.cause ?? cause) : nil
        var seen = Set<String>()
        merged.problems = Array((problems + later.problems).filter { seen.insert("\($0.name)|\($0.reason)").inserted }
            .prefix(ImportHistoryEntry.maxProblems))
        merged.unconfirmed = (unconfirmed ?? 0) + (later.unconfirmed ?? 0) > 0 ? (unconfirmed ?? 0) + (later.unconfirmed ?? 0) : nil
        merged.albumProblem = later.albumProblem ?? albumProblem
        merged.cardID = later.cardID ?? cardID
        let laterPending = later.rawCheckPendingPairs ?? 0
        let laterPendingFiles = later.rawCheckPendingFiles ?? 0
        merged.rawCheckPendingPairs = laterPending > 0 ? laterPending : nil
        merged.rawCheckPendingFiles = laterPending > 0 ? laterPendingFiles : nil
        let files = max(0, (countedFiles ?? 0) - pendingFiles) + (later.countedFiles ?? 0)
        let pairs = max(0, (countedPairs ?? 0) - pendingPairs) + (later.countedPairs ?? 0)
        let videos = (countedVideos ?? 0) + (later.countedVideos ?? 0)
        if merged.imported > 0, files > 0 {
            merged.countsLine = ImportCounts.line(items: merged.imported, files: files, pairs: pairs, videos: videos)
            merged.countedFiles = files
            merged.countedPairs = pairs
            merged.countedVideos = videos
        } else {
            merged.countsLine = nil
            merged.countedFiles = nil
            merged.countedPairs = nil
            merged.countedVideos = nil
        }
        return merged
    }

    /// Makes the numbers the journal's, whatever runs the import took: a session done in three runs has ONE
    /// entry, and its "added" is the number of units in Photos now (`ImportJournalCounts.added`), not what the
    /// last run alone did. A per-run summary or file-count line that no longer matches is dropped rather than
    /// left saying something else.
    mutating func alignWithJournal(_ counts: ImportJournalCounts, alreadyImported: Int) {
        let journalImported = max(0, counts.added - alreadyImported)
        if journalImported != imported {
            summaryLine = nil
            countsLine = nil
            countedFiles = nil
            countedPairs = nil
            countedVideos = nil
        }
        imported = journalImported
        self.alreadyImported = alreadyImported
        notImported = counts.failed
        if outcome == .finished && counts.failed > 0 { outcome = .finishedWithProblems }
    }

    var isResumable: Bool { remaining > 0 && outcome != .finished }

    var headline: String {
        if let summaryLine, outcome != .interrupted { return summaryLine }
        switch outcome {
        // With its noun ("Imported 86 items"): the count is said here once, and the row's other lines
        // do not repeat it (HistoryTimeline.extraCounts).
        case .finished: return "Imported \(PhotosWording.items(imported))"
        case .finishedWithProblems: return "Imported \(PhotosWording.items(imported)), \(notImported.formatted()) didn't import"
        case .stopped: return stopReason == .systemPaused ? "Paused after \(PhotosWording.items(imported))" : "Stopped after \(PhotosWording.items(imported))"
        case .interrupted: return "Interrupted"
        }
    }

    /// The headline under a status word that already says Paused, Stopped or Needs You: "Paused" above
    /// "Paused after 40" said it twice.
    var headlineUnderStatus: String {
        if let summaryLine, outcome != .interrupted { return summaryLine }
        switch outcome {
        case .finished, .finishedWithProblems: return headline
        case .stopped: return "Imported \(PhotosWording.items(imported))"
        case .interrupted:
            return imported == 0 ? "The app closed before any photo was imported"
                                 : "Imported \(PhotosWording.items(imported)) before the app closed"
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
        if let whatHappened { lines.append(whatHappened) }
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

extension ImportSessionState {
    /// The session's totals now, from its journal: units already imported earlier, and units that did not
    /// go through (failed or skipped for space). Used to finish a History entry after a later run.
    var historyTotals: (alreadyImported: Int, notImported: Int) {
        var already = 0
        var notImported = 0
        for id in unitIDs {
            switch status(of: id) {
            case .alreadyImported: already += 1
            case .failed, .skippedForSpace: notImported += 1
            default: break
            }
        }
        return (already, notImported)
    }
}

/// The last imports, newest first, stored as JSON next to the import journal.
final class ImportHistoryStore: @unchecked Sendable {
    static let shared = ImportHistoryStore(fileURL: ImportPaths.root.appendingPathComponent("import-history.json"))
    static let limit = 40

    let fileURL: URL
    private let lock = NSLock()
    /// Entries recorded while the file was there but could not be read (import-engine-11): kept here and
    /// written with the file's own entries once it reads again, never written over it.
    private var notWrittenYet: [ImportHistoryEntry] = []

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func entries() -> [ImportHistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        // Entries recorded while the file could not be read are written once it reads again.
        if !notWrittenYet.isEmpty, !loaded.fileCouldNotBeRead,
           save(Array(loaded.entries.prefix(ImportHistoryStore.limit)), keeping: loaded.damaged, setAside: loaded.wholeFileUnreadable) {
            notWrittenYet = []
        }
        return loaded.entries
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
        recordLocked(entry, loaded: load())
    }

    /// Records the entry of a later run of an import whose earlier entry counted pairs as "RAW check
    /// pending": the earlier entry's counts and headline become final (see `resolvingRAWChecks`). Without
    /// such an earlier entry it records `entry` as it is. Returns what was recorded.
    @discardableResult
    func recordResolvingRAWChecks(_ entry: ImportHistoryEntry, alreadyImported: Int, notImported: Int) -> ImportHistoryEntry {
        lock.lock()
        defer { lock.unlock() }
        let loaded = load()
        var result = entry
        if let previous = loaded.entries.first(where: { $0.id == entry.id }) {
            result = previous.resolvingRAWChecks(with: entry, alreadyImported: alreadyImported, notImported: notImported)
        }
        recordLocked(result, loaded: loaded)
        return result
    }

    /// Records the entry of one run of an import: it finishes any earlier entry of the same import (one entry
    /// per import, however many runs it took) and its numbers are the journal's.
    @discardableResult
    func recordRun(_ entry: ImportHistoryEntry, state: ImportSessionState) -> ImportHistoryEntry {
        let totals = state.historyTotals
        var result = recordResolvingRAWChecks(entry, alreadyImported: totals.alreadyImported, notImported: totals.notImported)
        result.alignWithJournal(ImportJournalCounts(state), alreadyImported: totals.alreadyImported)
        result.captureDays = ImportCaptureDays.counts(state) ?? result.captureDays
        record(result)
        return result
    }

    private func recordLocked(_ entry: ImportHistoryEntry, loaded: Loaded) {
        if loaded.fileCouldNotBeRead {
            notWrittenYet.removeAll { $0.id == entry.id }
            notWrittenYet.append(entry)
            return
        }
        var all = loaded.entries.filter { $0.id != entry.id }
        all.insert(entry, at: 0)
        all.sort { $0.endedAt > $1.endedAt }
        if save(Array(all.prefix(ImportHistoryStore.limit)), keeping: loaded.damaged, setAside: loaded.wholeFileUnreadable) {
            notWrittenYet = []
        }
    }

    func contains(_ id: String) -> Bool {
        entries().contains { $0.id == id }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        notWrittenYet = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    private struct Loaded {
        var entries: [ImportHistoryEntry] = []
        /// The JSON of each element that could not be decoded, as it was.
        var damaged: [Any] = []
        /// The file exists but is not a JSON array at all.
        var wholeFileUnreadable = false
        /// The file exists but could not be read (not unlocked since the phone started, or a read error):
        /// it is never written over.
        var fileCouldNotBeRead = false
    }

    /// Reads the file entry by entry: an unreadable entry is skipped and kept in `damaged`, the rest is
    /// still returned. Entries not written yet (`notWrittenYet`) are part of what it returns.
    private func load() -> Loaded {
        var result = loadFile()
        for entry in notWrittenYet {
            result.entries.removeAll { $0.id == entry.id }
            result.entries.append(entry)
        }
        if !notWrittenYet.isEmpty { result.entries.sort { $0.endedAt > $1.endedAt } }
        return result
    }

    private func loadFile() -> Loaded {
        // Only a file that is not there is empty: one that is there but cannot be read is never
        // taken as an empty history (import-engine-11).
        let data: Data
        switch ChangeLog.readSnapshot(fileURL) {
        case .missing: return Loaded()
        case .unreadable: return Loaded(fileCouldNotBeRead: true)
        case .data(let read): data = read
        }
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

    /// Whether the file was written.
    @discardableResult
    private func save(_ entries: [ImportHistoryEntry], keeping damaged: [Any], setAside: Bool) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let encoded = try? encoder.encode(entries),
              let objects = try? JSONSerialization.jsonObject(with: encoded) as? [Any] else { return false }
        guard let data = try? JSONSerialization.data(withJSONObject: objects + damaged) else { return false }
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if setAside {
            // A file that is not a list at all is moved aside, not overwritten.
            let aside = fileURL.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            guard (try? fileManager.moveItem(at: fileURL, to: aside)) != nil else { return false }
        }
        return (try? data.write(to: fileURL, options: .atomic)) != nil
    }
}

/// Items of an import that are in Photos, counted per capture day (for Trips). Pure.
enum ImportCaptureDays {
    /// nil when the journal has no capture times (older records).
    static func counts(_ state: ImportSessionState) -> [String: Int]? {
        guard let dates = state.header.unitCaptureDates else { return nil }
        var result: [String: Int] = [:]
        for (index, ids) in state.header.units.enumerated() where index < dates.count {
            guard let date = dates[index] else { continue }
            switch state.status(of: ids.joined(separator: "+")) {
            case .done, .rawCheckPending, .inPhotosRAWUnconfirmed:
                result[TripAlbumNaming.dayKey(date).text, default: 0] += 1
            default:
                continue
            }
        }
        return result
    }
}
