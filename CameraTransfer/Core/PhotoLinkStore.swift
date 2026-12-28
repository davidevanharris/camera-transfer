import Foundation

/// What the app knows about a photo it added to Photos.
enum PhotoLinkState: String, Codable, Sendable, CaseIterable {
    /// A field JPEG (no RAW yet).
    case jpegOnly
    /// The Photos item holds the RAW (RAW+JPEG pair, or a RAW added on its own).
    case paired
    /// The field JPEG was edited in Photos, so it was not replaced; the RAW is in "RAW Originals".
    case skippedEdited
    /// RAW pairing was off (or the photo was not visible to the app); the RAW is in "RAW Originals".
    case rawStoredSeparately
    /// Legacy (first TestFlight build): the photo was gone from Photos and its RAW was imported as a
    /// new item. Not matched again.
    case missing
    /// The user deleted the field JPEG from Photos, which means "I don't want this shot": its RAW is
    /// never imported or stored, now or in later runs.
    case deletedByUser
    /// iOS 27+: the caption, keywords or rating could not be carried over to the RAW+JPEG copy and the
    /// user asked not to replace photos then. The field JPEG stays; the RAW is in "RAW Originals".
    case keptForMetadata

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = PhotoLinkState(rawValue: value) ?? .jpegOnly
    }
}

/// One photo the app added to Photos, identified by the asset's `localIdentifier`.
struct PhotoLink: Codable, Hashable, Sendable, Identifiable {
    /// Stable id of this record (the asset identifier changes when a JPEG is replaced by a RAW+JPEG pair).
    var id: String
    /// The current Photos asset.
    var localIdentifier: String
    var camera: CameraModel?
    var originalFilename: String
    /// `RawPairing.stem(of: originalFilename)`.
    var stem: String
    var captureTime: CaptureTime?
    var addedAt: Date
    var state: PhotoLinkState
    /// The asset was created while the app had read-write Photos access, so it is in the app's limited
    /// selection and the app can fetch it later; if it cannot, the user deleted it. Assets created with
    /// add-only access may simply be invisible to the app, so for them "not found" proves nothing.
    var createdWithReadWrite: Bool
    var rawFilename: String?
    /// Field-JPEG assets that this record's asset replaced and that are still in Photos (the user has
    /// not confirmed the deletion yet). Only these identifiers are ever passed to a delete request.
    var replacedIdentifiers: [String]
    /// RAW+JPEG copies the app created but does not want to keep (the field JPEG stays because its
    /// caption, keywords or rating could not be carried over). Deleted together with replaced JPEGs.
    var rollbackIdentifiers: [String] = []
    /// Path of the stored RAW relative to Documents ("RAW Originals/<Camera>/<file>").
    var storedRAWPath: String?
    /// EXIF body serial number of the camera that took it, when the file had one (RAW pairing
    /// requires the same body when both are known).
    var cameraSerial: String?

    init(id: String = UUID().uuidString,
         localIdentifier: String,
         camera: CameraModel?,
         originalFilename: String,
         captureTime: CaptureTime?,
         addedAt: Date = Date(),
         state: PhotoLinkState,
         createdWithReadWrite: Bool,
         rawFilename: String? = nil,
         replacedIdentifiers: [String] = [],
         storedRAWPath: String? = nil,
         cameraSerial: String? = nil) {
        self.id = id
        self.localIdentifier = localIdentifier
        self.camera = camera
        self.originalFilename = originalFilename
        self.stem = RawPairing.stem(of: originalFilename)
        self.captureTime = captureTime
        self.addedAt = addedAt
        self.state = state
        self.createdWithReadWrite = createdWithReadWrite
        self.rawFilename = rawFilename
        self.replacedIdentifiers = replacedIdentifiers
        self.storedRAWPath = storedRAWPath
        self.cameraSerial = cameraSerial
    }

    private enum CodingKeys: String, CodingKey {
        case id, localIdentifier, camera, originalFilename, stem, captureTime, addedAt, state
        case createdWithReadWrite, rawFilename, replacedIdentifiers, rollbackIdentifiers, storedRAWPath, cameraSerial
    }

