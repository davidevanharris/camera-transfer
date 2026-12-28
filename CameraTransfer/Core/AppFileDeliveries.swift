import Foundation

/// What the app knows about the files it keeps in its own folders (Documents/<Camera>/...):
/// - which of them reached Photos (read back, see `PhotosVerifier`), by path;
/// - camera downloads still on their way to Photos ("pending"), which survive the app being
///   suspended or ended and are finished on the next launch or connection;
/// - camera files (by their camera key) whose destination was satisfied, so "Download all new" can
///   tell a delivered file from one that was only marked downloaded.
/// Stored as one JSON file in Application Support (not visible in the Files app).
final class AppFileDeliveries: @unchecked Sendable {
    static let shared = AppFileDeliveries(fileURL: LibraryStore.shared.indexDirectory.appendingPathComponent("app-file-deliveries.json"),
                                          documentsURL: LibraryStore.shared.documentsURL)

    /// A file of the app that was sent to Photos.
    struct Record: Codable, Equatable, Sendable {
        var path: String
        var asset: String?
        var check: PhotosCheck
        var album: String?
        var at: Date
    }

    /// A camera download (a photo, a JPEG+RAW pair or a video) meant for Photos and not there yet.
    struct Pending: Codable, Equatable, Identifiable, Sendable {
        /// Paths relative to Documents, primary first (the RAW of a pair second).
        var files: [String]
        var camera: String
        /// The camera's keys for the files (`RemotePhoto.id` and `AutoTransferKeys.key`), marked
        /// downloaded once Photos has the item.
        var remoteKeys: [String]
        var kind: PhotosExpectation.Kind
        var downloadedAt: Date
        var attempts: Int = 0
        var lastError: String?
        /// The Photos item an attempt created, recorded when Photos handed out its identifier (before
        /// the change was committed). A later attempt reads it back first, so an attempt cut off after
        /// Photos kept the item (the app suspended or ended) never adds it a second time.
        var asset: String?
        /// In Photos (found under `asset`), its RAW still to be checked: not delivered before that.
        var rawCheckPending: Bool?

        var id: String { files.first ?? "" }
        var cameraModel: CameraModel? { CameraModel(rawValue: camera) }
    }

    /// Where a camera file's destination was satisfied.
    enum Delivered: String, Codable, Sendable {
        case photosConfirmed
        case photosUnconfirmed
        case keptInApp
    }

    private struct Contents: Codable {
        var records: [String: Record] = [:]
        var pending: [Pending] = []
        /// "<camera>|<remote key>" -> how it was delivered.
        var delivered: [String: Delivered] = [:]
        /// Camera files being downloaded or downloaded and checked whose item is not complete yet
        /// (a JPEG whose RAW was still to come when the download stopped): path relative to Documents
        /// -> the camera file's key (`AutoTransferKeys.key`). The next attempt uses the file again
        /// instead of downloading a second copy. Optional: files written before it existed decode.
        var partial: [String: String]?
    }

    let fileURL: URL
    let documentsURL: URL
    private let lock = NSLock()
    private var cache: Contents?
    /// Writes the file (replaced in tests by one that fails, as on a full device).
    private let writer: (Data, URL) throws -> Void
    private var failedWrites = 0

    /// How many writes of this record failed so far in this run (compare before and after a step).
    var writeFailures: Int {
        lock.lock()
        defer { lock.unlock() }
        return failedWrites
    }

    init(fileURL: URL, documentsURL: URL,
         writer: @escaping (Data, URL) throws -> Void = { data, url in try data.write(to: url, options: .atomic) }) {
        self.fileURL = fileURL
        self.documentsURL = documentsURL
        self.writer = writer
    }

    // MARK: Paths

