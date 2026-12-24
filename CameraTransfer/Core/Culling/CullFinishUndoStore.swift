import CryptoKit
import Foundation
import Observation

// Keeping the Undo of "Apply in Photos" when iOS ends the app: the record (asset identifiers, the app's
// album titles and identifiers, ratings) is saved to a small file in Application Support. It is written
// off the main thread, read when the Finish sheet first asks for it, and deleted once nothing is left to
// undo (after Undo, or when the 10 minutes are over).

// MARK: - Codable, tolerant of missing or bad fields

/// Decodes a value, or nil when that one value is unreadable (the rest of the file still loads).
private struct CullLenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

extension CullFinishApplyRecord.AlbumChange: Codable {
    private enum CodingKeys: String, CodingKey { case title, created, added, albumID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        created = (try? c.decodeIfPresent(Bool.self, forKey: .created)) ?? false
        added = ((try? c.decodeIfPresent([CullLenient<String>].self, forKey: .added)) ?? []).compactMap(\.value)
        albumID = try? c.decodeIfPresent(String.self, forKey: .albumID)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(created, forKey: .created)
        try c.encode(added, forKey: .added)
        try c.encodeIfPresent(albumID, forKey: .albumID)
    }
}

extension CullFinishApplyRecord.MarkChange: Codable {
    private enum CodingKeys: String, CodingKey { case asset, turnedOnFavorite, previousStars, newStars, heartedInApp }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        asset = try c.decode(String.self, forKey: .asset)
        turnedOnFavorite = (try? c.decodeIfPresent(Bool.self, forKey: .turnedOnFavorite)) ?? false
        heartedInApp = try? c.decodeIfPresent(Bool.self, forKey: .heartedInApp)
        let previous = try? c.decodeIfPresent(Int.self, forKey: .previousStars)
        let new = try? c.decodeIfPresent(Int.self, forKey: .newStars)
        // A rating is only put back when both are there and make sense (0...5).
        if let previous, let new, (0...5).contains(previous), (1...5).contains(new) {
            previousStars = previous
            newStars = new
        } else {
            previousStars = nil
            newStars = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(asset, forKey: .asset)
        try c.encode(turnedOnFavorite, forKey: .turnedOnFavorite)
        try c.encodeIfPresent(previousStars, forKey: .previousStars)
        try c.encodeIfPresent(newStars, forKey: .newStars)
        try c.encodeIfPresent(heartedInApp, forKey: .heartedInApp)
    }
}

extension CullFinishApplyRecord: Codable {
    private enum CodingKeys: String, CodingKey { case appliedAt, albums, marks }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appliedAt = try c.decode(Date.self, forKey: .appliedAt)
        albums = ((try? c.decodeIfPresent([CullLenient<AlbumChange>].self, forKey: .albums)) ?? []).compactMap(\.value)
        marks = ((try? c.decodeIfPresent([CullLenient<MarkChange>].self, forKey: .marks)) ?? []).compactMap(\.value)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(appliedAt, forKey: .appliedAt)
        try c.encode(albums, forKey: .albums)
        try c.encode(marks, forKey: .marks)
    }
}

// MARK: - The file

/// The saved records, one per cull source (keyed by `CullFinishUndoStore.fileKey`). All reads and writes
/// go through one serial queue, so a later save never lands before an earlier one.
final class CullFinishUndoFile: @unchecked Sendable {
    let fileURL: URL
    private let queue = DispatchQueue(label: "CullFinishUndoFile", qos: .utility)

    private struct Contents: Codable {
        var version = 1
        var records: [String: CullFinishApplyRecord] = [:]

