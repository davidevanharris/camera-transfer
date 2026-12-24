import Foundation
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

/// Where the key photo's original comes from: its file, or its bytes (a Photos resource).
enum LivePhotoStillSource: Sendable {
    case file(URL)
    case data(Data)
}

/// What the writer needs: the frames in order, read one at a time, and which one is the key photo.
struct LivePhotoInput: Sendable {
    var frameCount: Int
    var keyIndex: Int
    var fps: Int
    /// The key photo's original (JPEG, HEIF or RAW), written at full size with its metadata.
    var still: LivePhotoStillSource
    /// Decodes frame `index` upright, no larger than `maxPixelSize` on its long edge. Called once per
    /// frame, in order (the key frame first, to size the video), never two frames at a time.
    var frame: @Sendable (_ index: Int, _ maxPixelSize: Int) async throws -> CGImage
}

struct LivePhotoFiles: Sendable {
    var photoURL: URL
    var videoURL: URL
    /// The asset identifier shared by the photo (Apple maker note 17) and the video (content identifier).
    var identifier: String
    var stillPixelSize: CGSize
    var videoPixelSize: CGSize
    var videoCodec: AVVideoCodecType
    var photoBytes: Int64
    var videoBytes: Int64
    var totalBytes: Int64 { photoBytes + videoBytes }
}

