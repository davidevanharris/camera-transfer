import Foundation
import Photos
import AVFoundation

// Video editor: copies the editor makes for itself, in Caches (iOS may clear them; they are made again when
// needed). Originals are only read.
//   Proxies:  1080p H.264 copies of 4K, HDR or ProRes footage, for smooth playback while editing. Export
//             always reads the originals. A proxy of HDR footage is converted to SDR, so the preview of HDR
//             clips is SDR while a proxy is used.
//   Reversed: a backwards copy for Play Backwards (picture only; sound is muted while a clip plays backwards).

enum EditorCacheName {
    /// FNV-1a 64-bit of the key, hex: a stable file name.
    static func hash(_ key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }

    static func folder(_ name: String) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let url = caches.appendingPathComponent("VideoEditor", isDirectory: true).appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum EditorDerivedError: LocalizedError {
    case failed(String)
    case tooLong(Double)

    var errorDescription: String? {
        switch self {
        case .failed(let reason): return reason
        case .tooLong(let limit):
            return "Play Backwards works on clips from videos up to \(Int(limit / 60)) minutes long."
        }
    }
}

// MARK: - Proxies

enum EditorProxies {
    static var folder: URL { EditorCacheName.folder("Proxies") }

    static func url(for ref: EditorMediaRef) -> URL {
        folder.appendingPathComponent(EditorCacheName.hash(ref.cacheKey) + ".mov")
    }

    static func existing(for ref: EditorMediaRef) -> URL? {
        let url = url(for: ref)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Footage that plays more smoothly from a proxy.
    static func isWorthIt(_ info: EditorMediaInfo) -> Bool {
        info.hasVideo && !info.isStill && (info.isLargerThanHD || info.isHDR || info.codec == "ProRes" || info.frameRate > 61)
    }

    /// Makes a 1080p copy (keeps orientation, sound and timing).
    static func make(for ref: EditorMediaRef, asset: AVAsset) async throws -> URL {
        let target = url(for: ref)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        let temporary = folder.appendingPathComponent("making-\(UUID().uuidString).mov")
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else {
            throw EditorDerivedError.failed("A playback copy could not be made for this video.")
        }
        session.outputURL = temporary
        session.outputFileType = .mov
        session.shouldOptimizeForNetworkUse = false
        try await EditorExportSessionRunner.run(session)
        if (try? FileManager.default.moveItem(at: temporary, to: target)) == nil {
            try? FileManager.default.removeItem(at: temporary)
        }
        guard FileManager.default.fileExists(atPath: target.path) else { throw EditorDerivedError.failed("The playback copy was not kept.") }
        return target
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Runs an AVAssetExportSession to the end (with cancellation).
enum EditorExportSessionRunner {
    static func run(_ session: AVAssetExportSession) async throws {
        let box = SessionBox(session)
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                box.session.exportAsynchronously { continuation.resume() }
            }
        } onCancel: {
            box.session.cancelExport()
        }
        switch box.session.status {
        case .completed: return
        case .cancelled: throw CancellationError()
        default: throw EditorDerivedError.failed(box.session.error?.localizedDescription ?? "The copy could not be made.")
        }
    }

    private final class SessionBox: @unchecked Sendable {
        let session: AVAssetExportSession
        init(_ session: AVAssetExportSession) { self.session = session }
    }
}

// MARK: - Reversed copies

enum EditorReversed {
    /// Longest source video that can be reversed (the copy is made frame by frame).
    static let maximumSeconds: Double = 180

    static var folder: URL { EditorCacheName.folder("Reversed") }

    static func url(for ref: EditorMediaRef) -> URL {
        folder.appendingPathComponent(EditorCacheName.hash(ref.cacheKey) + "-rev.mov")
    }

    static func existing(for ref: EditorMediaRef) -> URL? {
        let url = url(for: ref)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Writes the whole source video backwards (picture only), at its own size and orientation, in short
    /// chunks so memory stays small. `progress` gets 0...1.
    static func make(for ref: EditorMediaRef, asset: AVAsset, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let target = url(for: ref)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        let duration = try await asset.load(.duration)
        guard duration.seconds <= maximumSeconds else { throw EditorDerivedError.tooLong(maximumSeconds) }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw EditorMediaError.noVideo }
        let (size, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let frameRate = VideoFrameRate.usable(fps)
        // A damaged file can report no picture size; the writer input raises an exception (not a Swift error) for it.
        guard size.width.isFinite, size.height.isFinite, size.width >= 2, size.height >= 2 else {
            throw EditorDerivedError.failed("The backwards copy could not be started.")
        }
        let temporary = folder.appendingPathComponent("making-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mov)
        let largest = max(size.width, size.height)
        // H.264 with every frame a keyframe: plays and scrubs backwards smoothly, and every device encodes it.
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: largest > 2000 ? 40_000_000 : 16_000_000,
                                              AVVideoMaxKeyFrameIntervalKey: 1]
        ])
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw EditorDerivedError.failed("The backwards copy could not be started.") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? EditorDerivedError.failed("The backwards copy could not be started.") }
        writer.startSession(atSourceTime: .zero)