        init(records: [String: CullFinishApplyRecord]) { self.records = records }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
            let raw = (try? c.decodeIfPresent([String: CullLenient<CullFinishApplyRecord>].self, forKey: .records)) ?? [:]
            records = raw.compactMapValues(\.value)
        }
    }

    init(directory: URL? = nil) {
        let folder: URL
        if let directory {
            folder = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            folder = support.appendingPathComponent("CullFinishUndo", isDirectory: true)
        }
        fileURL = folder.appendingPathComponent("undo.json")
    }

    /// The records that can still be undone at `now`. A missing or unreadable file reads as none. Expired
    /// or empty records are dropped, and the file is rewritten (or deleted) without them.
    func load(now: Date) -> [String: CullFinishApplyRecord] {
        queue.sync {
            guard let data = try? Data(contentsOf: fileURL) else { return [:] }
            guard let contents = try? JSONDecoder().decode(Contents.self, from: data) else {
                // Unreadable: nothing can be undone from it, so it goes.
                try? FileManager.default.removeItem(at: fileURL)
                return [:]
            }
            let live = contents.records.filter { $0.value.canUndo(now: now) }
            if live.count != contents.records.count { writeLocked(live) }
            return live
        }
    }

    /// Replaces what is saved, now (tests; the app uses `saveInBackground`). No records: the file is deleted.
    func save(_ records: [String: CullFinishApplyRecord]) {
        queue.sync { writeLocked(records) }
    }

    /// Replaces what is saved, off the main thread.
    func saveInBackground(_ records: [String: CullFinishApplyRecord]) {
        queue.async { self.writeLocked(records) }
    }

    /// Waits until every save asked for so far is written (tests).
    func waitForWrites() {
        queue.sync {}
    }

    private func writeLocked(_ records: [String: CullFinishApplyRecord]) {
        let fm = FileManager.default
        guard !records.isEmpty else {
            try? fm.removeItem(at: fileURL)
            return
        }
        guard let data = try? JSONEncoder().encode(Contents(records: records)) else { return }
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic])
    }
}

// MARK: - The store

/// The last Apply of each cull source, for the Finish sheet's Undo. Kept in memory and in the file above,
/// so it outlives closing the sheet and iOS ending the app (for the same 10 minutes).
@MainActor
@Observable
final class CullFinishUndoStore {
    static let shared = CullFinishUndoStore(file: CullFinishUndoFile())

    private var records: [String: CullFinishApplyRecord] = [:]
    @ObservationIgnored private let file: CullFinishUndoFile?
    @ObservationIgnored private var loadStarted = false
    @ObservationIgnored private var loadFinished = false
    /// A change made before the file was read: saved once it has been read (so nothing in it is lost).
    @ObservationIgnored private var saveAfterLoad = false

    /// `file` nil: memory only (tests).
    init(file: CullFinishUndoFile?) {
        self.file = file
        if file == nil {
            loadStarted = true
            loadFinished = true
        }
    }

    /// The key a source's record is kept under: a hash of the source key, so the file holds no folder
    /// paths or album names.
    nonisolated static func fileKey(_ sessionKey: String) -> String {
        SHA256.hash(data: Data(sessionKey.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The record for this source that can still be undone. The first call reads the file (in the
    /// background; the Finish sheet updates when it is in).
    func record(for sessionKey: String, now: Date = Date()) -> CullFinishApplyRecord? {
        loadIfNeeded()
        guard let record = records[Self.fileKey(sessionKey)], record.canUndo(now: now) else { return nil }
        return record
    }

    /// Adds an Apply's record (joined with an earlier one still in time).
    func add(_ record: CullFinishApplyRecord, for sessionKey: String) {
        loadIfNeeded()
        let key = Self.fileKey(sessionKey)
        let combined = CullFinishApplyRecord.combine(records[key], record)
        records[key] = combined.isEmpty ? nil : combined
        persist()
    }

    /// Replaces the record (nil: nothing left to undo, after Undo or when the time is up).
    func set(_ record: CullFinishApplyRecord?, for sessionKey: String) {
        loadIfNeeded()
        records[Self.fileKey(sessionKey)] = record.flatMap { $0.isEmpty ? nil : $0 }
        persist()
    }

    /// Reads the file once per app run.
    func loadIfNeeded() {
        guard !loadStarted, let file else { return }
        loadStarted = true
        Task { @MainActor in
            let saved = await Task.detached(priority: .utility) { file.load(now: Date()) }.value
            merge(saved)
        }
    }

    /// Joins what the file held with anything recorded since the app started.
    func merge(_ saved: [String: CullFinishApplyRecord]) {
        loadStarted = true
        loadFinished = true
        var changed = saveAfterLoad
        saveAfterLoad = false
        for (key, record) in saved {
            if let now = records[key] {
                guard record != now else { continue }
                let joined = CullFinishApplyRecord.combine(record, now)
                if joined != now { records[key] = joined; changed = true }
            } else {
                records[key] = record
            }
        }
        if changed { persist() }
    }

    private func persist() {
        guard let file else { return }
        guard loadFinished else {
            saveAfterLoad = true
            return
        }
        let now = Date()
        file.saveInBackground(records.filter { $0.value.canUndo(now: now) })
    }
}
