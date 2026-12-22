import Foundation
import AVFoundation
import Photos
import ImageIO
import UIKit

// Video editor: finding and measuring media. Originals are opened read-only: AVURLAsset and
// PHImageManager only read, and nothing here writes next to an original.

enum EditorMediaError: LocalizedError, Equatable {
    case missing(String)
    case notOnDevice
    case unreadable(String)
    case noVideo

    var errorDescription: String? {
        switch self {
        case .missing(let name): return "\(name) is no longer available. It may have been deleted from Photos or from this app."
        case .notOnDevice: return "This item is in iCloud and not on this device. Downloading from iCloud is off in Cull settings."
        case .unreadable(let reason): return "The media could not be read: \(reason)"
        case .noVideo: return "This file has no picture."
        }
    }
}

/// Opens media for the editor. A protocol so tests can point at temporary files.
protocol EditorMediaResolving: Sendable {
    func asset(for ref: EditorMediaRef) async throws -> AVAsset
    /// An upright still, at most `maxPixelSize` on its longer side.
    func image(for ref: EditorMediaRef, maxPixelSize: CGFloat) async throws -> CGImage
    /// Whether the reference is a photo (not a video), when it can tell without loading.
    func isStill(_ ref: EditorMediaRef) -> Bool
    /// A local file for the reference, when there is one.
    func fileURL(for ref: EditorMediaRef) -> URL?
}

struct EditorMediaResolver: EditorMediaResolving {
    var documents: URL
    /// The project's Media folder.
    var projectMedia: URL?
    var allowNetwork: Bool

    init(documents: URL = LibraryStore.shared.documentsURL, projectMedia: URL? = nil,
         allowNetwork: Bool = CullPreferences.allowICloudDownload()) {
        self.documents = documents
        self.projectMedia = projectMedia
        self.allowNetwork = allowNetwork
    }

    static func forProject(_ id: UUID, store: EditorProjectStore = .shared) -> EditorMediaResolver {
        EditorMediaResolver(projectMedia: store.mediaFolder(id))
    }

    func fileURL(for ref: EditorMediaRef) -> URL? {
        switch ref {
        case .appFile(let path): return documents.appendingPathComponent(path)
        case .projectFile(let name): return projectMedia?.appendingPathComponent(name)
        case .file(let path): return URL(fileURLWithPath: path)
        case .photos, .none: return nil
        }
    }

    func isStill(_ ref: EditorMediaRef) -> Bool {
        switch ref {
        case .photos(let id):
            return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject?.mediaType == .image
        case .none:
            return false
        default:
            guard let url = fileURL(for: ref) else { return false }
            return EditorMediaKind.isStillFile(url)
        }
    }

    func asset(for ref: EditorMediaRef) async throws -> AVAsset {
        switch ref {
        case .none:
            throw EditorMediaError.noVideo
        case .photos(let identifier):
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                throw EditorMediaError.missing("A video from Photos")
            }
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = allowNetwork
            options.deliveryMode = .highQualityFormat
            options.version = .current
            return try await withCheckedThrowingContinuation { continuation in
                PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                    if let avAsset {
                        continuation.resume(returning: avAsset)
                    } else if (info?[PHImageResultIsInCloudKey] as? Bool) == true {
                        continuation.resume(throwing: EditorMediaError.notOnDevice)
                    } else {
                        let error = info?[PHImageErrorKey] as? Error
                        continuation.resume(throwing: EditorMediaError.unreadable(error?.localizedDescription ?? "Photos did not provide the video."))
                    }
                }
            }
        default:
            guard let url = fileURL(for: ref) else { throw EditorMediaError.missing(ref.displayName) }
            guard FileManager.default.fileExists(atPath: url.path) else { throw EditorMediaError.missing(url.lastPathComponent) }
            return AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        }
    }

    func image(for ref: EditorMediaRef, maxPixelSize: CGFloat) async throws -> CGImage {
        switch ref {
        case .none:
            throw EditorMediaError.noVideo
        case .photos(let identifier):
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                throw EditorMediaError.missing("A photo from Photos")
            }
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = allowNetwork
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .exact
            options.version = .current
            options.isSynchronous = false
            let target = CGSize(width: maxPixelSize, height: maxPixelSize)
            let image: UIImage = try await withCheckedThrowingContinuation { continuation in
                PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFit, options: options) { image, info in
                    switch EditorPhotosImageReply(hasImage: image != nil, info: info) {
                    case .wait: return
                    case .image:
                        if let image { continuation.resume(returning: image) }
                    case .notOnDevice:
                        continuation.resume(throwing: EditorMediaError.notOnDevice)
                    case .failed:
                        continuation.resume(throwing: EditorMediaError.unreadable("Photos did not provide the picture."))
                    }
                }
            }
            return try EditorMediaKind.upright(image)
        default:
            guard let url = fileURL(for: ref), FileManager.default.fileExists(atPath: url.path) else {
                throw EditorMediaError.missing(ref.displayName)
            }
            if EditorMediaKind.isStillFile(url) {
                return try EditorMediaKind.thumbnail(url, maxPixelSize: maxPixelSize)
            }
            // A video used as a still (freeze frames use tracks; this is for the browser).
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            return try await generator.image(at: .zero).image
        }
    }
}

enum EditorMediaKind {
    static let stillExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "dng", "orf", "arw", "dng", "gif", "webp"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "3gp", "avi", "mts"]
    static let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aif", "aiff", "caf", "aac", "flac"]

    static func isStillFile(_ url: URL) -> Bool { stillExtensions.contains(url.pathExtension.lowercased()) }
    static func isVideoFile(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }
    static func isAudioFile(_ url: URL) -> Bool { audioExtensions.contains(url.pathExtension.lowercased()) }

    static func thumbnail(_ url: URL, maxPixelSize: CGFloat) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw EditorMediaError.unreadable(url.lastPathComponent) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(16, maxPixelSize),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw EditorMediaError.unreadable(url.lastPathComponent)
        }
        return image
    }

    /// A CGImage drawn upright (UIImage orientation applied).
    static func upright(_ image: UIImage) throws -> CGImage {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawn = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
        guard let cg = drawn.cgImage else { throw EditorMediaError.unreadable("picture") }
        return cg
    }
}

