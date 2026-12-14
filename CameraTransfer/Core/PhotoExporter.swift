import Foundation
import Photos

enum PhotoExportError: LocalizedError {
    case accessDenied

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "This app isn't allowed to add to Photos. To allow it, open \(AppIdentity.settingsPath("Photos")) › \(AppIdentity.displayName) and choose \"Add Photos Only\" or \"Full Access\"."
        }
    }
}

struct PhotoExportResult: Sendable {
    var added: Int = 0
    var failures: [String] = []
}

/// Carries the placeholder identifier out of a `performChanges` block.
final class CreatedAssetBox: @unchecked Sendable {
    var localIdentifier: String?
}

/// Carries the placeholder identifiers of a batch out of a `performChanges` block.
final class BatchIdentifierBox: @unchecked Sendable {
    var identifiers: [String: String] = [:]
}

/// Adds files to the Photos library using *add-only* access (or the read-write access the user granted,
/// so that the new items stay visible to the app; with Full library access into the chosen album). No library contents are read here.
/// Every photo added is recorded in `PhotoLinkStore` so RAWs can be paired with it later.
enum PhotoExporter {

    struct ExportItem: Sendable, Equatable {
        enum Kind: Sendable, Equatable { case photo, video }
        let primary: URL
        let kind: Kind
        /// A RAW file paired with a JPEG of the same name, added as the alternate resource.
        let alternateRAW: URL?
    }