/// Writes a Live Photo pair: a HEIC still and a QuickTime movie that Photos pairs by a shared identifier.
///
/// - Photo: the key frame's original at full size, its EXIF, GPS, dates, orientation and colour profile
///   kept, with the asset identifier in the Apple maker note (key "17").
/// - Movie: every frame in order (HEVC; H.264 where HEVC cannot be encoded), with the top-level
///   `com.apple.quicktime.content.identifier` and a timed metadata track
///   `com.apple.quicktime.still-image-time` at the key frame's time.
///
/// Reads the sources only; writes only the two new files in `folder`.
enum LivePhotoWriter {
    enum WriteError: LocalizedError {
        case noFrames
        case keyPhotoUnreadable
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noFrames: return "No photos could be read for the Live Photo."
            case .keyPhotoUnreadable: return "The key photo could not be read."
            case .failed(let reason): return "The Live Photo could not be made: \(reason)"
            }
        }
    }

    static let contentIdentifierKey = "com.apple.quicktime.content.identifier"
    static let stillImageTimeKey = "com.apple.quicktime.still-image-time"
    static let makerAppleAssetIdentifierKey = "17"
    static let stillQuality = 0.9

    /// `identifier` must be a UUID string: ImageIO keeps maker note 17 in a 36-character field and pads
    /// anything shorter.
    static func write(_ input: LivePhotoInput, to folder: URL, name: String, identifier: String = UUID().uuidString,
                      progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> LivePhotoFiles {
        guard input.frameCount > 0, input.keyIndex >= 0, input.keyIndex < input.frameCount else { throw WriteError.noFrames }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let photoURL = folder.appendingPathComponent(name + ".HEIC")
        let videoURL = folder.appendingPathComponent(name + ".MOV")
        try? FileManager.default.removeItem(at: photoURL)
        try? FileManager.default.removeItem(at: videoURL)
        do {
            let still = input.still
            let credit = CreatorCredit.current
            let stillSize = try await Task.detached(priority: .userInitiated) {
                try writeStill(still, identifier: identifier, to: photoURL, credit: credit)
            }.value
            let (videoSize, codec) = try await writeVideo(input, identifier: identifier, to: videoURL, progress: progress)
            return LivePhotoFiles(photoURL: photoURL, videoURL: videoURL, identifier: identifier, stillPixelSize: stillSize,
                                  videoPixelSize: videoSize, videoCodec: codec,
                                  photoBytes: fileSize(photoURL), videoBytes: fileSize(videoURL))
        } catch {
            try? FileManager.default.removeItem(at: photoURL)
            try? FileManager.default.removeItem(at: videoURL)
            throw error
        }
    }

    static func fileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: Still

    /// Writes the key photo as HEIC at full size. Returns its stored pixel size (before orientation).
    @discardableResult
    static func writeStill(_ source: LivePhotoStillSource, identifier: String, to url: URL,
                           credit: CreatorCredit = CreatorCredit()) throws -> CGSize {
        let imageSource: CGImageSource?
        switch source {
        case .file(let file): imageSource = CGImageSourceCreateWithURL(file as CFURL, nil)
        case .data(let data): imageSource = CGImageSourceCreateWithData(data as CFData, nil)
        }
        guard let imageSource, CGImageSourceGetCount(imageSource) > 0 else { throw WriteError.keyPhotoUnreadable }
        let index = CGImageSourceGetPrimaryImageIndex(imageSource)
        let isRAW = (CGImageSourceGetType(imageSource) as String?).flatMap { UTType($0) }?.conforms(to: .rawImage) ?? false
        var image = CGImageSourceCreateImageAtIndex(imageSource, index, nil)
        if image == nil && isRAW {
            // A RAW the decoder cannot develop: its embedded preview, at its full size.
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 100_000]
            image = CGImageSourceCreateThumbnailAtIndex(imageSource, index, options as CFDictionary)
        }
        guard let image else { throw WriteError.keyPhotoUnreadable }
        let properties = CreatorCreditMetadata.merged(
            into: stillProperties(CGImageSourceCopyPropertiesAtIndex(imageSource, index, nil) as? [CFString: Any] ?? [:],
                                  identifier: identifier, width: image.width, height: image.height),
            credit: credit)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            throw WriteError.failed("HEIC cannot be written on this device")
        }
        var options = properties
        options[kCGImageDestinationLossyCompressionQuality] = stillQuality
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw WriteError.failed("the key photo could not be written") }
        return CGSize(width: image.width, height: image.height)
    }

    /// The original's metadata for the HEIC: EXIF, GPS, TIFF (with the orientation), IPTC and the
    /// colour profile pass through; sizes and thumbnails that described the old file are dropped; the
    /// Apple maker note carries the pairing identifier.
    static func stillProperties(_ original: [CFString: Any], identifier: String, width: Int, height: Int) -> [CFString: Any] {
        var properties = original
        for key in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyDepth,
                    kCGImagePropertyFileSize, kCGImagePropertyJFIFDictionary, kCGImagePropertyPNGDictionary,
                    kCGImagePropertyImageCount, kCGImagePropertyImages, kCGImagePropertyThumbnailImages,
                    kCGImagePropertyPrimaryImage] {
            properties.removeValue(forKey: key)
        }
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = width
            exif[kCGImagePropertyExifPixelYDimension] = height
            properties[kCGImagePropertyExifDictionary] = exif
        }
        var maker = properties[kCGImagePropertyMakerAppleDictionary] as? [String: Any] ?? [:]
        maker[makerAppleAssetIdentifierKey] = identifier
        properties[kCGImagePropertyMakerAppleDictionary] = maker
        return properties
    }

    // MARK: Video

    private static func writeVideo(_ input: LivePhotoInput, identifier: String, to url: URL,
                                   progress: @escaping @Sendable (Int, Int) -> Void) async throws -> (CGSize, AVVideoCodecType) {
        // The key frame first: it sets the video's size and shape (frames of other sizes or orientations
        // are fitted inside it on black). It is kept for its own place in the sequence.
        let key = try await input.frame(input.keyIndex, LivePhotoPlan.videoLongEdge)
        let size = LivePhotoPlan.videoSize(upright: CGSize(width: key.width, height: key.height))
        do {
            try await encode(input, key: key, size: size, codec: .hevc, identifier: identifier, to: url, progress: progress)
            return (size, .hevc)
        } catch is HEVCUnavailable {
            try? FileManager.default.removeItem(at: url)
            try await encode(input, key: key, size: size, codec: .h264, identifier: identifier, to: url, progress: progress)
            return (size, .h264)
        }
    }

    /// The HEVC encoder refused before any frame was written (the fallback is H.264).
    private struct HEVCUnavailable: Error {}

    private static func encode(_ input: LivePhotoInput, key: CGImage, size: CGSize, codec: AVVideoCodecType,
                               identifier: String, to url: URL,
                               progress: @escaping @Sendable (Int, Int) -> Void) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let contentID = AVMutableMetadataItem()
        contentID.key = contentIdentifierKey as NSString
        contentID.keySpace = .quickTimeMetadata
        contentID.value = identifier as NSString
        contentID.dataType = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [contentID as AVMetadataItem] + CreatorCreditMetadata.videoItems(for: .current)

        let settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: LivePhotoPlan.videoBitRate(size: size, fps: input.fps),
                AVVideoExpectedSourceFrameRateKey: input.fps
            ]
        ]
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: attributes)

        let spec: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: "mdta/" + stillImageTimeKey,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_SInt8 as String
        ]
        var description: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: kCFAllocatorDefault,
                                                                    metadataType: kCMMetadataFormatType_Boxed,
                                                                    metadataSpecifications: [spec] as CFArray,
                                                                    formatDescriptionOut: &description)
        let metadata = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: description)
        let metadataAdaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metadata)

        guard writer.canAdd(video) else {
            if codec == .hevc { throw HEVCUnavailable() }
            throw LivePhotoWriter.WriteError.failed("the video writer refused the settings")
        }
        writer.add(video)
        guard writer.canAdd(metadata) else { throw LivePhotoWriter.WriteError.failed("the video writer refused the key photo time") }
        writer.add(metadata)
        guard writer.startWriting() else {
            if codec == .hevc { throw HEVCUnavailable() }
            throw LivePhotoWriter.WriteError.failed(writer.error?.localizedDescription ?? "the video writer did not start")
        }
        writer.startSession(atSourceTime: .zero)

        let fps = CMTimeScale(max(1, input.fps))
        let still = AVMutableMetadataItem()
        still.key = stillImageTimeKey as NSString
        still.keySpace = .quickTimeMetadata
        still.value = 0 as NSNumber
        still.dataType = kCMMetadataBaseDataType_SInt8 as String
        let stillRange = CMTimeRange(start: CMTime(value: CMTimeValue(input.keyIndex), timescale: fps),
                                     duration: CMTime(value: 1, timescale: fps))
        guard metadataAdaptor.append(AVTimedMetadataGroup(items: [still], timeRange: stillRange)) else {
            throw LivePhotoWriter.WriteError.failed(writer.error?.localizedDescription ?? "the key photo time was not written")
        }
        metadata.markAsFinished()

        for index in 0..<input.frameCount {
            try Task.checkCancellation()
            // One frame decoded at a time; nothing but the key frame is kept.
            let decoded = index == input.keyIndex ? key : try await input.frame(index, LivePhotoPlan.videoLongEdge)
            var waited = 0
            while !video.isReadyForMoreMediaData {
                if writer.status == .failed || writer.status == .cancelled {
                    if codec == .hevc && index == 0 { throw HEVCUnavailable() }
                    throw LivePhotoWriter.WriteError.failed(writer.error?.localizedDescription ?? "the video writer stopped")
                }
                try await Task.sleep(nanoseconds: 10_000_000)
                waited += 1
                if waited > 12_000 { throw LivePhotoWriter.WriteError.failed("the video writer stopped taking frames") }
            }
            let appended: Bool = autoreleasepool {
                guard let fitted = BurstVideoRenderer.fit(decoded, into: size),
                      let buffer = pixelBuffer(fitted, size: size, pool: adaptor.pixelBufferPool) else { return false }
                return adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps))
            }
            guard appended else {
                if codec == .hevc && index == 0 { throw HEVCUnavailable() }
                throw LivePhotoWriter.WriteError.failed(writer.error?.localizedDescription ?? "a video frame was not written")
            }
            progress(index + 1, input.frameCount)
        }
        video.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(input.frameCount), timescale: fps))
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw LivePhotoWriter.WriteError.failed(writer.error?.localizedDescription ?? "the video was not finished")
        }
    }

    private static func pixelBuffer(_ image: CGImage, size: CGSize, pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        var created: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created) }
        if created == nil {
            let attributes: [String: Any] = [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, attributes as CFDictionary, &created)
        }
        guard let buffer = created else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                      width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)))
        return buffer
    }
}