    private var documentsPath: String {
        documentsURL.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// The path relative to Documents, or nil for files outside it (staging, temporary files).
    func relativePath(_ url: URL) -> String? {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let root = documentsPath
        guard path.hasPrefix(root + "/") else { return nil }
        return String(path.dropFirst(root.count + 1))
    }

    func url(forRelativePath path: String) -> URL {
        documentsURL.appendingPathComponent(path)
    }

    // MARK: Records

    /// Records what Photos did with files of the app (no-op for files outside Documents).
    func recordPhotos(files: [URL], asset: String?, check: PhotosCheck, album: String?, at date: Date = Date()) {
        let paths = files.compactMap(relativePath)
        guard !paths.isEmpty else { return }
        mutate { contents in
            for path in paths {
                if case .notKept = check, let earlier = contents.records[path], earlier.check.reachedPhotos {
                    // A failed retry never hides an earlier delivery.
                    continue
                }
                contents.records[path] = Record(path: path, asset: asset, check: check, album: album, at: date)
            }
        }
    }

    func record(for url: URL) -> Record? {
        guard let path = relativePath(url) else { return nil }
        return read { $0.records[path] }
    }

    func allRecords() -> [String: Record] {
        read { $0.records }
    }

    // MARK: Delivered camera files

    private static func deliveredKey(_ camera: CameraModel, _ key: String) -> String { camera.rawValue + "|" + key }

    func markDelivered(_ keys: [String], camera: CameraModel, as how: Delivered) {
        mutate { contents in
            for key in keys { contents.delivered[AppFileDeliveries.deliveredKey(camera, key)] = how }
        }
    }

    func delivered(_ key: String, camera: CameraModel) -> Delivered? {
        read { $0.delivered[AppFileDeliveries.deliveredKey(camera, key)] }
    }

    // MARK: Pending

    func pending(camera: CameraModel? = nil) -> [Pending] {
        read { contents in
            camera.map { camera in contents.pending.filter { $0.camera == camera.rawValue } } ?? contents.pending
        }
    }

    /// The camera keys of files waiting for Photos (never downloaded again, never "new").
    func pendingKeys(camera: CameraModel) -> Set<String> {
        Set(pending(camera: camera).flatMap(\.remoteKeys))
    }

    /// Records a download waiting for Photos (its files stop being partial in the same write). Returns
    /// the error when the record could not be written (a full device): the caller must not send the
    /// item to Photos then, or a later launch would not know it is there and add it a second time.
    @discardableResult
    func addPending(_ item: Pending) -> Error? {
        mutate { contents in
            contents.pending.removeAll { $0.id == item.id }
            contents.pending.append(item)
            for path in item.files { contents.partial?.removeValue(forKey: path) }
        }
    }

    func updatePending(id: String, _ change: (inout Pending) -> Void) {
        mutate { contents in
            if let index = contents.pending.firstIndex(where: { $0.id == id }) {
                change(&contents.pending[index])
            }
        }
    }

    func removePending(id: String) {
        mutate { contents in contents.pending.removeAll { $0.id == id } }
    }

    // MARK: Partial downloads

    /// Reserves `path` for the camera file `key` (recorded before the download starts, so a file
    /// that arrived just before the app ended is recognized and used again).
    func addPartial(path: String, key: String) {
        mutate { contents in
            var partial = contents.partial ?? [:]
            partial[path] = key
            contents.partial = partial
        }
    }

    func removePartial(paths: [String]) {
        guard !paths.isEmpty else { return }
        mutate { contents in
            for path in paths { contents.partial?.removeValue(forKey: path) }
        }
    }

    /// Where an earlier, unfinished attempt put this camera file (nil: none).
    func partialPath(forKey key: String) -> String? {
        read { contents in contents.partial?.first(where: { $0.value == key })?.key }
    }

    /// Files of unfinished items (never offered as "not added to Photos": the item finishes them).
    func partialPaths() -> Set<String> {
        read { contents in Set((contents.partial ?? [:]).keys) }
    }

    // MARK: Storage

    private func read<T>(_ body: (Contents) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(loadLocked())
    }

    /// Changes the contents (at once for this run) and writes them; returns the write's error.
    @discardableResult
    private func mutate(_ body: (inout Contents) -> Void) -> Error? {
        lock.lock()
        defer { lock.unlock() }
        var contents = loadLocked()
        body(&contents)
        cache = contents
        let error = saveLocked(contents)
        if error != nil { failedWrites += 1 }
        return error
    }

    private func loadLocked() -> Contents {
        if let cache { return cache }
        var loaded = Contents()
        if let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode(Contents.self, from: data) {
                loaded = decoded
            } else {
                // Never overwrite an unreadable file silently: keep it aside.
                let aside = fileURL.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: aside)
            }
        }
        cache = loaded
        return loaded
    }

    private func saveLocked(_ contents: Contents) -> Error? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(contents)
            try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writer(data, fileURL)
            return nil
        } catch {
            return error
        }
    }
}

