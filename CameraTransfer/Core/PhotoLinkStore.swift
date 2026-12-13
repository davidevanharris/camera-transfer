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
final class PhotoLinkStore: @unchecked Sendable {
    static let shared = PhotoLinkStore()
    static let currentVersion = 1

    let fileURL: URL
    private let lock = NSLock()
    private var cache: [PhotoLink]?
    private var dirty = false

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

    static func encode(_ links: [PhotoLink]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(FileContents(version: currentVersion, links: links))
    }

    /// nil when the data is not a link file at all.
    static func decode(_ data: Data) -> [PhotoLink]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let file = try? decoder.decode(LossyFile.self, from: data) {
            return file.links
        }
        if let list = try? decoder.decode(LossyList.self, from: data) {
            return list.links
        }
        return nil
    }

    // MARK: Private

    private struct FileContents: Encodable {
        let version: Int
        let links: [PhotoLink]
    }

    private struct LossyFile: Decodable {
        let links: [PhotoLink]

        private enum CodingKeys: String, CodingKey { case version, links }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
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
        if let cache { return cache }
        var links: [PhotoLink] = []
        if let data = try? Data(contentsOf: fileURL) {
            if let decoded = PhotoLinkStore.decode(data) {
                links = decoded
            } else {
                // Keep the unreadable file for inspection instead of overwriting it.
                let aside = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("links.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: aside)
            }
        }
        cache = links
        return links
    }

    private func saveLocked() {
        guard let links = cache else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PhotoLinkStore.encode(links).write(to: fileURL, options: .atomic)
            dirty = false
        } catch {
            // Kept dirty; the next save tries again.
        }
    }
}

extension CameraModel {
    /// The camera whose Documents folder contains `url`, if any.
    static func inferred(from url: URL) -> CameraModel? {
        let components = url.standardizedFileURL.pathComponents
        return CameraModel.allCases.first { components.contains($0.folderName) }
    }
}
