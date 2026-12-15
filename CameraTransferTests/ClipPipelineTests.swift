import XCTest
import AVFoundation
import CoreMedia
import CoreVideo
@testable import CameraTransfer

/// The whole clip finder on a tiny synthetic video written with AVAssetWriter (no real footage): 9 s of a
/// flat grey picture in silence, a hard cut, then 9 s of a slowly panning pattern with a tone. Analysis,
/// suggestions, a copy of a clip and a highlight reel; the original file must be byte-for-byte unchanged,
/// and the copies keep the place metadata and the orientation.
final class ClipPipelineTests: XCTestCase {
    private let width = 160
    private let height = 120
    private let fps: Int32 = 15
    private let seconds = 18
    private let cutAt = 9.0
    private let rotation = CGAffineTransform(rotationAngle: .pi / 2)

    func testWholePipelineOnASyntheticVideo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clip-pipeline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("synthetic.mov")
        try await makeVideo(at: source)
        let originalBytes = try Data(contentsOf: source)
        let asset = AVURLAsset(url: source)
        let sourceDuration = try await asset.load(.duration).seconds
        XCTAssertEqual(sourceDuration, Double(seconds), accuracy: 0.2)

        // Analysis.
        let analyzer = ClipAnalyzer(thermal: { 0 }, lowPower: { false })
        let analysis = try await analyzer.analyze(asset) { _, _ in }
        XCTAssertFalse(analysis.frames.isEmpty)
        XCTAssertTrue(analysis.hasSound)
        XCTAssertFalse(analysis.loudness.isEmpty)
        print("Clip pipeline: \(analysis.frames.count) frames, cuts \(analysis.sceneCuts), sound classified \(analysis.soundClassified), \(analysis.audio.count) sound moments")
        XCTAssertTrue(analysis.sceneCuts.contains { abs($0 - cutAt) <= 0.35 }, "scene change near \(cutAt) s: \(analysis.sceneCuts)")
        XCTAssertTrue(analysis.frames.contains { $0.motionX != nil }, "motion measured")

        // Suggestions: in the panning half, clear of the cut.
        let found = ClipWindows.suggestions(analysis)
        let best = try XCTUnwrap(found.suggestions.first, "a clip is suggested")
        print("Clip pipeline: suggestions \(found.suggestions.map { "\($0.range.start)-\($0.range.end) \($0.reason)" })")
        XCTAssertGreaterThanOrEqual(best.range.start, cutAt - 0.5)
        for clip in found.suggestions {
            for cut in analysis.sceneCuts {
                XCTAssertGreaterThanOrEqual(abs(clip.range.start - cut), 0.3 - 1e-6)
                XCTAssertGreaterThanOrEqual(abs(clip.range.end - cut), 0.3 - 1e-6)
            }
            XCTAssertFalse(clip.reason.isEmpty)
        }

        // One clip as a copy.
        let piece = await ClipExporter.plan(asset, range: best.range, cuts: analysis.sceneCuts)
        let clipURL = folder.appendingPathComponent("clip.mov")
        let reencoded = try await ClipExporter.export(asset, piece: piece, to: clipURL)
        let clip = AVURLAsset(url: clipURL)
        let clipDuration = try await clip.load(.duration).seconds
        print("Clip pipeline: piece \(piece), re-encoded \(reencoded), duration \(clipDuration)")
        XCTAssertEqual(clipDuration, piece.range.duration, accuracy: 0.35)
        XCTAssertLessThanOrEqual(clipDuration, best.range.duration + 2.4, "widened by at most 2 s")
        let clipTracks = try await clip.loadTracks(withMediaType: .video)
        let clipTrack = try XCTUnwrap(clipTracks.first)
        let transform = try await clipTrack.load(.preferredTransform)
        XCTAssertEqual(transform.b, rotation.b, accuracy: 1e-6, "orientation kept")
        XCTAssertEqual(transform.c, rotation.c, accuracy: 1e-6, "orientation kept")
        let clipMetadata = try await clip.load(.metadata)
        XCTAssertFalse(AVMetadataItem.metadataItems(from: clipMetadata, filteredByIdentifier: .quickTimeMetadataLocationISO6709).isEmpty,
                       "place metadata kept")

        // Date and place read from the original file.
        let item = BestVideoItem(id: CullContentID(rawValue: "VF|synthetic"), name: "synthetic", date: nil, duration: 0,
                                 assetIdentifier: nil, url: source, fileSize: Int64(originalBytes.count), cacheKey: "synthetic")
        let original = await ClipExporter.dateAndPlace(item, asset: asset)
        let place = try XCTUnwrap(original.place)
        XCTAssertEqual(place.latitude, 37, accuracy: 1e-6)
        XCTAssertEqual(place.longitude, -122, accuracy: 1e-6)

        // A highlight reel of two parts.
        let reelURL = folder.appendingPathComponent("reel.mov")
        _ = try await ClipExporter.exportReel(asset, segments: [VideoTimeRange(start: 10, end: 12.5), VideoTimeRange(start: 14, end: 17)], to: reelURL)
        let reel = AVURLAsset(url: reelURL)
        let reelDuration = try await reel.load(.duration).seconds
        XCTAssertEqual(reelDuration, 5.5, accuracy: 0.5)
        let reelTracks = try await reel.loadTracks(withMediaType: .video)
        let reelTrack = try XCTUnwrap(reelTracks.first)
        let reelTransform = try await reelTrack.load(.preferredTransform)
        XCTAssertEqual(reelTransform.b, rotation.b, accuracy: 1e-6, "reel orientation kept")