    /// Tolerant: only `localIdentifier` is required; everything else has a sensible default so that
    /// files written by older (or newer) versions still load.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let identifier = try container.decode(String.self, forKey: .localIdentifier)
        guard !identifier.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .localIdentifier, in: container, debugDescription: "empty identifier")
        }
        localIdentifier = identifier
        id = ((try? container.decodeIfPresent(String.self, forKey: .id)) ?? nil) ?? identifier
        camera = ((try? container.decodeIfPresent(String.self, forKey: .camera)) ?? nil).flatMap(CameraModel.init(rawValue:))
        originalFilename = ((try? container.decodeIfPresent(String.self, forKey: .originalFilename)) ?? nil) ?? ""
        let storedStem = ((try? container.decodeIfPresent(String.self, forKey: .stem)) ?? nil) ?? ""
        stem = storedStem.isEmpty ? RawPairing.stem(of: originalFilename) : storedStem.uppercased()
        captureTime = (try? container.decodeIfPresent(CaptureTime.self, forKey: .captureTime)) ?? nil
        addedAt = ((try? container.decodeIfPresent(Date.self, forKey: .addedAt)) ?? nil) ?? Date(timeIntervalSince1970: 0)
        state = ((try? container.decodeIfPresent(PhotoLinkState.self, forKey: .state)) ?? nil) ?? .jpegOnly
        createdWithReadWrite = ((try? container.decodeIfPresent(Bool.self, forKey: .createdWithReadWrite)) ?? nil) ?? false
        rawFilename = (try? container.decodeIfPresent(String.self, forKey: .rawFilename)) ?? nil
        replacedIdentifiers = ((try? container.decodeIfPresent([String].self, forKey: .replacedIdentifiers)) ?? nil) ?? []
        storedRAWPath = (try? container.decodeIfPresent(String.self, forKey: .storedRAWPath)) ?? nil
        rollbackIdentifiers = ((try? container.decodeIfPresent([String].self, forKey: .rollbackIdentifiers)) ?? nil) ?? []
        cameraSerial = (try? container.decodeIfPresent(String.self, forKey: .cameraSerial)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(localIdentifier, forKey: .localIdentifier)
        try container.encodeIfPresent(camera?.rawValue, forKey: .camera)
        try container.encode(originalFilename, forKey: .originalFilename)
        try container.encode(stem, forKey: .stem)
        try container.encodeIfPresent(captureTime, forKey: .captureTime)
        try container.encode(addedAt, forKey: .addedAt)
        try container.encode(state, forKey: .state)
        try container.encode(createdWithReadWrite, forKey: .createdWithReadWrite)
        try container.encodeIfPresent(rawFilename, forKey: .rawFilename)
        try container.encode(replacedIdentifiers, forKey: .replacedIdentifiers)
        try container.encode(rollbackIdentifiers, forKey: .rollbackIdentifiers)
        try container.encodeIfPresent(storedRAWPath, forKey: .storedRAWPath)
        try container.encodeIfPresent(cameraSerial, forKey: .cameraSerial)
    }
}

/// Small JSON database of the photos the app added to Photos (Application Support/PhotoLinks/links.json).
/// Writes are atomic; reading is tolerant (unknown fields ignored, broken entries skipped, a bare array
/// from an older format accepted). An unreadable file is moved aside, never silently overwritten.
///
/// Records added or changed since links.json was last written are appended to links.changes.jsonl (`ChangeLog`):
/// an import records each Photos block of 20 photos, and rewriting a file of every photo ever added for each block
/// wrote megabytes per block on a large library. The log starts with its own id; links.json names the log it
/// took in when it was written whole again, so a log left behind by an app that ended right then is not applied
/// twice.
final class PhotoLinkStore: @unchecked Sendable {
    static let shared = PhotoLinkStore()
    static let currentVersion = 1

    let fileURL: URL
    /// Changes since `fileURL` was written.
    let logURL: URL
    private let lock = NSLock()
    private var cache: [PhotoLink]?
    private var dirty = false
    /// Changes not written yet (`save: false`, or a failed write).
    private var pending: [LogLine] = []
    /// The id of the log being appended to (nil: none yet; the next append starts one).
    private var logID: String?
    private var logBytes = 0
    private var snapshotBytes = 0
    /// links.json is there but could not be read (`ChangeLog.Snapshot.unreadable`, a phone locked since it
    /// started): `cache` has only the log's records and those added since, the whole file is never written from it,
    /// and it is read again on the next look.
    private var snapshotUnreadable = false