        let total = duration.seconds
        let chunkLength = 8 / frameRate
        var chunkEnd = total
        var lastOutput = -1.0
        do {
            while chunkEnd > 0 {
                try Task.checkCancellation()
                let chunkStart = max(0, chunkEnd - chunkLength)
                let reader = try AVAssetReader(asset: asset)
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ])
                output.alwaysCopiesSampleData = true
                // `add` without this check raises an exception that ends the app.
                guard reader.canAdd(output) else { throw EditorDerivedError.failed("The video could not be read.") }
                reader.add(output)
                reader.timeRange = CMTimeRange(start: CMTime(seconds: chunkStart, preferredTimescale: 600),
                                               end: CMTime(seconds: chunkEnd, preferredTimescale: 600))
                guard reader.startReading() else { throw reader.error ?? EditorDerivedError.failed("The video could not be read.") }
                var frames: [(CVPixelBuffer, Double)] = []
                while let sample = output.copyNextSampleBuffer() {
                    let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                    guard time >= chunkStart - 1e-6, time < chunkEnd - 1e-6, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                    frames.append((buffer, time))
                }
                if reader.status == .failed { throw reader.error ?? EditorDerivedError.failed("The video could not be read.") }
                for (buffer, time) in frames.sorted(by: { $0.1 > $1.1 }) {
                    var outputTime = max(0, total - time - 1 / frameRate)
                    if outputTime <= lastOutput { outputTime = lastOutput + 1 / (frameRate * 4) }
                    while !input.isReadyForMoreMediaData {
                        try Task.checkCancellation()
                        try checkWriter(writer)
                        try await Task.sleep(nanoseconds: 2_000_000)
                    }
                    guard adaptor.append(buffer, withPresentationTime: CMTime(seconds: outputTime, preferredTimescale: 60_000)) else {
                        throw writer.error ?? EditorDerivedError.failed("The backwards copy could not be written.")
                    }
                    lastOutput = outputTime
                }
                chunkEnd = chunkStart
                progress(min(1, (total - chunkEnd) / max(total, 0.001)))
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: duration)
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? EditorDerivedError.failed("The backwards copy could not be finished.") }
        } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        if (try? FileManager.default.moveItem(at: temporary, to: target)) == nil {
            try? FileManager.default.removeItem(at: temporary)
        }
        return target
    }

    /// A writer that failed or was cancelled never becomes ready again: stop instead of waiting forever.
    static func checkWriter(_ writer: AVAssetWriter) throws {
        if writer.status == .failed || writer.status == .cancelled {
            throw writer.error ?? EditorDerivedError.failed("The backwards copy could not be written.")
        }
    }

    /// The range in the reversed copy that shows the forward source range `range` backwards.
    static func reversedRange(_ range: EditorTimeRange, mediaDuration: EditorTime) -> EditorTimeRange {
        EditorTimeRange(start: Swift.max(.zero, mediaDuration - range.end), end: Swift.max(.zero, mediaDuration - range.start))
    }
}

// MARK: - Assets for building

/// Gives the composition builder its media: originals for export; proxies (when made) for preview; the
/// reversed copy for clips that play backwards.
protocol EditorAssetProviding: Sendable {
    func asset(for ref: EditorMediaRef, reversed: Bool, preview: Bool) async throws -> AVAsset
    func still(for ref: EditorMediaRef, maxPixelSize: CGFloat) async throws -> CGImage
    /// Which version of a photo `still` would give (changes when the photo changes), so a still written
    /// for an earlier build can be reused; nil when it cannot tell.
    func stillVersion(for ref: EditorMediaRef) -> String?
}

extension EditorAssetProviding {
    func stillVersion(for ref: EditorMediaRef) -> String? { nil }
}

struct EditorAssetProvider: EditorAssetProviding {
    var resolver: EditorMediaResolving
    var useProxies: Bool

    func asset(for ref: EditorMediaRef, reversed: Bool, preview: Bool) async throws -> AVAsset {
        if reversed, let url = EditorReversed.existing(for: ref) { return AVURLAsset(url: url) }
        if preview, useProxies, let url = EditorProxies.existing(for: ref) { return AVURLAsset(url: url) }
        return try await resolver.asset(for: ref)
    }

    func still(for ref: EditorMediaRef, maxPixelSize: CGFloat) async throws -> CGImage {
        try await resolver.image(for: ref, maxPixelSize: maxPixelSize)
    }

    func stillVersion(for ref: EditorMediaRef) -> String? {
        if case .photos(let identifier) = ref {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
                  let modified = asset.modificationDate else { return nil }
            return "photos|\(modified.timeIntervalSinceReferenceDate)"
        }
        guard let url = resolver.fileURL(for: ref),
              let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate, let size = values.fileSize else { return nil }
        return "\(url.path)|\(modified.timeIntervalSinceReferenceDate)|\(size)"
    }
}
