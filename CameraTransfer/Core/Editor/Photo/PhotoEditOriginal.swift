import Foundation
import CoreImage
import ImageIO
import Photos
import UniformTypeIdentifiers

// Opening the photo to edit: a file kept in this app, or a Photos item. The original is only ever
// read. RAW files are developed with the system's RAW decoder (CIRAWFilter) when it supports the
// camera; otherwise the editor says so and offers the JPEG.

/// What the editor was asked to open.
enum PhotoEditSource: Hashable, Identifiable, Sendable {
    case file(URL)
    case photosAsset(localIdentifier: String)

    var id: String {
        switch self {
        case .file(let url): return "file:" + url.path
        case .photosAsset(let id): return "photos:" + id
        }
    }
}

enum PhotoEditOpenError: LocalizedError, Equatable {
    case unreadable(String)
    case rawNotSupported(String)
    case noPhotosAccess
    case notInLibrary
    case inICloudOnly
    case notAPhoto

    var errorDescription: String? {
        switch self {
        case .unreadable(let name):
            return "\(name) could not be read as an image."
        case .rawNotSupported(let name):
            return "This version of iOS can't develop the RAW file \(name) (its camera may be newer than the system's RAW support). Edit its JPEG instead; the RAW stays unchanged."
        case .noPhotosAccess:
            return "Editing a Photos item needs access to Photos. Allow Limited or Full Access in \(AppIdentity.settingsPath("Photos")) › \(AppIdentity.displayName)."
        case .notInLibrary:
            return "The photo is no longer in Photos."
        case .inICloudOnly:
            return "The full-size original of this photo is in iCloud, not on this device, and downloading originals from iCloud is off in this app's settings (it works offline). Open the photo in Photos once so it is stored on the device, or allow iCloud originals in Settings, then try again."
        case .notAPhoto:
            return "Only photos can be edited here."
        }
    }
}

/// What the system's RAW decoder offers for the open file.
struct PhotoEditRAWInfo: Sendable, Equatable {
    var asShotTemperature: Double
    var asShotTint: Double
    var supportsLensCorrection: Bool
    var supportsLuminanceNoiseReduction: Bool
    var supportsColorNoiseReduction: Bool
    var supportsLocalToneMap: Bool
    /// The decoder's own defaults for the camera (0...1).
    var defaultLuminanceNoiseReduction: Double
    var defaultColorNoiseReduction: Double
    var defaultLocalToneMap: Double
}

/// Identifier of this app's edits in Photos' adjustment data.
enum PhotoEditPhotosFormat {
    static let identifier = "com.davidharris.CameraTransfer.photo-edit"
    static let version = "1"

    static func canHandle(_ data: PHAdjustmentData) -> Bool {
        data.formatIdentifier == identifier && data.formatVersion == version
    }

    /// The recipe as adjustment data (JSON, zlib-compressed). Photos limits the size, so very large
    /// recipes (thousands of brush points) are refused with a clear message instead of truncated.
    static let maximumBytes = 1_000_000

    static func encode(_ document: PhotoEditDocument) throws -> Data {
        let json = try document.encoded()
        let compressed = try (json as NSData).compressed(using: .zlib) as Data
        guard compressed.count <= maximumBytes else {
            throw PhotoEditSaveError.recipeTooLarge
        }
        return compressed
    }

    static func decode(_ data: Data) throws -> PhotoEditDocument {
        let json = try (data as NSData).decompressed(using: .zlib) as Data
        return try PhotoEditDocument.decode(json)
    }

    /// This app's format with a recipe this version can read. Only then may Photos hand over the plain
    /// original (to apply the recipe again): an edit saved by a newer version, or damaged, is treated as
    /// an edit made elsewhere, so it is shown as Photos renders it and never replaced without asking.
    static func canOpen(_ data: PHAdjustmentData) -> Bool {
        canHandle(data) && (try? decode(data.data)) != nil
    }
}

