import Foundation
import CryptoKit

// Where edits live: one JSON file per photo in Application Support/Photo Edits, keyed by the
// photo's identity (a file of this app, or a Photos item). Original files are never written here
// or anywhere by the editor; saving an edit as a photo is a separate, explicit step
// (`PhotoEditSaver`).

/// Which photo an edit belongs to.
enum PhotoEditSourceID: Codable, Hashable, Sendable {
    /// A file kept in this app: its path relative to Documents (absolute for files outside it).
    case file(path: String)
    /// A Photos item.
    case photos(localIdentifier: String)
    /// The other file of a Photos item's RAW+JPEG pair (its edit is kept apart from the main file's).
    case photosAlternate(localIdentifier: String)

    /// The file key for `url` (relative to Documents when it is inside).
    static func forFile(_ url: URL, documents: URL = LibraryStore.shared.documentsURL) -> PhotoEditSourceID {
        let docs = documents.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        if path.hasPrefix(docs + "/") {
            return .file(path: String(path.dropFirst(docs.count + 1)))
        }
        return .file(path: path)
    }

    var key: String {
        switch self {
        case .file(let path): return "file:" + path
        case .photos(let id): return "photos:" + id
        case .photosAlternate(let id): return "photos-alternate:" + id
        }
    }

    /// File name of the stored edit (a hash, so names and identifiers never become paths).
    var storageName: String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + ".json"
    }
}

/// Where an edit was saved as a photo, for "what is changed where".
struct PhotoEditSaveEvent: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// A new item in Photos; the original is untouched.
        case newPhoto
        /// The Photos item's edit (Photos keeps the original; Revert in Photos removes the edit).
        case photosEdit
        /// A file written to a folder the user chose.
        case file
    }
    var kind: Kind
    var date: Date
    /// The Photos item, when known.
    var asset: String?
    var detail: String
}

/// Everything stored for one photo.
struct PhotoEditRecord: Codable, Hashable, Sendable {
    var source: PhotoEditSourceID
    var sourceName: String
    /// Byte size of the original when the edit was made (a different size means the file changed).
    var sourceSize: Int64?
    var document: PhotoEditDocument
    var history: PhotoEditHistory?
    var versions: [PhotoEditNamedVersion]
    var saves: [PhotoEditSaveEvent]

    init(source: PhotoEditSourceID, sourceName: String, sourceSize: Int64? = nil, document: PhotoEditDocument,
         history: PhotoEditHistory? = nil, versions: [PhotoEditNamedVersion] = [], saves: [PhotoEditSaveEvent] = []) {
        self.source = source
        self.sourceName = sourceName
        self.sourceSize = sourceSize
        self.document = document
        self.history = history
        self.versions = versions
        self.saves = saves
    }

    enum CodingKeys: String, CodingKey { case source, sourceName, sourceSize, document, history, versions, saves }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(PhotoEditSourceID.self, forKey: .source)
        sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName) ?? ""
        sourceSize = try c.decodeIfPresent(Int64.self, forKey: .sourceSize)
        document = try c.decode(PhotoEditDocument.self, forKey: .document)
        // A damaged history never costs the edit itself.
        history = try? c.decodeIfPresent(PhotoEditHistory.self, forKey: .history)
        versions = (try? c.decodeIfPresent([PhotoEditNamedVersion].self, forKey: .versions)) ?? []
        saves = (try? c.decodeIfPresent([PhotoEditSaveEvent].self, forKey: .saves)) ?? []
    }
}

final class PhotoEditStore: @unchecked Sendable {
    static let shared = PhotoEditStore()

    let directory: URL
    private let lock = NSLock()
    /// Writes asked for with `storeLater`, one at a time in the order asked.
    private let writeQueue = DispatchQueue(label: "Photo Edit Store writes", qos: .utility)

    init(directory: URL? = nil) {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        self.directory = directory ?? support.appendingPathComponent("Photo Edits", isDirectory: true)
    }

    private var recordsDirectory: URL { directory.appendingPathComponent("Recipes", isDirectory: true) }
    /// Copies of images used as layers.
    var layerImagesDirectory: URL { directory.appendingPathComponent("Layer Images", isDirectory: true) }
    private var presetsURL: URL { directory.appendingPathComponent("presets.json") }