// MARK: - Is a file of the app also in Photos?

/// Whether a file kept in this app is also in Photos, as far as the app's records and (when access
/// allows) Photos itself say.
enum AppFilePhotosStatus: Equatable, Sendable {
    /// In Photos: `confirmed` when read back (or found in the library), false when it was sent with
    /// add-only access and cannot be checked.
    case inPhotos(confirmed: Bool)
    /// Not in Photos (no record, or the record's item is gone, and Photos was checked).
    case onlyHere
    /// The app has no record and cannot read Photos to check.
    case unknown

    var isInPhotos: Bool {
        if case .inPhotos = self { return true }
        return false
    }
}

/// What the app knows about one local file (pure input).
struct AppFileFacts: Equatable, Sendable {
    var relativePath: String
    var name: String
    var camera: CameraModel?
    /// Capture second (EXIF) when readable.
    var captureSecond: Int64?
}

/// Everything the status check uses (pure; built once per screen load).
struct PhotosKnowledge: Sendable {
    var records: [String: AppFileDeliveries.Record]
    /// Uppercased original file name (primary and RAW) -> links.
    var links: [String: [PhotoLink]]
    /// Assets the app read back now (nil: it cannot read Photos).
    var existingAssets: Set<String>?
    /// Uppercased file name -> creation seconds of library items with that name (nil: no index).
    var library: [String: [Int64?]]?

    init(records: [String: AppFileDeliveries.Record], links: [PhotoLink], existingAssets: Set<String>?,
         library: [LibraryAssetRecord]?) {
        self.records = records
        var byName: [String: [PhotoLink]] = [:]
        for link in links where link.state != .deletedByUser {
            if !link.originalFilename.isEmpty { byName[link.originalFilename.uppercased(), default: []].append(link) }
            if let raw = link.rawFilename { byName[raw.uppercased(), default: []].append(link) }
        }
        self.links = byName
        self.existingAssets = existingAssets
        if let library {
            var map: [String: [Int64?]] = [:]
            for record in library {
                for name in record.filenames { map[name, default: []].append(record.created) }
            }
            self.library = map
        } else {
            self.library = nil
        }
    }

    private func assetExists(_ id: String) -> Bool? {
        existingAssets.map { $0.contains(id) }
    }

    private static func timesAgree(_ a: Int64?, _ b: Int64?) -> Bool {
        guard let a, let b else { return true }
        return ContentIdentity.timesAgree(a, b, tolerance: 2)
    }

