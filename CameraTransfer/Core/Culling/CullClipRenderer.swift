import Foundation
import AVFoundation
import CoreGraphics
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

/// Writes a clip file (H.264 video or animated GIF) from decoded frames. Reads photos only through
/// `image`; writes only the new file at `url`.
enum CullClipRenderer {
    enum RenderError: LocalizedError {
        case noFrames
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noFrames: return "No photos could be read for the clip."
            case .failed(let reason): return "The clip could not be made: \(reason)"
            }
        }
    }

    /// `image(id, maxPixelSize)` decodes one photo. `progress(done, total)` after each frame.
    static func render(sequence: [CullContentID], options: CullClipOptions, to url: URL,
                       image: @escaping (CullContentID, Int) async throws -> CGImage,
                       progress: @escaping (Int, Int) -> Void) async throws {
        guard let first = sequence.first else { throw RenderError.noFrames }
        let longEdge = options.format == .video ? CullClipPlan.videoLongEdge : CullClipPlan.animatedImageLongEdge
        let firstImage = try await image(first, longEdge)
        let size = CullClipPlan.outputSize(source: CGSize(width: firstImage.width, height: firstImage.height), longEdge: longEdge)
        // The burst decodes each photo once; a sequence that repeats frames reuses them (at most the
        // burst's photos at the output size).
        // Kept only while the frames together stay under about 200 MB; otherwise each is decoded again.
        let canCache = Set(sequence).count * Int(size.width) * Int(size.height) * 4 <= 200_000_000
        var cache: [CullContentID: CGImage] = [:]
        func frame(_ id: CullContentID) async throws -> CGImage {
            if let cached = cache[id] { return cached }
            let decoded = id == first ? firstImage : try await image(id, longEdge)
            guard let fitted = fit(decoded, into: size) else { throw RenderError.failed("a photo could not be drawn") }
            if canCache { cache[id] = fitted }
            return fitted
        }
        try? FileManager.default.removeItem(at: url)
        switch options.format {
        case .video:
            try await writeVideo(sequence: sequence, size: size, fps: options.speed.fps, to: url, frame: frame, progress: progress)
        case .animatedImage:
            try await writeGIF(sequence: sequence, fps: options.speed.fps,
                               loopCount: CullClipPlan.animatedImageLoopCount(options.loop), to: url, frame: frame, progress: progress)
        }
    }

    /// The photo scaled to fit `size`, centred on black.
    static func fit(_ image: CGImage, into size: CGSize) -> CGImage? {
        let width = Int(size.width), height = Int(size.height)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        let scale = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
        let drawn = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.draw(image, in: CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                                       width: drawn.width, height: drawn.height))
        return context.makeImage()
    }

    private static func writeVideo(sequence: [CullContentID], size: CGSize, fps: Int, to url: URL,
                                   frame: (CullContentID) async throws -> CGImage,
                                   progress: (Int, Int) -> Void) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
        guard writer.canAdd(input) else { throw RenderError.failed("the video writer refused the settings") }
        writer.add(input)
        guard writer.startWriting() else { throw RenderError.failed(writer.error?.localizedDescription ?? "the video writer did not start") }
        writer.startSession(atSourceTime: .zero)
        for (index, id) in sequence.enumerated() {
            try Task.checkCancellation()
            let image = try await frame(id)
            var waited = 0
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
                waited += 1
                if waited > 2_000 { throw RenderError.failed("the video writer stopped taking frames") }
            }
            guard let buffer = pixelBuffer(image, size: size, pool: adaptor.pixelBufferPool) else {
                throw RenderError.failed("a video frame could not be made")
            }
            let time = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw RenderError.failed(writer.error?.localizedDescription ?? "a video frame was not written")
            }
            progress(index + 1, sequence.count)
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(sequence.count), timescale: CMTimeScale(fps)))
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw RenderError.failed(writer.error?.localizedDescription ?? "the video was not finished")
        }
    }

    private static func pixelBuffer(_ image: CGImage, size: CGSize, pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        var created: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created)
        }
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

    private static func writeGIF(sequence: [CullContentID], fps: Int, loopCount: Int, to url: URL,
                                 frame: (CullContentID) async throws -> CGImage,
                                 progress: (Int, Int) -> Void) async throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, sequence.count, nil) else {
            throw RenderError.failed("the animated image could not be created")
        }
        let fileProperties: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        let delay = 1.0 / Double(fps)
        let frameProperties: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                                                               kCGImagePropertyGIFUnclampedDelayTime: delay]]
        for (index, id) in sequence.enumerated() {
            try Task.checkCancellation()
            let image = try await frame(id)
            CGImageDestinationAddImage(destination, image, frameProperties as CFDictionary)
            progress(index + 1, sequence.count)
        }
        guard CGImageDestinationFinalize(destination) else { throw RenderError.failed("the animated image was not finished") }
    }
}