/// Measures media (duration, size, orientation, frame rate, HDR, sound).
enum EditorMediaProbe {
    static func info(_ asset: AVAsset) async throws -> EditorMediaInfo {
        let duration = try await asset.load(.duration)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        var info = EditorMediaInfo(duration: EditorTime(duration), naturalWidth: 0, naturalHeight: 0)
        info.hasAudio = !audioTracks.isEmpty
        guard let track = videoTracks.first else {
            info.hasVideo = false
            return info
        }
        let (size, transform, fps, formats, characteristics) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate,
                                                                                    .formatDescriptions, .mediaCharacteristics)
        info.naturalWidth = Double(size.width)
        info.naturalHeight = Double(size.height)
        info.transform = [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].map { Double($0) }
        info.frameRate = fps > 0 ? Double(fps) : 30
        info.isHDR = characteristics.contains(.containsHDRVideo)
        if let format = formats.first {
            info.codec = codecName(CMFormatDescriptionGetMediaSubType(format))
            if let depth = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? NSNumber {
                info.bitsPerComponent = depth.intValue
            } else if info.isHDR {
                info.bitsPerComponent = 10
            }
        }
        return info
    }

    static func stillInfo(_ image: CGImage) -> EditorMediaInfo {
        var info = EditorMediaInfo(duration: EditorTime(seconds: 4), naturalWidth: Double(image.width), naturalHeight: Double(image.height))
        info.isStill = true
        info.hasVideo = true
        info.codec = "Photo"
        return info
    }

    static func codecName(_ code: FourCharCode) -> String {
        switch code {
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha: return "HEVC"
        case kCMVideoCodecType_H264: return "H.264"
        case kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes4444:
            return "ProRes"
        case kCMVideoCodecType_JPEG: return "Motion JPEG"
        default:
            let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((code >> $0) & 0xFF))) }
            return String(chars).trimmingCharacters(in: .whitespaces)
        }
    }

    /// The orientation that turns stored pixels upright (from a track's preferred transform).
    static func orientation(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }
        switch (t.a, t.b, t.c, t.d) {
        case let (a, b, c, d) where near(a, 0) && near(b, 1) && near(c, -1) && near(d, 0): return .right
        case let (a, b, c, d) where near(a, 0) && near(b, -1) && near(c, 1) && near(d, 0): return .left
        case let (a, b, c, d) where near(a, -1) && near(b, 0) && near(c, 0) && near(d, -1): return .down
        case let (a, b, c, d) where near(a, -1) && near(b, 0) && near(c, 0) && near(d, 1): return .upMirrored
        case let (a, b, c, d) where near(a, 1) && near(b, 0) && near(c, 0) && near(d, -1): return .downMirrored
        case let (a, b, c, d) where near(a, 0) && near(b, 1) && near(c, 1) && near(d, 0): return .leftMirrored
        case let (a, b, c, d) where near(a, 0) && near(b, -1) && near(c, -1) && near(d, 0): return .rightMirrored
        default: return .up
        }
    }
}

/// A tiny black video used as the base track (so the composition always has a picture and its full length).
enum EditorBaseMedia {
    static var url: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("VideoEditor", isDirectory: true).appendingPathComponent("base-black-v1.mov")
    }

    /// Writes the file once (two black frames, 2 s, H.264) and returns it.
    static func prepare() async throws -> URL {
        let target = url
        if FileManager.default.fileExists(atPath: target.path) { return target }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = target.deletingLastPathComponent().appendingPathComponent("base-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mov)
        let width = 128, height = 72
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw EditorMediaError.unreadable("base track") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? EditorMediaError.unreadable("base track") }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { throw EditorMediaError.unreadable("base track") }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, 0, CVPixelBufferGetBytesPerRow(buffer) * height)
            let pixels = base.assumingMemoryBound(to: UInt8.self)
            for row in 0..<height {
                for column in 0..<width { pixels[row * CVPixelBufferGetBytesPerRow(buffer) + column * 4 + 3] = 255 }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for second in 0..<2 {
            let deadline = Date().addingTimeInterval(10)
            while !input.isReadyForMoreMediaData && Date() < deadline { try await Task.sleep(nanoseconds: 2_000_000) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(second), timescale: 1))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? EditorMediaError.unreadable("base track") }
        // Two first uses at the same time: whichever moves second keeps the first file.
        if (try? FileManager.default.moveItem(at: temporary, to: target)) == nil {
            try? FileManager.default.removeItem(at: temporary)
            guard FileManager.default.fileExists(atPath: target.path) else { throw EditorMediaError.unreadable("base track") }
        }
        return target
    }
}

/// What one Photos image callback means. A degraded picture is waited past, unless the request was
/// cancelled or failed: then no better one follows and the waiter must be resumed.
enum EditorPhotosImageReply: Equatable {
    case wait, image, notOnDevice, failed

    init(hasImage: Bool, info: [AnyHashable: Any]?) {
        let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
        let ended = (info?[PHImageCancelledKey] as? Bool) == true || info?[PHImageErrorKey] != nil
        if degraded && !ended {
            self = .wait
        } else if hasImage && !degraded {
            self = .image
        } else if (info?[PHImageResultIsInCloudKey] as? Bool) == true {
            self = .notOnDevice
        } else {
            self = .failed
        }
    }
}
