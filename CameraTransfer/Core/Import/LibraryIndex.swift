import Foundation
import Photos

// "Already in Photos": an on-device index of the whole Photos library (Full library access only),
// matched against import candidates. Nothing leaves the device.

/// What the index keeps per Photos asset.
struct LibraryAssetRecord: Codable, Hashable, Sendable {
    var id: String
    /// Original file names of the asset's resources (uppercased), primary first. A RAW+JPEG item has both.
    var filenames: [String]
    /// `PHAsset.creationDate` in whole seconds (a real instant).
    var created: Int64?
    var width: Int
    var height: Int
}

/// Matching (pure).
struct LibraryIndexProvider: ImportedItemProvider {
    private let byName: [String: [LibraryAssetRecord]]

    init(records: [LibraryAssetRecord]) {
        var map: [String: [LibraryAssetRecord]] = [:]
        for record in records {
            for name in Set(record.filenames) {
                map[name, default: []].append(record)
            }
        }
        byName = map
    }

    var isEmpty: Bool { byName.isEmpty }

    func importedReason(for item: ImportItem) -> ImportedReason? {
        let name = item.filename.uppercased()
        guard let candidates = byName[name] else { return nil }
        return candidates.contains { LibraryIndexProvider.matches($0, item: item, name: name) } ? .inPhotosLibrary : nil
    }

    static func matches(_ record: LibraryAssetRecord, item: ImportItem, name: String) -> Bool {
        guard let created = record.created else { return false }
        // Photos' creation date is a real instant; the camera's EXIF time is zone-less, so whole-hour
        // differences are accepted (`ContentIdentity.timesAgree`).
        let itemSecond: Int64
        if let capture = item.captureDate {
            itemSecond = Int64(capture.timeIntervalSince1970.rounded(.down))
        } else if let modified = item.modified {
            itemSecond = Int64(modified.timeIntervalSince1970.rounded(.down))
        } else {
            return false
        }
        guard ContentIdentity.timesAgree(created, itemSecond, tolerance: 2) else { return false }
        // Pixel dimensions, when both are known and the file is the asset's primary (a RAW's size can
        // differ from the JPEG's).
        if let width = item.pixelWidth, let height = item.pixelHeight, width > 0, height > 0,
           record.width > 0, record.height > 0, item.kind != .raw, record.filenames.first == name {
            let same = (width == record.width && height == record.height) || (width == record.height && height == record.width)
            if !same { return false }
        }
        return true
    }
}

/// Builds and persists the index with PhotoKit, incrementally via persistent change tokens.
final class LibraryIndexStore: @unchecked Sendable {
    static let shared = LibraryIndexStore(directory: ImportPaths.root.appendingPathComponent("LibraryIndex", isDirectory: true))

    let directory: URL
    private let lock = NSLock()
    private var cache: [LibraryAssetRecord]?

    init(directory: URL) {
        self.directory = directory
    }

    private var recordsURL: URL { directory.appendingPathComponent("records.json") }
    private var tokenURL: URL { directory.appendingPathComponent("token.data") }

    func records() -> [LibraryAssetRecord] {
        lock.lock()
        defer { lock.unlock() }
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: recordsURL)).flatMap { try? JSONDecoder().decode([LibraryAssetRecord].self, from: $0) } ?? []
        cache = loaded
        return loaded
    }

    var hasIndex: Bool { FileManager.default.fileExists(atPath: recordsURL.path) }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        cache = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func save(_ records: [LibraryAssetRecord], token: PHPersistentChangeToken?) {
        lock.lock()
        defer { lock.unlock() }
        cache = records
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: recordsURL, options: .atomic)
            if let token,
               let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) {
                try data.write(to: tokenURL, options: .atomic)
            }
        } catch {
            ImportLog.shared.append("Could not save the Photos index: \(error.localizedDescription)")
        }
    }

    private func loadToken() -> PHPersistentChangeToken? {
        guard let data = try? Data(contentsOf: tokenURL) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: PHPersistentChangeToken.self, from: data)
    }

    static func record(for asset: PHAsset) -> LibraryAssetRecord {
        let resources = PHAssetResource.assetResources(for: asset)
        var names: [String] = []
        for resource in resources {
            switch resource.type {
            case .photo, .video, .alternatePhoto, .fullSizePhoto, .fullSizeVideo:
                let name = resource.originalFilename.uppercased()
                if !name.isEmpty && !names.contains(name) { names.append(name) }
            default:
                break
            }
        }
        return LibraryAssetRecord(id: asset.localIdentifier,
                                  filenames: names,
                                  created: asset.creationDate.map { Int64($0.timeIntervalSince1970.rounded(.down)) },
                                  width: asset.pixelWidth,
                                  height: asset.pixelHeight)
    }

    /// Brings the index up to date. Incremental when a saved change token is still valid; otherwise a
    /// full pass in chunks. Runs off the main thread; `progress(done, total)`; cancellable.
    func update(progress: @escaping (Int, Int) -> Void, isCancelled: @escaping () -> Bool) async throws -> [LibraryAssetRecord] {
        guard PhotoAccess.hasFullLibrary() else { return [] }
        let existing = records()
        let token = loadToken()
        return try await Task.detached(priority: .utility) { [self] () throws -> [LibraryAssetRecord] in
            let library = PHPhotoLibrary.shared()
            let newToken = library.currentChangeToken
            if let token, !existing.isEmpty {
                do {
                    let changes = try library.fetchPersistentChanges(since: token)
                    var deleted: Set<String> = []
                    var touched: Set<String> = []
                    for change in changes {
                        let details = try change.changeDetails(for: .asset)
                        deleted.formUnion(details.deletedLocalIdentifiers)
                        touched.formUnion(details.insertedLocalIdentifiers)
                        touched.formUnion(details.updatedLocalIdentifiers)
                    }
                    var byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
                    for id in deleted { byID[id] = nil }
                    let ids = Array(touched.subtracting(deleted))
                    var done = 0
                    var start = 0
                    while start < ids.count {
                        if isCancelled() { throw CancellationError() }
                        let chunk = Array(ids[start..<min(start + 500, ids.count)])
                        let assets = PHAsset.fetchAssets(withLocalIdentifiers: chunk, options: nil)
                        assets.enumerateObjects { asset, _, _ in
                            byID[asset.localIdentifier] = LibraryIndexStore.record(for: asset)
                        }
                        done += chunk.count
                        progress(done, ids.count)
                        start += 500
                    }
                    let result = Array(byID.values)
                    self.save(result, token: newToken)
                    return result
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // Token expired or unreadable: rebuild below.
                    ImportLog.shared.append("Photos index: rebuilding (\(error.localizedDescription))")
                }
            }
            let options = PHFetchOptions()
            options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
            let assets = PHAsset.fetchAssets(with: options)
            let total = assets.count
            var result: [LibraryAssetRecord] = []
            result.reserveCapacity(total)
            var index = 0
            while index < total {
                if isCancelled() { throw CancellationError() }
                let end = min(index + 500, total)
                autoreleasepool {
                    for position in index..<end {
                        result.append(LibraryIndexStore.record(for: assets.object(at: position)))
                    }
                }
                index = end
                progress(index, total)
            }
            self.save(result, token: newToken)
            return result
        }.value
    }
}
