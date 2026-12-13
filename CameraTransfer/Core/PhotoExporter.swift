import Foundation
import Photos

enum PhotoExportError: LocalizedError {
    case accessDenied

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "Adding to Photos is not allowed. You can enable \"Add Photos Only\" for Camera Transfer in Settings > Privacy & Security > Photos."
        }
    }
}

struct PhotoExportResult: Sendable {
    var added: Int = 0
    var failures: [String] = []
}

/// Photos authorization helpers. Add-only is the default; read-write is requested only when the user turns
/// on RAW pairing, and only *Limited* access (with no photos selected, so the app sees only the photos it
/// created itself) is ever used. With Full Access the app refuses to read the library at all.
enum PhotoLibraryAccess {
    static func readWriteStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    /// Limited read-write access: the only state in which the app reads anything (its own photos). Never prompts.
    static var hasLimitedAccess: Bool {
        readWriteStatus() == .limited
    }

    /// Full library access was granted. RAW pairing is blocked and nothing reads the library.
    static var hasFullAccess: Bool {
        readWriteStatus() == .authorized
    }

    static func requestReadWrite() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Pair in Photos only when the setting is on *and* access is exactly Limited.
    static func rawPairingMode(_ defaults: UserDefaults = .standard) -> RawPairingMode {
        defaults.bool(forKey: SettingsKey.rawPairingEnabled) && hasLimitedAccess ? .pairInPhotos : .storeInApp
    }
}

/// Carries the placeholder identifier out of a `performChanges` block.
final class CreatedAssetBox: @unchecked Sendable {
    var localIdentifier: String?
}

/// Adds files to the Photos library using *add-only* access (or the read-write access the user granted
/// for RAW pairing, so that the new items stay visible to the app). No library contents are read here.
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
        // With Limited access (RAW pairing), new items join the app's limited selection so they can be
        // paired later. Otherwise (including Full Access) this behaves exactly as add-only: it only adds.
        var readWrite = PhotoLibraryAccess.hasLimitedAccess
        if !readWrite {
            guard await requestAddOnlyAccess() else {
                throw PhotoExportError.accessDenied
            }
        }
        var result = PhotoExportResult()
        for item in makeItems(from: urls) {
            // Read before adding: callers may delete the file once it is in Photos.
            let captureTime = item.kind == .photo ? CaptureTimeReader.read(item.primary) : nil
            do {
                let identifier = try await add(item)
                result.added += 1
                if item.kind == .photo, let identifier {
                    readWrite = PhotoLibraryAccess.hasLimitedAccess
                    let primaryIsRAW = FileKind.classify(filename: item.primary.lastPathComponent) == .raw
                    let hasRAW = primaryIsRAW || item.alternateRAW != nil
                    linkStore.add(PhotoLink(localIdentifier: identifier,
                                            camera: camera ?? CameraModel.inferred(from: item.primary),
                                            originalFilename: item.primary.lastPathComponent,
                                            captureTime: captureTime,
                                            state: hasRAW ? .paired : .jpegOnly,
                                            createdWithReadWrite: readWrite,
                                            rawFilename: primaryIsRAW ? item.primary.lastPathComponent : item.alternateRAW?.lastPathComponent))
                }
            } catch {
                result.failures.append("\(item.primary.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return result
    }

    /// Returns the new asset's local identifier (from the creation placeholder).
    private static func add(_ item: ExportItem) async throws -> String? {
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
        }
        return box.localIdentifier
    }
}
