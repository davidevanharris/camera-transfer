import XCTest
import AVFoundation
import CoreMedia
import CoreVideo
@testable import CameraTransfer

/// The whole clip finder on a tiny synthetic video written with AVAssetWriter (no real footage): 9 s of a
/// flat grey picture in silence, a hard cut, then 9 s of a slowly panning pattern with a tone. The stages
/// run in order (01 ... 10) on one video and one analysis, each its own test so a failure names its stage:
/// writing, analysis (frames, sound, motion), the scene change, suggestions, a clip copy (length,
/// orientation, place), the original's date and place, a highlight reel, the original left unchanged, the
/// cache, and stopping.
final class ClipPipelineTests: XCTestCase {
    private let width = 160
    private let height = 120
    private let fps: Int32 = 15
    private let seconds = 18
    private let cutAt = 9.0
    private let rotation = CGAffineTransform(rotationAngle: .pi / 2)

    private struct Fixture {
        var folder: URL
        var source: URL
        var originalBytes: Data
        var analysis: ClipAnalysis
    }

    private static var fixture: Fixture?
    private static var fixtureError: String?

    override class func tearDown() {
        if let folder = fixture?.folder { try? FileManager.default.removeItem(at: folder) }
        fixture = nil
        super.tearDown()
    }

    /// The video and its analysis, made once for the class.
    private func shared() async throws -> Fixture {
        if let fixture = Self.fixture { return fixture }
        if let error = Self.fixtureError { throw NSError(domain: "ClipPipelineTests", code: 1, userInfo: [NSLocalizedDescriptionKey: error]) }
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clip-pipeline-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let source = folder.appendingPathComponent("synthetic.mov")
            try await makeVideo(at: source)
            let originalBytes = try Data(contentsOf: source)
            let analysis = try await ClipAnalyzer(thermal: { 0 }, lowPower: { false }).analyze(AVURLAsset(url: source)) { _, _ in }
            let fixture = Fixture(folder: folder, source: source, originalBytes: originalBytes, analysis: analysis)
            Self.fixture = fixture
            return fixture
        } catch {
            Self.fixtureError = "\(error)"
            throw error
        }
    }

    private func displaySize(_ url: URL) async throws -> CGSize {
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let shown = size.applying(transform)
        return CGSize(width: abs(shown.width), height: abs(shown.height))
    }

    func testPipeline01WritesTheSyntheticVideo() async throws {
        let fixture = try await shared()
        let asset = AVURLAsset(url: fixture.source)
        let duration = try await asset.load(.duration).seconds
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(duration, Double(seconds), accuracy: 0.25)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 1)
        let shown = try await displaySize(fixture.source)
        XCTAssertGreaterThan(shown.height, shown.width, "the synthetic video is portrait by its transform")
    }

    func testPipeline02MeasuresFramesSoundAndMotion() async throws {
        let analysis = try await shared().analysis
        XCTAssertGreaterThanOrEqual(analysis.frames.count, 30)
        XCTAssertTrue(analysis.hasSound)
        XCTAssertGreaterThan(analysis.loudness.count, 150)
        XCTAssertTrue(analysis.frames.contains { $0.motionX != nil }, "motion measured")
        let loudAfterCut = analysis.loudness.suffix(40).reduce(0, +) / 40
        let quietBefore = analysis.loudness.prefix(40).reduce(0, +) / 40
        XCTAssertGreaterThan(loudAfterCut, quietBefore + 20, "the tone is louder than the silence")
    }

    func testPipeline03FindsTheSceneChange() async throws {
        let analysis = try await shared().analysis
        XCTAssertTrue(analysis.sceneCuts.contains { abs($0 - cutAt) <= 0.35 }, "scene change near \(cutAt) s: \(analysis.sceneCuts)")
        XCTAssertLessThanOrEqual(analysis.sceneCuts.count, 2, "a pan is not a scene change: \(analysis.sceneCuts)")
    }

    func testPipeline04SuggestsAClipAfterTheCut() async throws {
        let analysis = try await shared().analysis
        let found = ClipWindows.suggestions(analysis)
        let best = try XCTUnwrap(found.suggestions.first, "a clip is suggested")
        XCTAssertGreaterThanOrEqual(best.range.start, cutAt - 0.5)
        XCTAssertGreaterThanOrEqual(best.range.duration, 6 * 0.8 - 1e-6)
        for clip in found.suggestions {
            for cut in analysis.sceneCuts {
                XCTAssertGreaterThanOrEqual(abs(clip.range.start - cut), 0.3 - 1e-6)
                XCTAssertGreaterThanOrEqual(abs(clip.range.end - cut), 0.3 - 1e-6)
            }
            XCTAssertFalse(clip.reason.isEmpty)
            XCTAssertFalse(clip.reason.lowercased().contains("face"), clip.reason)
        }
    }

    func testPipeline05SavesAClipCopy() async throws {
        let fixture = try await shared()
        let asset = AVURLAsset(url: fixture.source)
        let range = VideoTimeRange(start: 10.4, end: 16.4)
        let piece = await ClipExporter.plan(asset, range: range, cuts: fixture.analysis.sceneCuts)
        XCTAssertLessThanOrEqual(piece.range.start, range.start)
        XCTAssertGreaterThanOrEqual(piece.range.start, range.start - 2 - 1e-6)
        let url = fixture.folder.appendingPathComponent("clip.mov")
        _ = try await ClipExporter.export(asset, piece: piece, to: url)
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(duration, piece.range.duration, accuracy: 0.35)
        let shown = try await displaySize(url)
        XCTAssertGreaterThan(shown.height, shown.width, "orientation kept")

        let exact = ClipCopyPlan.Piece(range: range, passthrough: false, widenedBy: 0)
        let exactURL = fixture.folder.appendingPathComponent("clip-exact.mov")
        let reencoded = try await ClipExporter.export(asset, piece: exact, to: exactURL)
        XCTAssertTrue(reencoded)
        let exactDuration = try await AVURLAsset(url: exactURL).load(.duration).seconds
        XCTAssertEqual(exactDuration, range.duration, accuracy: 0.35)
        let exactShown = try await displaySize(exactURL)
        XCTAssertGreaterThan(exactShown.height, exactShown.width, "orientation kept when re-encoded")
    }

    func testPipeline06ClipKeepsThePlace() async throws {
        let fixture = try await shared()
        let url = fixture.folder.appendingPathComponent("clip-place.mov")
        let piece = ClipCopyPlan.Piece(range: VideoTimeRange(start: 10, end: 16), passthrough: true, widenedBy: 0)
        _ = try await ClipExporter.export(AVURLAsset(url: fixture.source), piece: piece, to: url)
        let metadata = try await AVURLAsset(url: url).load(.metadata)
        XCTAssertFalse(AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .quickTimeMetadataLocationISO6709).isEmpty,
                       "place metadata kept: \(metadata.map { $0.identifier?.rawValue ?? "?" })")
    }

    func testPipeline07ReadsTheOriginalDateAndPlace() async throws {
        let fixture = try await shared()
        let item = BestVideoItem(id: CullContentID(rawValue: "VF|synthetic"), name: "synthetic", date: nil, duration: 0,
                                 assetIdentifier: nil, url: fixture.source, fileSize: Int64(fixture.originalBytes.count), cacheKey: "synthetic")
        let original = await ClipExporter.dateAndPlace(item, asset: AVURLAsset(url: fixture.source))
        let place = try XCTUnwrap(original.place)
        XCTAssertEqual(place.latitude, 37, accuracy: 1e-6)
        XCTAssertEqual(place.longitude, -122, accuracy: 1e-6)
    }

    func testPipeline08JoinsAHighlightReel() async throws {
        let fixture = try await shared()
        let url = fixture.folder.appendingPathComponent("reel.mov")
        _ = try await ClipExporter.exportReel(AVURLAsset(url: fixture.source),
                                              segments: [VideoTimeRange(start: 10, end: 12.5), VideoTimeRange(start: 14, end: 17)], to: url)
        let reelDuration = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(reelDuration, 5.5, accuracy: 0.5)
        let shown = try await displaySize(url)
        XCTAssertGreaterThan(shown.height, shown.width, "reel orientation kept")
    }

    func testPipeline09NeverChangesTheOriginal() async throws {
        let fixture = try await shared()
        XCTAssertEqual(try Data(contentsOf: fixture.source), fixture.originalBytes, "the original is unchanged")
    }

    func testPipeline10CachesTheAnalysis() async throws {
        let fixture = try await shared()
        let cache = ClipCache(directory: fixture.folder.appendingPathComponent("cache", isDirectory: true))
        cache.store(fixture.analysis, forKey: "synthetic")
        let back = try XCTUnwrap(cache.analysis(forKey: "synthetic"), "stored (only finite numbers)")
        XCTAssertEqual(back.frames.count, fixture.analysis.frames.count)
        XCTAssertEqual(back, fixture.analysis)
    }

    func testPipeline11StopsWhenCancelled() async throws {
        let fixture = try await shared()
        let asset = AVURLAsset(url: fixture.source)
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
        let waited = await Task.detached { group.wait(timeout: .now() + 300) }.value
        XCTAssertEqual(waited, .success, "the synthetic video was written in time")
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