    func status(_ file: AppFileFacts) -> AppFilePhotosStatus {
        if let record = records[file.relativePath], record.check.reachedPhotos {
            if let asset = record.asset, assetExists(asset) == false {
                // Sent and kept once, gone now (deleted in Photos): only here.
                return .onlyHere
            }
            return .inPhotos(confirmed: record.check == .confirmed || existingAssets != nil)
        }
        let name = file.name.uppercased()
        let candidates = (links[name] ?? []).filter { link in
            (link.camera == nil || file.camera == nil || link.camera == file.camera)
                && PhotosKnowledge.timesAgree(link.captureTime.map { Int64($0.date.timeIntervalSince1970.rounded(.down)) }, file.captureSecond)
        }
        if !candidates.isEmpty {
            guard existingAssets != nil else { return .inPhotos(confirmed: false) }
            if candidates.contains(where: { assetExists($0.localIdentifier) == true }) { return .inPhotos(confirmed: true) }
        }
        if let library, let created = library[name] {
            if file.captureSecond == nil || created.contains(where: { PhotosKnowledge.timesAgree($0, file.captureSecond) }) {
                return .inPhotos(confirmed: true)
            }
        }
        return existingAssets == nil ? .unknown : .onlyHere
    }

    /// Whether a camera file (by name and date) reached Photos, for files with no local copy.
    func cameraFileInPhotos(name: String, camera: CameraModel, date: Date?) -> Bool {
        let facts = AppFileFacts(relativePath: "", name: name, camera: camera,
                                 captureSecond: date.map { Int64($0.timeIntervalSince1970.rounded(.down)) })
        return status(facts).isInPhotos
    }

    /// Asset identifiers worth checking with Photos (records and links).
    static func identifiersToCheck(records: [String: AppFileDeliveries.Record], links: [PhotoLink]) -> [String] {
        Array(Set(records.values.compactMap(\.asset) + links.map(\.localIdentifier)))
    }
}

/// Loads `PhotosKnowledge` from the stores and Photos (off the main thread).
enum PhotosKnowledgeLoader {
    static func load(deliveries: AppFileDeliveries = .shared, linkStore: PhotoLinkStore = .shared,
                     reader: PhotosAssetReading = LivePhotosReader()) -> PhotosKnowledge {
        let records = deliveries.allRecords()
        let links = linkStore.allLinks()
        var existing: Set<String>?
        if reader.canRead {
            let ids = PhotosKnowledge.identifiersToCheck(records: records, links: links)
            var found: Set<String> = []
            var start = 0
            while start < ids.count {
                let chunk = Array(ids[start..<min(start + 400, ids.count)])
                found.formUnion(reader.existing(chunk))
                start += 400
            }
            existing = found
        }
        let library: [LibraryAssetRecord]? = PhotoAccess.hasFullLibrary() && LibraryIndexStore.shared.hasIndex
            ? LibraryIndexStore.shared.records() : nil
        return PhotosKnowledge(records: records, links: links, existingAssets: existing, library: library)
    }

    private static let captureCacheLock = NSLock()
    nonisolated(unsafe) private static var captureCache: [String: (modified: Date, second: Int64?)] = [:]

    /// Capture second of a photo, cached by path and modification date.
    private static func captureSecond(_ file: LocalFile) -> Int64? {
        captureCacheLock.lock()
        let cached = captureCache[file.id]
        captureCacheLock.unlock()
        if let cached, cached.modified == file.modified { return cached.second }
        let second = CaptureTimeReader.read(file.url).map { Int64($0.date.timeIntervalSince1970.rounded(.down)) }
        captureCacheLock.lock()
        captureCache[file.id] = (file.modified, second)
        captureCacheLock.unlock()
        return second
    }

    /// Facts for local files (reads each photo's capture time once).
    static func facts(for files: [LocalFile], deliveries: AppFileDeliveries = .shared) -> [String: AppFileFacts] {
        var result: [String: AppFileFacts] = [:]
        for file in files {
            let capture: Int64?
            switch file.kind {
            case .jpeg, .raw:
                capture = captureSecond(file)
            default:
                capture = nil
            }
            result[file.id] = AppFileFacts(relativePath: deliveries.relativePath(file.url) ?? file.url.lastPathComponent,
                                           name: file.name, camera: file.camera, captureSecond: capture)
        }
        return result
    }
}
