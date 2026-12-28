import Foundation
import Photos
import AVFoundation
import CoreImage
import CoreLocation
import ImageIO
import UniformTypeIdentifiers

/// Photos side of Live Photos: adds a written pair as one new Live Photo and checks it, reads the key
/// photo's original of a Photos item, and changes the key photo of an existing Live Photo through Photos'
/// own editing (non-destructive: Revert in Photos brings the original back). Never deletes anything.
enum LivePhotoLibrary {
    enum LibraryError: LocalizedError {
        case noAccess
        case refused(String)
        case notLive
        case notFound
        case notOnDevice
        case hasEdits
        case frameUnreadable

        var errorDescription: String? {
            switch self {
            case .noAccess: return "The app is not allowed to add to Photos. Allow it in iOS Settings."
            case .refused(let reason): return "Photos did not accept it: \(reason)"
            case .notLive: return "Photos kept it as a still photo, not a Live Photo."
            case .notFound: return "The item is no longer in Photos."
            case .notOnDevice: return "The original is not on this device (it is in iCloud only)."
            case .hasEdits: return "This Live Photo already has edits. Changing the key photo here would replace them. Revert it in Photos first."
            case .frameUnreadable: return "That moment of the video could not be read."
            }
        }
    }

    struct Saved: Sendable {
        var localIdentifier: String
        /// Read back from Photos as a Live Photo (false only when the app may not read Photos).
        var verified: Bool
        var albumTitle: String?
    }

    // MARK: Make Live Photo

