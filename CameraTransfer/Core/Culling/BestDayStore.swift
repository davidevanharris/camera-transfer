import Foundation

/// Best Photos for several days, kept on this device: the finished days (with their picks) and the days
/// still queued. One small JSON file in Application Support (BestPhotosDays/days.json); only dates, counts
/// and Photos local identifiers. "Clear analysis cache" in Tuning and "Forget Finished Days" clear it.
/// Safe to call from any thread; every call takes a lock.
final class BestDayStore: @unchecked Sendable {
    static let shared = BestDayStore()

    struct Contents: Codable, Equatable {
        static let currentVersion = 1
        var version = Contents.currentVersion
        var records: [BestDayRecord] = []
        var queue = BestDayQueue()
        /// Not saved: this was read while the file was there but could not be read (it holds none of the file's
        /// days). `save` never writes it over the file.
        var fromUnreadableFile = false

        private enum CodingKeys: String, CodingKey { case version, records, queue }
    }

    /// The most finished days remembered; the ones run longest ago go first beyond this.
    static let cap = 400

    let fileURL: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let folder: URL
        if let directory {
            folder = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            folder = support.appendingPathComponent("BestPhotosDays", isDirectory: true)
        }
        fileURL = folder.appendingPathComponent("days.json")
    }

    /// What is saved. A missing, unreadable or newer-format file reads as empty, never as an error.
    func load() -> Contents {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    /// Replaces what is saved. False when it could not be written.
    @discardableResult
    func save(_ contents: Contents) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        // Built from a read that could not see the file: written over it, the file's days would be lost (the file
        // may have become readable since). Refused; the caller reads again later.
        guard !contents.fromUnreadableFile else { return false }
        return saveLocked(contents)
    }

    /// Remembers a finished day (replacing an earlier run of the same day).
    @discardableResult
    func saveRecord(_ record: BestDayRecord, queue: BestDayQueue) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var contents = loadLocked()
        contents.records = BestDayStore.merged(contents.records, adding: record)
        contents.queue = queue
        return saveLocked(contents)
    }

    @discardableResult
    func saveQueue(_ queue: BestDayQueue) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var contents = loadLocked()
        contents.queue = queue
        return saveLocked(contents)
    }

    /// Forgets the finished days (the queue stays). Only the app's own file changes.
    func forgetRecords() {
        lock.lock()
        defer { lock.unlock() }
        var contents = loadLocked()
        contents.records = []
        saveLocked(contents)
    }

    /// Forgets everything (Tuning > Clear analysis cache).
    func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Records newest day first, one per day, at most `cap` (the ones run longest ago are dropped).
    static func merged(_ records: [BestDayRecord], adding record: BestDayRecord) -> [BestDayRecord] {
        var list = records.filter { $0.day != record.day }
        list.append(record)
        if list.count > cap {
            let keep = Set(list.sorted { $0.ranAt > $1.ranAt }.prefix(cap).map(\.day))
            list = list.filter { keep.contains($0.day) }
        }
        return list.sorted { $0.day > $1.day }
    }

    /// The file is there but must not be written over: it could not be read (a phone locked since it started) or a
    /// newer version of the app wrote it. Set by every load.
    private var keepFile = false

    private func loadLocked() -> Contents {
        keepFile = false
        let data: Data
        switch ChangeLog.readSnapshot(fileURL) {
        case .missing: return Contents()
        case .unreadable:
            keepFile = true
            var contents = Contents()
            contents.fromUnreadableFile = true
            return contents
        case .data(let contents): data = contents
        }
        guard let contents = try? JSONDecoder().decode(Contents.self, from: data) else {
            // Damaged: kept for inspection, never written over with an empty list.
            let aside = fileURL.deletingLastPathComponent()
                .appendingPathComponent("days.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: fileURL, to: aside)
            return Contents()
        }
        guard contents.version <= Contents.currentVersion else {
            keepFile = true
            return Contents()
        }
        return contents
    }

    @discardableResult
    private func saveLocked(_ contents: Contents) -> Bool {
        // Never over days this run could not read (see `keepFile`).
        if FileManager.default.fileExists(atPath: fileURL.path) {
            _ = loadLocked()
            if keepFile { return false }
        }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(contents).write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