        // The original was only read.
        XCTAssertEqual(try Data(contentsOf: source), originalBytes, "the original is unchanged")

        // Cached analyses come back the same.
        let cacheFolder = folder.appendingPathComponent("cache", isDirectory: true)
        let cache = ClipCache(directory: cacheFolder)
        cache.store(analysis, forKey: item.cacheKey)
        XCTAssertEqual(cache.analysis(forKey: item.cacheKey), analysis)
    }

    func testAnalysisStopsWhenCancelled() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clip-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("synthetic.mov")
        try await makeVideo(at: source)
        let asset = AVURLAsset(url: source)
        let task = Task { () -> ClipAnalysis in
            try await ClipAnalyzer(thermal: { 0 }, lowPower: { false }).analyze(asset) { _, _ in }
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected the analysis to stop")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    // MARK: Synthetic video

    private final class Counter: @unchecked Sendable {
        var value = 0
        var finished = false
    }

    private func makeVideo(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: Int(fps)]
        ])
        video.expectsMediaDataInRealTime = false
        video.transform = rotation
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        XCTAssertTrue(writer.canAdd(video))
        writer.add(video)
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000
        ])
        audio.expectsMediaDataInRealTime = false
        XCTAssertTrue(writer.canAdd(audio))
        writer.add(audio)

        let location = AVMutableMetadataItem()
        location.identifier = .quickTimeMetadataLocationISO6709
        location.value = "+37.0000-122.0000/" as NSString
        location.dataType = kCMMetadataBaseDataType_UTF8 as String
        let created = AVMutableMetadataItem()
        created.identifier = .quickTimeMetadataCreationDate
        created.value = "2026-01-02T03:04:05Z" as NSString
        created.dataType = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [location, created]

        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)

        let totalFrames = Int(fps) * seconds
        let cutFrame = Int(cutAt * Double(fps))
        let frameCounter = Counter()
        let sampleRate = 44_100
        let chunk = 4_410
        let totalSamples = sampleRate * seconds
        let audioCounter = Counter()
        let format = try makeAudioFormat(sampleRate: sampleRate)
        let frameWidth = width, frameHeight = height, frameRate = fps, cutTime = cutAt

        let group = DispatchGroup()
        group.enter()
        group.enter()
        video.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic.video")) {
            while video.isReadyForMoreMediaData && !frameCounter.finished {
                let index = frameCounter.value
                if index >= totalFrames {
                    frameCounter.finished = true
                    video.markAsFinished()
                    group.leave()
                    return
                }
                if let buffer = Self.pixelBuffer(index: index, cutFrame: cutFrame, width: frameWidth, height: frameHeight) {
                    adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: frameRate))
                }
                frameCounter.value += 1
            }
        }
        audio.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic.audio")) {
            while audio.isReadyForMoreMediaData && !audioCounter.finished {
                let start = audioCounter.value
                if start >= totalSamples {
                    audioCounter.finished = true
                    audio.markAsFinished()
                    group.leave()
                    return
                }
                let count = min(chunk, totalSamples - start)
                let samples: [Int16] = (0..<count).map { offset in
                    let t = Double(start + offset) / Double(sampleRate)
                    guard t >= cutTime else { return 0 }
                    return Int16(12_000 * sin(2 * Double.pi * 440 * t))
                }
                if let buffer = Self.audioBuffer(samples, start: start, sampleRate: sampleRate, format: format) {
                    audio.append(buffer)
                }
                audioCounter.value += count
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            group.notify(queue: .global()) { continuation.resume() }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    /// Before the cut a flat grey frame; after it a grey-level checkerboard moving 1 pixel per frame (a
    /// slow pan), never clipped to black or white.
    private static func pixelBuffer(index: Int, cutFrame: Int, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferCGImageCompatibilityKey as String: true,
                          kCVPixelBufferCGBitmapContextCompatibilityKey as String: true] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let shift = max(0, index - cutFrame)
        for y in 0..<height {
            for x in 0..<width {
                let value: UInt8
                if index < cutFrame {
                    value = 90
                } else {
                    let cell = (((x + shift) / 12) + (y / 12)) % 2
                    value = cell == 0 ? 60 : 200
                }
                let offset = y * rowBytes + x * 4
                pixels[offset] = value
                pixels[offset + 1] = value
                pixels[offset + 2] = value
                pixels[offset + 3] = 255
            }
        }
        return buffer
    }

    private func makeAudioFormat(sampleRate: Int) throws -> CMAudioFormatDescription {
        var description = AudioStreamBasicDescription(mSampleRate: Float64(sampleRate), mFormatID: kAudioFormatLinearPCM,
                                                      mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                                      mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
                                                      mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil,
                                                    magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        XCTAssertEqual(status, noErr)
        return try XCTUnwrap(format)
    }

    private static func audioBuffer(_ samples: [Int16], start: Int, sampleRate: Int, format: CMAudioFormatDescription) -> CMSampleBuffer? {
        let bytes = samples.count * MemoryLayout<Int16>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: bytes, flags: 0, blockBufferOut: &block) == kCMBlockBufferNoErr,
              let block else { return nil }
        let copied = samples.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var sample: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: block,
                                                                          formatDescription: format, sampleCount: samples.count,
                                                                          presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(sampleRate)),
                                                                          packetDescriptions: nil, sampleBufferOut: &sample)
        return status == noErr ? sample : nil
    }
}