/// The opened original. Reads are thread-safe.
final class PhotoEditOriginal: @unchecked Sendable {
    let source: PhotoEditSource
    let sourceID: PhotoEditSourceID
    let name: String
    /// The file decoded (for Photos: the original Photos handed over).
    let url: URL
    let isRAW: Bool
    /// Oriented pixel size at full resolution.
    let fullSize: CGSize
    let rawInfo: PhotoEditRAWInfo?
    let fileSize: Int64?
    /// For files of this app: the Photos item made from the file, when the app recorded one and it
    /// still matches the file (see `PhotoEditLinkCheck`).
    let linkedAsset: String?
    /// Why a file of this app has no `linkedAsset` (nil for Photos items).
    let linkProblem: PhotoEditLinkCheck.Problem?
    /// The Photos item was edited by another app; editing starts from that version.
    let otherAppEdit: Bool
    /// The edit stored in Photos' adjustment data by this app.
    let recipeFromPhotos: PhotoEditDocument?
    /// When Photos last saved an edit of the item (set once, right after opening; nil when unknown).
    private(set) var recipeDate: Date?
    /// For a Photos item that is a RAW+JPEG pair: the pair (nil otherwise).
    let pair: PhotoEditPair?
    /// The editor may switch to the pair's other file (no edit is saved in Photos).
    let pairChoiceOffered: Bool
    /// The pair's alternate file is open (read into a temporary file), not the main one.
    let openedAlternate: Bool
    /// Said once when the editor opens (the chosen file could not be opened, so the main one was).
    let openNote: String?

    private let lock = NSLock()
    private let rawFilter: CIRAWFilter?

    private init(source: PhotoEditSource, sourceID: PhotoEditSourceID, name: String, url: URL, rawFilter: CIRAWFilter?,
                 fullSize: CGSize, rawInfo: PhotoEditRAWInfo?, fileSize: Int64?, linkedAsset: String?,
                 linkProblem: PhotoEditLinkCheck.Problem?, otherAppEdit: Bool, recipeFromPhotos: PhotoEditDocument?,
                 pair: PhotoEditPair?, pairChoiceOffered: Bool, openedAlternate: Bool, openNote: String?) {
        self.source = source
        self.sourceID = sourceID
        self.name = name
        self.url = url
        self.rawFilter = rawFilter
        self.isRAW = rawFilter != nil
        self.fullSize = fullSize
        self.rawInfo = rawInfo
        self.fileSize = fileSize
        self.linkedAsset = linkedAsset
        self.linkProblem = linkProblem
        self.otherAppEdit = otherAppEdit
        self.recipeFromPhotos = recipeFromPhotos
        self.pair = pair
        self.pairChoiceOffered = pairChoiceOffered
        self.openedAlternate = openedAlternate
        self.openNote = openNote
    }

    /// "Editing the RAW", for the line above the photo.
    var openedFileLine: String { PhotoEditOpenedFile.line(fileName: name, otherAppEdit: otherAppEdit) }

    /// The file of the pair that is open.
    var openedPairFile: PhotoEditPairFile? {
        guard let pair else { return nil }
        return openedAlternate ? (pair.mainIsRAW ? .processed : .raw) : pair.mainFile
    }

    // MARK: Opening

    static func open(_ source: PhotoEditSource) async throws -> PhotoEditOriginal {
        switch source {
        case .file(let url):
            let link = linkedItem(for: url)
            return try openFile(url, source: source, sourceID: .forFile(url), linkedAsset: link.asset, linkProblem: link.problem)
        case .photosAsset(let id):
            return try await openAsset(id)
        }
    }