    static func requestAddOnlyAccess() async -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            return status == .authorized || status == .limited
        @unknown default:
            return false
        }
    }

    /// Groups JPEG + RAW files with the same base name into one asset.
    static func makeItems(from urls: [URL]) -> [ExportItem] {
        var items: [ExportItem] = []
        var consumed: Set<URL> = []
        let photoLikeOther: Set<String> = ["heic", "heif", "hif", "png", "tif", "tiff"]

        func key(_ url: URL) -> String {
            url.deletingPathExtension().path.lowercased()
        }

        let rawByKey: [String: URL] = Dictionary(
            urls.filter { FileKind.classify(filename: $0.lastPathComponent) == .raw }.map { (key($0), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for url in urls where !consumed.contains(url) {
            let kind = FileKind.classify(filename: url.lastPathComponent)
            switch kind {
            case .jpeg:
                let raw = rawByKey[key(url)]
                if let raw { consumed.insert(raw) }
                consumed.insert(url)
                items.append(ExportItem(primary: url, kind: .photo, alternateRAW: raw))
            case .raw:
                // Added on its own only if no JPEG twin exists in the selection.
                let hasJPEGTwin = urls.contains {
                    FileKind.classify(filename: $0.lastPathComponent) == .jpeg && key($0) == key(url)
                }
                if !hasJPEGTwin {
                    consumed.insert(url)
                    items.append(ExportItem(primary: url, kind: .photo, alternateRAW: nil))
                }
            case .video:
                consumed.insert(url)
                items.append(ExportItem(primary: url, kind: .video, alternateRAW: nil))
            case .other:
                if photoLikeOther.contains(url.pathExtension.lowercased()) {
                    consumed.insert(url)
                    items.append(ExportItem(primary: url, kind: .photo, alternateRAW: nil))
                }
            }
        }
        return items
    }

    /// Adds `urls` to Photos. `camera` is recorded with each photo (inferred from the file's folder if nil).
    static func export(_ urls: [URL], camera: CameraModel? = nil, linkStore: PhotoLinkStore = .shared) async throws -> PhotoExportResult {
        // With read-write access (Limited or Full), new items stay visible to the app so they can be
        // paired later. Otherwise this only adds.
        var readWrite = PhotoAccess.canReadOwnAssets
        if !readWrite {
            guard await requestAddOnlyAccess() else {
                throw PhotoExportError.accessDenied
            }
        }
        let album = try? await PhotoAlbums.resolveTarget()
        var result = PhotoExportResult()
        for item in makeItems(from: urls) {
            // Read before adding: callers may delete the file once it is in Photos.
            let captureTime = item.kind == .photo ? CaptureTimeReader.read(item.primary) : nil
            let body = item.kind == .photo ? CameraBody.read(item.primary) : .unknown
            do {
                let identifier = try await add(item, album: album)
                result.added += 1
                if item.kind == .photo, let identifier {
                    readWrite = PhotoAccess.canReadOwnAssets
                    let primaryIsRAW = FileKind.classify(filename: item.primary.lastPathComponent) == .raw
                    let hasRAW = primaryIsRAW || item.alternateRAW != nil
                    linkStore.add(PhotoLink(localIdentifier: identifier,
                                            camera: camera ?? body.camera ?? CameraModel.inferred(from: item.primary),
                                            originalFilename: item.primary.lastPathComponent,
                                            captureTime: captureTime,
                                            state: hasRAW ? .paired : .jpegOnly,
                                            createdWithReadWrite: readWrite,
                                            rawFilename: primaryIsRAW ? item.primary.lastPathComponent : item.alternateRAW?.lastPathComponent,
                                            cameraSerial: body.serial))
                }
            } catch {
                result.failures.append("\(item.primary.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return result
    }

    /// Adds one item (a photo, a RAW+JPEG pair or a video) from file URLs, records it in
    /// `PhotoLinkStore`, and returns the new asset's local identifier. Used by the importer.
    static func addItem(primary: URL, alternateRAW: URL?, isVideo: Bool, camera: CameraModel?,
                        captureDate: Date?, linkStore: PhotoLinkStore = .shared) async throws -> String? {
        if !PhotoAccess.canReadOwnAssets {
            guard await requestAddOnlyAccess() else { throw PhotoExportError.accessDenied }
        }
        let album = try? await PhotoAlbums.resolveTarget()
        let item = ExportItem(primary: primary, kind: isVideo ? .video : .photo, alternateRAW: alternateRAW)
        let identifier = try await add(item, album: album)
        if !isVideo, let identifier {
            let primaryIsRAW = FileKind.classify(filename: primary.lastPathComponent) == .raw
            let captureTime = captureDate.map { CaptureTime(date: $0, isApproximate: false) } ?? CaptureTimeReader.read(primary)
            let body = CameraBody.read(primary)
            linkStore.add(PhotoLink(localIdentifier: identifier,
                                    camera: camera ?? body.camera,
                                    originalFilename: primary.lastPathComponent,
                                    captureTime: captureTime,
                                    state: (primaryIsRAW || alternateRAW != nil) ? .paired : .jpegOnly,
                                    createdWithReadWrite: PhotoAccess.canReadOwnAssets,
                                    rawFilename: primaryIsRAW ? primary.lastPathComponent : alternateRAW?.lastPathComponent,
                                    cameraSerial: body.serial))
        }
        return identifier
    }

    /// One item of `addBatch`.
    struct BatchEntry: Sendable {
        /// The caller's id for the item (the import unit id).
        let id: String
        let primary: URL
        let alternateRAW: URL?
        let isVideo: Bool
        let camera: CameraModel?
        let captureDate: Date?
    }

    /// Adds several items in ONE Photos change (atomic: all or none) and records them in
    /// `PhotoLinkStore` with a single write. Each item gets its own creation request and placeholder,
    /// so the result says which asset belongs to which entry. `willCommit` receives entry id -> asset
    /// identifier inside the change block, before Photos commits it. Returns the same mapping.
    static func addBatch(_ entries: [BatchEntry], album: PHAssetCollection?,
                         willCommit: @escaping ([String: String]) -> Void,
                         linkStore: PhotoLinkStore = .shared) async throws -> [String: String] {
        guard !entries.isEmpty else { return [:] }
        let box = BatchIdentifierBox()
        try await PHPhotoLibrary.shared().performChanges {
            var placeholders: [PHObjectPlaceholder] = []
            var identifiers: [String: String] = [:]
            for entry in entries {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                options.originalFilename = entry.primary.lastPathComponent
                if entry.isVideo {
                    request.addResource(with: .video, fileURL: entry.primary, options: options)
                } else {
                    request.addResource(with: .photo, fileURL: entry.primary, options: options)
                    if let raw = entry.alternateRAW {
                        let rawOptions = PHAssetResourceCreationOptions()
                        rawOptions.shouldMoveFile = false
                        rawOptions.originalFilename = raw.lastPathComponent
                        request.addResource(with: .alternatePhoto, fileURL: raw, options: rawOptions)
                    }
                }
                if let placeholder = request.placeholderForCreatedAsset {
                    placeholders.append(placeholder)
                    identifiers[entry.id] = placeholder.localIdentifier
                }
            }
            if let album, !placeholders.isEmpty, let albumRequest = PHAssetCollectionChangeRequest(for: album) {
                albumRequest.addAssets(placeholders as NSArray)
            }
            box.identifiers = identifiers
            willCommit(identifiers)
        }
        let identifiers = box.identifiers
        let readWrite = PhotoAccess.canReadOwnAssets
        for entry in entries where !entry.isVideo {
            guard let identifier = identifiers[entry.id] else { continue }
            let primaryIsRAW = FileKind.classify(filename: entry.primary.lastPathComponent) == .raw
            let captureTime = entry.captureDate.map { CaptureTime(date: $0, isApproximate: false) } ?? CaptureTimeReader.read(entry.primary)
            let body = CameraBody.read(entry.primary)
            linkStore.add(PhotoLink(localIdentifier: identifier,
                                    camera: entry.camera ?? body.camera,
                                    originalFilename: entry.primary.lastPathComponent,
                                    captureTime: captureTime,
                                    state: (primaryIsRAW || entry.alternateRAW != nil) ? .paired : .jpegOnly,
                                    createdWithReadWrite: readWrite,
                                    rawFilename: primaryIsRAW ? entry.primary.lastPathComponent : entry.alternateRAW?.lastPathComponent,
                                    cameraSerial: body.serial),
                          save: false)
        }
        // One write for the whole block (saving the whole link file per item grew with the library).
        linkStore.flush()
        return identifiers
    }

    /// Whether an asset exists; nil when this app cannot read its own assets (add-only access).
    static func assetExists(_ identifier: String) -> Bool? {
        guard PhotoAccess.canReadOwnAssets else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).count > 0
    }

    /// Returns the new asset's local identifier (from the creation placeholder). With an album, the
    /// asset is added to it in the same change request, so it can never end up outside the album.
    private static func add(_ item: ExportItem, album: PHAssetCollection?) async throws -> String? {
        let box = CreatedAssetBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            options.originalFilename = item.primary.lastPathComponent
            switch item.kind {
            case .photo:
                request.addResource(with: .photo, fileURL: item.primary, options: options)
                if let raw = item.alternateRAW {
                    let rawOptions = PHAssetResourceCreationOptions()
                    rawOptions.shouldMoveFile = false
                    rawOptions.originalFilename = raw.lastPathComponent
                    request.addResource(with: .alternatePhoto, fileURL: raw, options: rawOptions)
                }
            case .video:
                request.addResource(with: .video, fileURL: item.primary, options: options)
            }
            box.localIdentifier = request.placeholderForCreatedAsset?.localIdentifier
            if let album, let placeholder = request.placeholderForCreatedAsset,
               let albumRequest = PHAssetCollectionChangeRequest(for: album) {
                albumRequest.addAssets([placeholder] as NSArray)
            }
        }
        return box.localIdentifier
    }
}
