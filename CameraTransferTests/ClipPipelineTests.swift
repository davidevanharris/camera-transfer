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
            // The simulator's media services can stall under the parallel test load: a stalled write
            // is abandoned after its deadline and written again once into a new file.
            var source = folder.appendingPathComponent("synthetic.mov")
            do {
                try await makeVideo(at: source)
            } catch {
                source = folder.appendingPathComponent("synthetic-2.mov")
                try await makeVideo(at: source)
            }
            let originalBytes = try Data(contentsOf: source)
            // Sound classification is not asserted here and is slow on a busy simulator: loudness only.
            let analyzer = ClipAnalyzer(thermal: { 0 }, lowPower: { false }, classifiesSound: false)
            let asset = AVURLAsset(url: source)
            // A failure is reported as itself; only a stall of the simulator's media services runs into the deadline.
            let outcome = await ClipAnalyzer.withDeadline(seconds: 180, { () -> Result<ClipAnalysis, Error>? in
                do { return .success(try await analyzer.analyze(asset) { _, _ in }) } catch { return .failure(error) }
            })
            guard let outcome else {
                throw NSError(domain: "ClipPipelineTests", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "the analysis did not finish within 180 s (media services stalled)"])
            }
            let analysis = try outcome.get()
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

    func testPipeline12StoppedClipCopyLeavesNoFile() async throws {
        let fixture = try await shared()
        let asset = AVURLAsset(url: fixture.source)
        let url = fixture.folder.appendingPathComponent("clip-stopped.mov")
        let exact = ClipCopyPlan.Piece(range: VideoTimeRange(start: 10.4, end: 16.4), passthrough: false, widenedBy: 0)
        let task = Task { try await ClipExporter.export(asset, piece: exact, to: url) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected the copy to stop")
        } catch {
            XCTAssertTrue(error is CancellationError, "a stop is not reported as a failure: \(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "no part-written copy is left")

        let reelURL = fixture.folder.appendingPathComponent("reel-stopped.mov")
        let reel = Task { try await ClipExporter.exportReel(asset, segments: [VideoTimeRange(start: 10, end: 12.5)], to: reelURL) }
        reel.cancel()
        do {
            _ = try await reel.value
            XCTFail("expected the reel to stop")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: reelURL.path))
    }

    @MainActor
    func testPipeline13StoppingASaveShowsNoMessageAndKeepsNoFiles() async throws {
        let fixture = try await shared()
        let cache = ClipCache(directory: fixture.folder.appendingPathComponent("stop-cache", isDirectory: true))
        cache.store(fixture.analysis, forKey: "synthetic-stop")
        let item = BestVideoItem(id: CullContentID(rawValue: "VF|synthetic-stop"), name: "synthetic", date: nil, duration: 0,
                                 assetIdentifier: nil, url: fixture.source, fileSize: Int64(fixture.originalBytes.count),
                                 cacheKey: "synthetic-stop")
        let model = ClipFinderModel(video: item, cache: cache)
        await model.start()?.value  // the cached analysis is read off the main thread
        let clip = try XCTUnwrap(model.visible.first, "the cached analysis gives a suggestion")
        let clipsFolder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipsToShare", isDirectory: true)
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: clipsFolder.path)) ?? [])

        model.save([clip.id], asReel: false)
        XCTAssertTrue(model.isSaving)
        let saving = try XCTUnwrap(model.saveInProgress)
        model.cancelSave()
        XCTAssertTrue(model.isStoppingSave, "the row says it is stopping and offers no second Stop")
        // The save's own end, not a clock: a stop that hung would hang here rather than pass.
        await saving.value

        XCTAssertFalse(model.isSaving, "the save stops instead of hanging")
        XCTAssertEqual(model.saveState, .idle, "a stop shows no error and no success message")
        XCTAssertTrue(model.shareFiles.isEmpty)
        let after = Set((try? FileManager.default.contentsOfDirectory(atPath: clipsFolder.path)) ?? [])
        XCTAssertTrue(after.subtracting(before).isEmpty, "the stopped save's temporary folder is removed: \(after.subtracting(before))")
        XCTAssertEqual(try Data(contentsOf: fixture.source), fixture.originalBytes, "the original is unchanged")
    }

    // MARK: Synthetic video

    private struct FixtureError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = "Synthetic video: " + text }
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
        guard writer.canAdd(video) else { throw FixtureError("the writer refused the video input") }
        writer.add(video)
        // Uncompressed sound (no encoder: the simulator's AAC encoder took minutes).
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: nil,
                                       sourceFormatHint: try makeAudioFormat(sampleRate: 44_100))
        audio.expectsMediaDataInRealTime = false
        guard writer.canAdd(audio) else { throw FixtureError("the writer refused the audio input") }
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

        guard writer.startWriting() else { throw FixtureError("the writer did not start: \(String(describing: writer.error))") }
        writer.startSession(atSourceTime: .zero)

        // One loop in time order (the input that is behind goes next), so neither input waits for the
        // other to catch up.
        let totalFrames = Int(fps) * seconds
        let cutFrame = Int(cutAt * Double(fps))
        let sampleRate = 44_100
        let chunk = 4_410
        let totalSamples = sampleRate * seconds
        let format = try makeAudioFormat(sampleRate: sampleRate)
        var frame = 0
        var sample = 0
        // Each input is marked finished as soon as it is complete: AVAssetWriter interleaves the inputs
        // and otherwise waits for more of the finished one, so neither became ready again (the hang).
        var videoFinished = false
        var audioFinished = false
        let deadline = Date().addingTimeInterval(60)
        while (frame < totalFrames || sample < totalSamples) && writer.status == .writing && Date() < deadline {
            let videoTime = Double(frame) / Double(fps)
            let audioTime = Double(sample) / Double(sampleRate)
            let videoFirst = frame < totalFrames && (sample >= totalSamples || videoTime <= audioTime)
            if videoFirst && video.isReadyForMoreMediaData {
                appendFrame(&frame, cutFrame: cutFrame, adaptor: adaptor)
            } else if !videoFirst && sample < totalSamples && audio.isReadyForMoreMediaData {
                appendAudio(&sample, chunk: chunk, total: totalSamples, sampleRate: sampleRate, format: format, input: audio)
            } else if frame < totalFrames && video.isReadyForMoreMediaData {
                appendFrame(&frame, cutFrame: cutFrame, adaptor: adaptor)
            } else if sample < totalSamples && audio.isReadyForMoreMediaData {
                appendAudio(&sample, chunk: chunk, total: totalSamples, sampleRate: sampleRate, format: format, input: audio)
            } else {
                // Waiting for the writer: sleep without holding a thread of the shared pool.
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            if frame >= totalFrames && !videoFinished {
                video.markAsFinished()
                videoFinished = true
            }
            if sample >= totalSamples && !audioFinished {
                audio.markAsFinished()
                audioFinished = true
            }
        }
        guard frame == totalFrames, sample == totalSamples else {
            writer.cancelWriting()
            throw FixtureError("wrote \(frame) of \(totalFrames) frames and \(sample) of \(totalSamples) samples in 60 s (\(String(describing: writer.error)))")
        }
        if !videoFinished { video.markAsFinished() }
        if !audioFinished { audio.markAsFinished() }
        let finished = await ClipAnalyzer.withDeadline(seconds: 30) { () async -> Bool? in
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                writer.finishWriting { continuation.resume() }
            }
            return true
        }
        guard finished == true, writer.status == .completed else {
            throw FixtureError("the writer did not finish (\(String(describing: writer.error)))")
        }
    }

    private func appendFrame(_ frame: inout Int, cutFrame: Int, adaptor: AVAssetWriterInputPixelBufferAdaptor) {
        if let buffer = Self.pixelBuffer(index: frame, cutFrame: cutFrame, width: width, height: height) {
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
        }
        frame += 1
    }

    private func appendAudio(_ sample: inout Int, chunk: Int, total: Int, sampleRate: Int, format: CMAudioFormatDescription,
                             input: AVAssetWriterInput) {
        let count = min(chunk, total - sample)
        let start = sample
        let values: [Int16] = (0..<count).map { offset in
            let t = Double(start + offset) / Double(sampleRate)
            guard t >= cutAt else { return 0 }
            return Int16(12_000 * sin(2 * Double.pi * 440 * t))
        }
        if let buffer = Self.audioBuffer(values, start: start, sampleRate: sampleRate, format: format) {
            input.append(buffer)
        }
        sample += count
    }

    /// Before the cut a flat grey frame; after it a fixed random pattern of grey blocks moving 1 pixel per
    /// frame (a slow pan; not periodic, so registration has one answer), never clipped to black or white.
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
                    var hash = UInt32((x + shift) / 8) &* 374_761_393 &+ UInt32(y / 8) &* 668_265_263
                    hash = (hash ^ (hash >> 13)) &* 1_274_126_177
                    value = (hash >> 16) & 1 == 0 ? 60 : 200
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