    /// The Photos item recorded for a file of this app, only when it can be this file: the file is
    /// older than the record and (with read access) the item's main photo has the file's name.
    /// The full check, with the item's size, is made again before Save to Original changes anything.
    static func linkedItem(for url: URL) -> (asset: String?, problem: PhotoEditLinkCheck.Problem?) {
        guard let record = AppFileDeliveries.shared.record(for: url), let asset = record.asset else { return (nil, .noRecord) }
        let created = (try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate]) as? Date
        guard PhotoEditLinkCheck.fileCanBeTheRecordedOne(fileCreated: created, recordedAt: record.at) else { return (nil, .newerFile) }
        guard PhotoAccess.canReadOwnAssets else { return (asset, .needsReadAccess) }
        guard let item = PHAsset.fetchAssets(withLocalIdentifiers: [asset], options: nil).firstObject else { return (nil, .notInPhotos) }
        guard PhotoEditLinkCheck.itemMatchesFile(fileName: url.lastPathComponent, fileSize: .zero,
                                                 primaryNames: primaryNames(of: item), itemOriginalSize: nil) else {
            return (nil, .otherPhoto)
        }
        return (asset, nil)
    }

    /// File names of the item's main photo (not the RAW of a RAW+JPEG pair, not edited renders).
    static func primaryNames(of asset: PHAsset) -> [String] {
        PHAssetResource.assetResources(for: asset).filter { $0.type == .photo }.map(\.originalFilename)
    }

    /// Opens a file. Synchronous; call off the main actor.
    static func openFile(_ url: URL, source: PhotoEditSource, sourceID: PhotoEditSourceID, linkedAsset: String? = nil,
                         linkProblem: PhotoEditLinkCheck.Problem? = nil,
                         otherAppEdit: Bool = false, recipeFromPhotos: PhotoEditDocument? = nil,
                         pair: PhotoEditPair? = nil, pairChoiceOffered: Bool = false, openedAlternate: Bool = false,
                         openNote: String? = nil) throws -> PhotoEditOriginal {
        let name = url.lastPathComponent
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        if FileKind.classify(filename: name) == .video { throw PhotoEditOpenError.notAPhoto }
        if FileKind.classify(filename: name) == .raw {
            guard let filter = CIRAWFilter(imageURL: url), let output = filter.outputImage, output.extent.width > 0 else {
                throw PhotoEditOpenError.rawNotSupported(name)
            }
            let info = PhotoEditRAWInfo(asShotTemperature: Double(filter.neutralTemperature),
                                        asShotTint: Double(filter.neutralTint),
                                        supportsLensCorrection: filter.isLensCorrectionSupported,
                                        supportsLuminanceNoiseReduction: filter.isLuminanceNoiseReductionSupported,
                                        supportsColorNoiseReduction: filter.isColorNoiseReductionSupported,
                                        supportsLocalToneMap: filter.isLocalToneMapSupported,
                                        defaultLuminanceNoiseReduction: Double(filter.luminanceNoiseReductionAmount),
                                        defaultColorNoiseReduction: Double(filter.colorNoiseReductionAmount),
                                        defaultLocalToneMap: Double(filter.localToneMapAmount))
            return PhotoEditOriginal(source: source, sourceID: sourceID, name: name, url: url, rawFilter: filter,
                                     fullSize: output.extent.size, rawInfo: info, fileSize: size, linkedAsset: linkedAsset,
                                     linkProblem: linkProblem, otherAppEdit: otherAppEdit, recipeFromPhotos: recipeFromPhotos,
                                     pair: pair, pairChoiceOffered: pairChoiceOffered, openedAlternate: openedAlternate, openNote: openNote)
        }
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]), image.extent.width > 0 else {
            throw PhotoEditOpenError.unreadable(name)
        }
        return PhotoEditOriginal(source: source, sourceID: sourceID, name: name, url: url, rawFilter: nil,
                                 fullSize: image.extent.size, rawInfo: nil, fileSize: size, linkedAsset: linkedAsset,
                                 linkProblem: linkProblem, otherAppEdit: otherAppEdit, recipeFromPhotos: recipeFromPhotos,
                                 pair: pair, pairChoiceOffered: pairChoiceOffered, openedAlternate: openedAlternate, openNote: openNote)
    }

    static func contentEditingInput(for asset: PHAsset) async throws -> PHContentEditingInput {
        let options = PHContentEditingInputRequestOptions()
        // Offline unless the user allowed iCloud originals in the app's settings.
        options.isNetworkAccessAllowed = PhotoAccess.allowsICloudDownloads()
        options.canHandleAdjustmentData = { PhotoEditPhotosFormat.canOpen($0) }
        // Cancellable, and fails after 120 s without progress instead of waiting forever.
        return try await PhotosRequestDeadline.runThrowing(stall: PhotosRequestDeadline.photoStall) { finish, progress in
            options.progressHandler = { _, _ in progress() }
            let id = asset.requestContentEditingInput(with: options) { input, info in
                if let input {
                    finish(.success(input))
                } else if (info[PHContentEditingInputResultIsInCloudKey] as? Bool) == true {
                    finish(.failure(PhotoEditOpenError.inICloudOnly))
                } else if let error = info[PHContentEditingInputErrorKey] as? Error {
                    finish(.failure(error))
                } else {
                    finish(.failure(PhotoEditOpenError.unreadable("The photo")))
                }
            }
            return { asset.cancelContentEditingInputRequest(id) }
        }
    }

    static func fetchAsset(_ id: String) throws -> PHAsset {
        guard PhotoAccess.canReadOwnAssets else { throw PhotoEditOpenError.noPhotosAccess }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw PhotoEditOpenError.notInLibrary
        }
        guard asset.mediaType == .image else { throw PhotoEditOpenError.notAPhoto }
        return asset
    }

    private static func openAsset(_ id: String) async throws -> PhotoEditOriginal {
        let asset = try fetchAsset(id)
        let source = PhotoEditSource.photosAsset(localIdentifier: id)
        let resources = PHAssetResource.assetResources(for: asset)
        let pair = PhotoEditPairChoice.pair(resources.map { (role: PhotoEditResourceRole($0.type), name: $0.originalFilename) })
        let offered = PhotoEditPairChoice.choiceOffered(pair: pair, hasAdjustments: asset.hasAdjustments)
        var note: String?
        if PhotoEditPairChoice.opensAlternate(pair: pair, preference: PhotoEditPairChoice.load(), hasAdjustments: asset.hasAdjustments),
           let alternate = resources.first(where: { $0.type == .alternatePhoto }) {
            // The pair's other file: read into a temporary file. Its edits are kept apart from the main
            // file's, and Save to Original is not offered (Photos keeps edits on the main file only).
            do {
                let url = try await PhotoEditOriginal.writePairFile(alternate)
                return try await Task.detached(priority: .userInitiated) {
                    try PhotoEditOriginal.openFile(url, source: source, sourceID: .photosAlternate(localIdentifier: id),
                                                   linkedAsset: nil, linkProblem: .pairAlternateFile,
                                                   pair: pair, pairChoiceOffered: offered, openedAlternate: true)
                }.value
            } catch {
                PhotoEditPairFiles.removeAll()
                let which = pair?.mainIsRAW == true ? (pair?.processedKind ?? "JPEG") : "RAW"
                let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                note = "The \(which) could not be opened, so the main file is open instead. \(reason)"
            }
        }
        let input = try await contentEditingInput(for: asset)
        guard let url = input.fullSizeImageURL else { throw PhotoEditOpenError.inICloudOnly }
        var recipe: PhotoEditDocument?
        if let data = input.adjustmentData, PhotoEditPhotosFormat.canOpen(data) {
            recipe = try? PhotoEditPhotosFormat.decode(data.data)
        }
        let otherApp = asset.hasAdjustments && recipe == nil
        let openNote = note
        let editDate: Date?
        if #available(iOS 18, *) { editDate = asset.adjustmentTimestamp ?? asset.modificationDate } else { editDate = asset.modificationDate }
        let opened = try await Task.detached(priority: .userInitiated) {
            try PhotoEditOriginal.openFile(url, source: source, sourceID: .photos(localIdentifier: id), linkedAsset: id,
                         otherAppEdit: otherApp, recipeFromPhotos: recipe,
                         pair: pair, pairChoiceOffered: offered, openedAlternate: false, openNote: openNote)
        }.value
        if recipe != nil { opened.recipeDate = editDate }
        return opened
    }

    /// Why a picked photo could not be used as an image layer.
    enum LayerImageError: Error, Equatable {
        case notOnDevice
        case lowMemory
        case unreadable

        var message: String {
            switch self {
            case .notOnDevice:
                return "The picked photo is not on this device (only in iCloud), and downloading from iCloud is off in this app's settings."
            case .lowMemory:
                return "The picked photo is too large to add while memory is short. Close other apps and try again."
            case .unreadable:
                return "The picked image could not be loaded."
            }
        }
    }

    /// The largest file read for an image layer (no photo file comes near it).
    static let layerSourceCap = 512 * 1024 * 1024
    /// Below this much memory left (MB), a photo that must come through Photos as one block of data is not read.
    static let layerMinMemoryMB = 600.0

    /// The current image data of a Photos item (for image layers), offline unless iCloud originals are allowed,
    /// and a file extension. A file on this device is streamed to a temporary file and mapped, so a large original
    /// (a ProRAW file's JPEG, a big panorama) is never held as one block of memory. Only a photo that is not on
    /// this device (or a RAW-only photo) comes through Photos as one block, and then only with memory to spare.
    static func imageData(forAsset id: String, availableMB: Double? = AnalysisLoad.availableMemoryMB()) async -> Result<(Data, String), LayerImageError> {
        guard let asset = try? fetchAsset(id) else { return .failure(.unreadable) }
        if let resource = PhotosPreviewResource.resource(of: asset),
           let data = await PhotosResourceBytes.wholeData(of: resource, cap: layerSourceCap) {
            let ext = (resource.originalFilename as NSString).pathExtension
            return .success((data, ext.isEmpty ? (UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension ?? "heic") : ext))
        }
        // A RAW-only photo, or one only in iCloud: through Photos, as one block.
        if !layerMayLoadWhole(availableMB: availableMB) { return .failure(.lowMemory) }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = PhotoAccess.allowsICloudDownloads()
        options.deliveryMode = .highQualityFormat
        options.version = .current
        // Cancellable, and "not on device" after 120 s without progress instead of waiting forever.
        return await PhotosRequestDeadline.run(stall: PhotosRequestDeadline.photoStall, timedOut: .failure(.notOnDevice),
                                               cancelled: .failure(.notOnDevice)) { finish, progress in
            options.progressHandler = { _, _, _, _ in progress() }
            let id = PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, uti, _, _ in
                guard let data else { return finish(.failure(.notOnDevice)) }
                let ext = uti.flatMap { UTType($0)?.preferredFilenameExtension } ?? "heic"
                finish(.success((data, ext)))
            }
            return { PHImageManager.default().cancelImageRequest(id) }
        }
    }

    /// Whether a photo may be read as one block of data now. Unknown memory (Simulator) counts as enough; a value
    /// that is not a number does not.
    static func layerMayLoadWhole(availableMB: Double?, addressSpaceFull: Bool = AddressSpaceGate.shared.isNearlyFull()) -> Bool {
        if addressSpaceFull { return false }
        guard let availableMB else { return true }
        return availableMB >= layerMinMemoryMB
    }

    // MARK: Images

    /// The oriented original, developed with `develop` when RAW. `maxLongEdge` asks for a smaller
    /// image (RAW: decoded at a smaller scale; other files: a resampled thumbnail). `draft` uses
    /// the RAW decoder's faster mode (for interactive proxies).
    func image(develop: PhotoEditRAWDevelop, maxLongEdge: CGFloat? = nil, draft: Bool = false) -> CIImage? {
        let longEdge = max(fullSize.width, fullSize.height)
        let scale = maxLongEdge.map { min(1, $0 / max(longEdge, 1)) } ?? 1
        if let rawFilter, let info = rawInfo {
            lock.lock()
            defer { lock.unlock() }
            rawFilter.scaleFactor = Float(scale)
            rawFilter.isDraftModeEnabled = draft
            rawFilter.exposure = Float(develop.exposure)
            rawFilter.boostAmount = Float(min(max(develop.boost, 0), 1))
            rawFilter.boostShadowAmount = Float(min(max(develop.boostShadows, 0), 1))
            rawFilter.neutralTemperature = Float(develop.temperature ?? info.asShotTemperature)
            rawFilter.neutralTint = Float(develop.tint ?? info.asShotTint)
            if info.supportsLensCorrection { rawFilter.isLensCorrectionEnabled = develop.lensCorrection }
            // The filter is reused: unset values go back to the decoder's defaults.
            if info.supportsLuminanceNoiseReduction {
                rawFilter.luminanceNoiseReductionAmount = Float(develop.luminanceNoiseReduction ?? info.defaultLuminanceNoiseReduction)
            }
            if info.supportsColorNoiseReduction {
                rawFilter.colorNoiseReductionAmount = Float(develop.colorNoiseReduction ?? info.defaultColorNoiseReduction)
            }
            if info.supportsLocalToneMap {
                rawFilter.localToneMapAmount = Float(develop.localToneMap ?? info.defaultLocalToneMap)
            }
            return rawFilter.outputImage.map { PhotoEditRenderer.atOrigin($0) }
        }
        if scale < 0.999, let maxLongEdge {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxLongEdge.rounded()),
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) {
                return CIImage(cgImage: cg)
            }
        }
        return CIImage(contentsOf: url, options: [.applyOrientationProperty: true]).map { PhotoEditRenderer.atOrigin($0) }
    }

    /// Metadata of the original (EXIF, TIFF, GPS ...), for export.
    var properties: [String: Any] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else { return [:] }
        return props
    }
}

extension PhotoEditOriginal {
    /// The other file of a RAW+JPEG pair, read into `PhotoEditPairFiles.folder`; offline unless
    /// iCloud originals are allowed.
    static func writePairFile(_ resource: PHAssetResource) async throws -> URL {
        PhotoEditPairFiles.removeAll()
        let dir = PhotoEditPairFiles.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(PhotoEditPairFiles.fileName(resource.originalFilename))
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = PhotoAccess.allowsICloudDownloads()
        // Cancellable, and fails after 300 s without progress instead of waiting forever.
        try await PhotosRequestDeadline.writeResource(resource, to: url, options: options)
        return url
    }
}