    private func ensure(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func url(for source: PhotoEditSourceID) -> URL {
        recordsDirectory.appendingPathComponent(source.storageName)
    }

    // MARK: Records

    /// The stored edit, nil when there is none. Throws when one exists but cannot be read (also
    /// when it was written by a newer version): the caller must then not overwrite it.
    func load(_ source: PhotoEditSourceID) throws -> PhotoEditRecord? {
        waitForWrites()
        lock.lock()
        defer { lock.unlock() }
        let url = url(for: source)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        do {
            return try PhotoEditDocument.decoder().decode(PhotoEditRecord.self, from: data)
        } catch let error as PhotoEditDocumentError {
            throw error
        } catch {
            throw PhotoEditDocumentError.unreadable(String(describing: error).prefix(120).description)
        }
    }

    func save(_ record: PhotoEditRecord) throws {
        var record = record
        record.history = record.history?.trimmedForStorage()
        let data = try PhotoEditDocument.encoder().encode(record)
        lock.lock()
        defer { lock.unlock() }
        try ensure(recordsDirectory)
        try data.write(to: url(for: record.source), options: [.atomic])
    }

    /// Saves `record` (or removes the stored edit of `source` when `record` is nil) off the
    /// caller's thread: encoding a long history is slow. Writes happen in the order asked;
    /// reads wait for them. `failed` is called on the main actor.
    func storeLater(_ record: PhotoEditRecord?, source: PhotoEditSourceID, failed: @escaping @MainActor @Sendable (String) -> Void) {
        writeQueue.async { [self] in
            do {
                if let record { try save(record) } else { try delete(source) }
            } catch {
                let reason = error.localizedDescription
                Task { @MainActor in failed(reason) }
            }
        }
    }

    /// Returns once every write asked for with `storeLater` is done.
    func waitForWrites() {
        writeQueue.sync {}
    }

    /// Removes the app's stored edit (the recipe). Photos and files saved earlier stay.
    func delete(_ source: PhotoEditSourceID) throws {
        lock.lock()
        defer { lock.unlock() }
        let url = url(for: source)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    func hasEdit(_ source: PhotoEditSourceID) -> Bool {
        waitForWrites()
        return FileManager.default.fileExists(atPath: url(for: source).path)
    }

    /// Every readable stored edit.
    func allRecords() -> [PhotoEditRecord] {
        waitForWrites()
        lock.lock()
        defer { lock.unlock() }
        let urls = (try? FileManager.default.contentsOfDirectory(at: recordsDirectory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? PhotoEditDocument.decoder().decode(PhotoEditRecord.self, from: data)
        }
    }

    // MARK: Presets

    func userPresets() -> [PhotoEditPreset] {
        lock.lock()
        defer { lock.unlock() }
        return readPresets().presets
    }

    /// One preset that cannot be read (a newer format, damage) leaves the others readable.
    private struct LossyPreset: Decodable {
        var preset: PhotoEditPreset?
        init(from decoder: Decoder) throws { preset = try? PhotoEditPreset(from: decoder) }
    }

    /// The readable presets, and whether any saved one could not be read (the file is then never rewritten).
    private func readPresets() -> (presets: [PhotoEditPreset], unreadable: Bool) {
        guard let data = try? Data(contentsOf: presetsURL) else { return ([], false) }
        guard let all = try? PhotoEditDocument.decoder().decode([LossyPreset].self, from: data) else { return ([], true) }
        let presets = all.compactMap(\.preset)
        return (presets, presets.count != all.count)
    }

    func saveUserPresets(_ presets: [PhotoEditPreset]) throws {
        let data = try PhotoEditDocument.encoder().encode(presets.filter { !$0.isBuiltIn })
        lock.lock()
        defer { lock.unlock() }
        // Rewriting would drop the presets this version cannot read.
        if readPresets().unreadable {
            throw PhotoEditDocumentError.unreadable("a saved preset was made by another version of the app; presets are left as they are")
        }
        try ensure(directory)
        try data.write(to: presetsURL, options: [.atomic])
    }

    func allPresets() -> [PhotoEditPreset] {
        PhotoEditPreset.builtIn + userPresets()
    }

    // MARK: Layer images

    func layerImageURL(_ fileName: String) -> URL {
        layerImagesDirectory.appendingPathComponent(fileName)
    }

    /// Copies an image into the store for use as a layer; returns its file name.
    func importLayerImage(data: Data, fileExtension: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        try ensure(layerImagesDirectory)
        let name = UUID().uuidString + "." + (fileExtension.isEmpty ? "heic" : fileExtension.lowercased())
        try data.write(to: layerImagesDirectory.appendingPathComponent(name), options: [.atomic])
        return name
    }
}