    /// Adds the pair as one asset (photo + paired video), dated and placed like the key frame, into
    /// `albumID` when given (else the app's import album, as other saves do). Then reads it back: the
    /// new asset must exist and be a Live Photo.
    static func add(_ files: LivePhotoFiles, creationDate: Date?, location: CLLocation?, albumID: String?) async throws -> Saved {
        if !PhotoAccess.canReadOwnAssets {
            guard await PhotoExporter.requestAddOnlyAccess() else { throw LibraryError.noAccess }
        }
        var album: PHAssetCollection?
        if let albumID, PhotoAccess.canReadOwnAssets {
            album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject
        }
        if album == nil { album = await PhotoAlbums.resolveForImport().album }
        if let found = album, !found.canPerform(.addContent) { album = nil }
        let target = album
        let box = IdentifierBox()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let photo = PHAssetResourceCreationOptions()
                photo.shouldMoveFile = false
                photo.originalFilename = files.photoURL.lastPathComponent
                request.addResource(with: .photo, fileURL: files.photoURL, options: photo)
                let video = PHAssetResourceCreationOptions()
                video.shouldMoveFile = false
                video.originalFilename = files.videoURL.lastPathComponent
                request.addResource(with: .pairedVideo, fileURL: files.videoURL, options: video)
                if let creationDate { request.creationDate = creationDate }
                if let location { request.location = location }
                if let placeholder = request.placeholderForCreatedAsset {
                    box.value = placeholder.localIdentifier
                    if let target, let albumRequest = PHAssetCollectionChangeRequest(for: target) {
                        albumRequest.addAssets([placeholder] as NSArray)
                    }
                }
            }
        } catch {
            throw LibraryError.refused(error.localizedDescription)
        }
        guard let identifier = box.value else { throw LibraryError.refused("no new item was made") }
        guard PhotoAccess.canReadOwnAssets else {
            return Saved(localIdentifier: identifier, verified: false, albumTitle: target?.localizedTitle)
        }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            throw LibraryError.notFound
        }
        guard asset.mediaSubtypes.contains(.photoLive) else { throw LibraryError.notLive }
        return Saved(localIdentifier: identifier, verified: true, albumTitle: target?.localizedTitle)
    }

    /// The place recorded in a photo's GPS metadata, for the new item's location.
    static func location(ofImageAt url: URL) -> CLLocation? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] else { return nil }
        return LivePhotoPlan.coordinate(gps: gps).map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
    }

    private final class IdentifierBox: @unchecked Sendable {
        var value: String?
    }

    /// The JPEG or HEIF original of a Photos item, from this device only (a RAW + JPEG item gives its
    /// JPEG; a RAW-only item its RAW).
    static func originalData(ofAsset id: String) async throws -> Data {
        guard PhotoAccess.canReadOwnAssets,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { throw LibraryError.notFound }
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: [PHAssetResourceType] = [.photo, .alternatePhoto, .fullSizePhoto]
        let ordered = preferred.flatMap { type in resources.filter { $0.type == type } }
        let resource = ordered.first { RawPairing.role(of: $0.originalFilename) != .raw } ?? ordered.first
        guard let resource else { throw LibraryError.notOnDevice }
        return try await data(of: resource)
    }

    /// A key photo larger than this is not read.
    static let maxStillBytes = 256 * 1024 * 1024

    /// Streamed through a temporary file and mapped, never grown in memory; bounded in size.
    private static func data(of resource: PHAssetResource) async throws -> Data {
        guard let data = await PhotosResourceBytes.wholeData(of: resource, cap: maxStillBytes), !data.isEmpty else {
            throw LibraryError.notOnDevice
        }
        return data
    }

    // MARK: Change Key Photo

    /// What the Change Key Photo sheet shows of a Live Photo.
    struct LiveItem: Sendable {
        var asset: String
        var videoURL: URL
        var duration: Double
        var photoTime: Double?
        /// The still's pixel size and the video's (both upright).
        var stillSize: CGSize
        var videoSize: CGSize
    }

    static func isLivePhoto(_ id: String) -> Bool {
        guard PhotoAccess.canReadOwnAssets else { return false }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject?.mediaSubtypes.contains(.photoLive) ?? false
    }

    /// Copies the Live Photo's video (from this device only) to a temporary file for the scrubber.
    static func open(_ id: String) async throws -> LiveItem {
        guard PhotoAccess.canReadOwnAssets,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { throw LibraryError.notFound }
        guard asset.mediaSubtypes.contains(.photoLive) else { throw LibraryError.notLive }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .pairedVideo }) ?? resources.first(where: { $0.type == .fullSizePairedVideo }) else {
            throw LibraryError.notOnDevice
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LivePhotoKey", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(UUID().uuidString + ".mov")
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if error == nil { continuation.resume() } else { continuation.resume(throwing: LibraryError.notOnDevice) }
            }
        }
        let movie = AVURLAsset(url: url)
        let duration = try await movie.load(.duration).seconds
        var videoSize = CGSize.zero
        if let track = try await movie.loadTracks(withMediaType: .video).first {
            let natural = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let turned = natural.applying(transform)
            videoSize = CGSize(width: abs(turned.width), height: abs(turned.height))
        }
        let times = usableTimes(duration: duration, photoTime: try? await stillImageTime(of: movie))
        return LiveItem(asset: id, videoURL: url, duration: times.duration, photoTime: times.photoTime,
                        stillSize: CGSize(width: asset.pixelWidth, height: asset.pixelHeight), videoSize: videoSize)
    }

    /// The movie's length and key-photo time as numbers the sheet can use. A damaged or half-written movie
    /// can report an indefinite length (NaN) or a key-photo time outside it, and `Int(NaN)` stops the app.
    static func usableTimes(duration: Double, photoTime: Double?) -> (duration: Double, photoTime: Double?) {
        let length = duration.isFinite && duration > 0 ? duration : 0
        let photo = photoTime.flatMap { $0.isFinite ? min(max($0, 0), length) : nil }
        return (length, photo)
    }

    /// The time of the `still-image-time` sample in a Live Photo movie, in seconds.
    static func stillImageTime(of movie: AVURLAsset) async throws -> Double? {
        let tracks = try await movie.loadTracks(withMediaType: .metadata)
        for track in tracks {
            let reader = try AVAssetReader(asset: movie)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            guard reader.canAdd(output) else { continue }
            reader.add(output)
            let adaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput: output)
            guard reader.startReading() else { continue }
            while let group = adaptor.nextTimedMetadataGroup() {
                let isStill = group.items.contains { item in
                    (item.key as? String) == LivePhotoWriter.stillImageTimeKey
                        || item.identifier?.rawValue == "mdta/" + LivePhotoWriter.stillImageTimeKey
                }
                if isStill {
                    reader.cancelReading()
                    return group.timeRange.start.seconds
                }
            }
        }
        return nil
    }

    /// An upright frame of the video at `seconds`.
    static func frame(of url: URL, at seconds: Double, maxPixelSize: Int? = nil) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        if let maxPixelSize { generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize) }
        do {
            return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        } catch {
            throw LibraryError.frameUnreadable
        }
    }

    /// Format of this app's key photo edits in Photos' adjustment data.
    enum KeyPhotoFormat {
        static let identifier = PhotoEditPhotosFormat.identifier + ".key-photo"
        static let version = "1"
    }

    /// Changes the key photo through Photos' Live Photo editing: the still becomes the video's frame at
    /// `seconds` (scaled to the still's size; it has only the video's pixels). The video, its sound and
    /// the original stay; Photos marks the item edited and Revert brings the original key photo back.
    /// Refused for an item that already has edits (they would be replaced).
    static func changeKeyPhoto(_ id: String, to seconds: Double, videoURL: URL) async throws {
        guard PhotoAccess.canReadOwnAssets,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { throw LibraryError.notFound }
        guard asset.mediaSubtypes.contains(.photoLive) else { throw LibraryError.notLive }
        guard !asset.hasAdjustments else { throw LibraryError.hasEdits }
        let upright = try await frame(of: videoURL, at: seconds)
        let input = try await PhotoEditOriginal.contentEditingInput(for: asset)
        guard let context = PHLivePhotoEditingContext(livePhotoEditingInput: input) else { throw LibraryError.notLive }
        // The still is stored in its own orientation: turn the upright frame back into it.
        let stored = CIImage(cgImage: upright).oriented(LivePhotoPlan.inverse(context.orientation))
        context.frameProcessor = { frame, _ in
            guard frame.type == .photo else { return frame.image }
            return LivePhotoLibrary.fill(stored, into: frame.image.extent)
        }
        let output = PHContentEditingOutput(contentEditingInput: input)
        let record = try JSONEncoder().encode(["keyPhotoSeconds": seconds])
        output.adjustmentData = PHAdjustmentData(formatIdentifier: KeyPhotoFormat.identifier,
                                                 formatVersion: KeyPhotoFormat.version, data: record)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.saveLivePhoto(to: output, options: nil) { success, error in
                if success { continuation.resume() } else {
                    continuation.resume(throwing: LibraryError.refused(error?.localizedDescription ?? "the edit could not be made"))
                }
            }
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest(for: asset).contentEditingOutput = output
            }
        } catch {
            throw LibraryError.refused(error.localizedDescription)
        }
        guard let after = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { throw LibraryError.notFound }
        guard after.mediaSubtypes.contains(.photoLive) else { throw LibraryError.notLive }
    }

    /// `image` scaled to cover `extent` and cropped to it.
    static func fill(_ image: CIImage, into extent: CGRect) -> CIImage {
        let source = image.extent
        guard source.width > 0, source.height > 0, extent.width > 0, extent.height > 0 else { return image }
        let scale = max(extent.width / source.width, extent.height / source.height)
        let scaled = image.transformed(by: CGAffineTransform(translationX: -source.minX, y: -source.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = extent.minX - (scaled.extent.width - extent.width) / 2
        let dy = extent.minY - (scaled.extent.height - extent.height) / 2
        return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: extent)
    }
}