    /// One line of the log: its id (first line), a record added, or a record changed.
    private struct LogLine: Codable {
        var log: String?
        var add: PhotoLink?
        var put: PhotoLink?
    }

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = support
                .appendingPathComponent("PhotoLinks", isDirectory: true)
                .appendingPathComponent("links.json", isDirectory: false)
        }
        logURL = self.fileURL.deletingLastPathComponent()
            .appendingPathComponent(self.fileURL.deletingPathExtension().lastPathComponent + ".changes.jsonl")
    }

    // MARK: Reading

    func allLinks() -> [PhotoLink] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    func link(id: String) -> PhotoLink? {
        allLinks().first { $0.id == id }
    }

    /// Records with app-created assets waiting to be deleted: field JPEGs replaced by a RAW+JPEG item,
    /// or unwanted RAW+JPEG copies (rollbacks).
    func linksWithPendingDeletion() -> [PhotoLink] {
        allLinks().filter {
            ($0.state == .paired && !$0.replacedIdentifiers.isEmpty) || !$0.rollbackIdentifiers.isEmpty
        }
    }

    // MARK: Writing

    func add(_ link: PhotoLink, save: Bool = true) {
        lock.lock()
        defer { lock.unlock() }
        var links = loadLocked()
        links.append(link)
        cache = links
        dirty = true
        pending.append(LogLine(add: link))
        if save { saveLocked() }
    }

    /// Changes one record in place. Returns false if there is no record with that id.
    @discardableResult
    func update(id: String, save: Bool = true, _ change: (inout PhotoLink) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var links = loadLocked()
        guard let index = links.firstIndex(where: { $0.id == id }) else { return false }
        change(&links[index])
        if !links[index].originalFilename.isEmpty {
            links[index].stem = RawPairing.stem(of: links[index].originalFilename)
        }
        cache = links
        dirty = true
        pending.append(LogLine(put: links[index]))
        if save { saveLocked() }
        return true
    }

    /// Writes pending changes made with `save: false`.
    func flush() {
        lock.lock()
        defer { lock.unlock() }
        if dirty { saveLocked() }
    }

    // MARK: Encoding

    static func encode(_ links: [PhotoLink], log: String? = nil) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(FileContents(version: currentVersion, links: links, log: log))
    }

    /// nil when the data is not a link file at all.
    static func decode(_ data: Data) -> [PhotoLink]? {
        decodeFile(data)?.links
    }

    /// The records and the id of the log the file already took in (nil: none, or an older file).
    static func decodeFile(_ data: Data) -> (links: [PhotoLink], log: String?)? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let file = try? decoder.decode(LossyFile.self, from: data) {
            return (file.links, file.log)
        }
        if let list = try? decoder.decode(LossyList.self, from: data) {
            return (list.links, nil)
        }
        return nil
    }

    // MARK: Private

    private struct FileContents: Encodable {
        let version: Int
        let links: [PhotoLink]
        /// The log whose changes `links` already holds.
        let log: String?

        private enum CodingKeys: String, CodingKey { case version, links, log }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(version, forKey: .version)
            try container.encode(links, forKey: .links)
            try container.encodeIfPresent(log, forKey: .log)
        }
    }

    private struct LossyFile: Decodable {
        let links: [PhotoLink]
        let log: String?

        private enum CodingKeys: String, CodingKey { case version, links, log }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            log = (try? container.decodeIfPresent(String.self, forKey: .log)) ?? nil
            // A `links` value that cannot be read makes the whole file unreadable (it is moved aside,
            // never overwritten with an empty list; finding 20).
            if container.contains(.links) {
                links = try container.decode(LossyList.self, forKey: .links).links
            } else {
                links = []
            }
        }
    }

    private struct LossyList: Decodable {
        let links: [PhotoLink]

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            var result: [PhotoLink] = []
            while !container.isAtEnd {
                if let link = try? container.decode(PhotoLink.self) {
                    result.append(link)
                } else {
                    // Skip the broken element (a failed decode does not advance the container).
                    _ = try? container.decode(Skip.self)
                }
            }
            links = result
        }
    }

    private struct Skip: Decodable {
        init(from decoder: Decoder) throws {}
    }

    private func loadLocked() -> [PhotoLink] {
        if let cache {
            guard snapshotUnreadable else { return cache }
            return retrySnapshotLocked(cache)
        }
        var links: [PhotoLink] = []
        var taken: String?
        let snapshot = ChangeLog.readSnapshot(fileURL)
        if case .unreadable = snapshot { snapshotUnreadable = true }
        if case .data(let data) = snapshot {
            if let decoded = PhotoLinkStore.decodeFile(data) {
                links = decoded.links
                taken = decoded.log
                snapshotBytes = data.count
            } else {
                // Keep the unreadable file for inspection instead of overwriting it.
                let aside = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("links.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: aside)
            }
        }
        // Then the changes since, unless the file already took this log in (the app ended before removing it). A
        // log that cannot be read is waited for like the file: never removed, never taken for "no changes".
        guard let lines = ChangeLog.read(logURL) else {
            snapshotUnreadable = true
            cache = links
            return links
        }
        if let id = PhotoLinkStore.applyLog(lines, takenBy: taken, to: &links) {
            logID = id
            logBytes = ChangeLog.size(logURL)
        } else if !lines.isEmpty {
            // Already in the file (or not a log): the next change starts a new one.
            try? FileManager.default.removeItem(at: logURL)
        }
        cache = links
        return links
    }

    /// Applies a log's records to `links` unless the file that holds `links` already took that log in (`taken`).
    /// Returns the log's id when it was applied.
    private static func applyLog(_ lines: [Data], takenBy taken: String?, to links: inout [PhotoLink]) -> String? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let first = lines.first.flatMap { try? decoder.decode(LogLine.self, from: $0) }
        guard let id = first?.log, id != taken else { return nil }
        for line in lines.dropFirst() {
            guard let change = try? decoder.decode(LogLine.self, from: line) else { continue }
            if let added = change.add {
                // A block written again after a write that failed part-way (a full device) is in the log twice:
                // the record is kept once.
                if let index = links.firstIndex(where: { $0.id == added.id }) {
                    links[index] = added
                } else {
                    links.append(added)
                }
            } else if let changed = change.put, let index = links.firstIndex(where: { $0.id == changed.id }) {
                links[index] = changed
            }
        }
        return id
    }

    /// The file could not be read before: tries again, and once it can be, puts the records added or changed since
    /// over its own and writes the whole file at once (the log may be one the file already took in).
    private func retrySnapshotLocked(_ partial: [PhotoLink]) -> [PhotoLink] {
        guard let lines = ChangeLog.read(logURL) else { return partial }
        let snapshot = ChangeLog.readSnapshot(fileURL)
        if case .unreadable = snapshot { return partial }
        snapshotUnreadable = false
        var merged: [PhotoLink] = []
        var taken: String?
        if case .data(let data) = snapshot {
            if let decoded = PhotoLinkStore.decodeFile(data) {
                merged = decoded.links
                taken = decoded.log
            } else {
                // Damaged: kept for inspection, as when it is first read.
                let aside = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("links.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: aside)
            }
        }
        // The log's records (some only there), then this run's over them; the whole file written below holds them
        // all before the log is removed.
        if let id = PhotoLinkStore.applyLog(lines, takenBy: taken, to: &merged), logID == nil { logID = id }
        var index: [String: Int] = [:]
        for (position, link) in merged.enumerated() { index[link.id] = position }
        for link in partial {
            if let position = index[link.id] {
                merged[position] = link
            } else {
                index[link.id] = merged.count
                merged.append(link)
            }
        }
        cache = merged
        dirty = true
        writeWholeLocked()
        return merged
    }

    /// Appends what changed to the log (starting one when there is none); writes the whole file instead when that
    /// fails, and again once the log has grown (`ChangeLog.shouldFold`).
    private func saveLocked() {
        guard cache != nil else { return }
        guard !pending.isEmpty else {
            if dirty { writeWholeLocked() }
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        do {
            var lines: [Data] = []
            let id = logID ?? UUID().uuidString
            if logID == nil {
                // Never over a log that could not be read: its records may be only there. Kept in memory until it can.
                if snapshotUnreadable, FileManager.default.fileExists(atPath: logURL.path) { return }
                // A new log: nothing may be left of an earlier one.
                try? FileManager.default.removeItem(at: logURL)
                logBytes = 0
                lines.append(try encoder.encode(LogLine(log: id)))
            }
            for change in pending { lines.append(try encoder.encode(change)) }
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ChangeLog.append(lines, to: logURL)
            logID = id
            logBytes += lines.reduce(0) { $0 + $1.count + 1 }
            pending = []
            dirty = false
        } catch {
            writeWholeLocked()
            return
        }
        if ChangeLog.shouldFold(logBytes: logBytes, snapshotBytes: snapshotBytes) { writeWholeLocked() }
    }

    /// Writes every record to the file, naming the log it takes in, then removes that log.
    private func writeWholeLocked() {
        // Never from records that lack the file's own (it could not be read): they stay in the log.
        guard let links = cache, !snapshotUnreadable else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PhotoLinkStore.encode(links, log: logID)
            try data.write(to: fileURL, options: .atomic)
            snapshotBytes = data.count
            dirty = false
            pending = []
        } catch {
            // Kept dirty; the next save tries again.
            return
        }
        try? FileManager.default.removeItem(at: logURL)
        logID = nil
        logBytes = 0
    }
}

extension CameraModel {
    /// The camera whose Documents folder contains `url`, if any.
    static func inferred(from url: URL) -> CameraModel? {
        let components = url.standardizedFileURL.pathComponents
        return CameraModel.allCases.first { components.contains($0.folderName) }
    }
}
