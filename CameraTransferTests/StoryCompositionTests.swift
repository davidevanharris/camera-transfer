import XCTest
import AVFoundation
import CoreVideo
@testable import CameraTransfer

/// Builds tiny synthetic clips with AVAssetWriter (grey frames, no personal data) and checks that a story
/// edit composes, renders and exports from them.
final class StoryCompositionTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("story-comp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A clip of `seconds` at 10 fps, `size` pixels, with an optional track transform (portrait).
    private func makeClip(_ name: String, size: CGSize, seconds: Double, grey: UInt8,
                          transform: CGAffineTransform = .identity) async throws -> URL {
        let url = folder.appendingPathComponent(name + ".mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ])
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height)
        ])
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let fps: Int32 = 10
        for frame in 0..<Int(seconds * Double(fps)) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            let pool = try XCTUnwrap(adaptor.pixelBufferPool)
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            if let base = CVPixelBufferGetBaseAddress(pixels) {
                memset(base, Int32(grey), CVPixelBufferGetDataSize(pixels))
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, writer.error?.localizedDescription ?? "")
        return url
    }

    /// 1 s of a 440 Hz tone, then 2 s of silence (16 kHz mono).
    private func makeTone() throws -> URL {
        let url = folder.appendingPathComponent("tone.caf")
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false))
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        let data = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<48_000 { data[i] = i < 16_000 ? 0.5 * sin(Float(i) * 2 * .pi * 440 / 16_000) : 0 }
        try file.write(from: buffer)
        return url
    }

    private func item(_ id: Int, video: String, start: Double, end: Double) -> StoryItem {
        StoryItem(StoryCandidate(id: id, videoID: video, range: VideoTimeRange(start: start, end: end), kind: .action,
                                 text: "", score: 0.5), reason: "test")
    }

    func testCompositionPlaysMixedOrientationsWithCrossfadesAndExports() async throws {
        let landscape = try await makeClip("a", size: CGSize(width: 160, height: 90), seconds: 3, grey: 60)
        // Portrait: landscape pixels with a 90° track transform, as phones record.
        let rotate = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 90, ty: 0)
        let portrait = try await makeClip("b", size: CGSize(width: 160, height: 90), seconds: 3, grey: 140, transform: rotate)
        let short = try await makeClip("c", size: CGSize(width: 160, height: 90), seconds: 2, grey: 220)
        let assets: [String: AVAsset] = ["v1": AVURLAsset(url: landscape), "v2": AVURLAsset(url: portrait), "v3": AVURLAsset(url: short)]
        let items = [item(1, video: "v1", start: 0.5, end: 2.5), item(2, video: "v2", start: 0, end: 2), item(3, video: "v3", start: 0, end: 1.5)]

        let edit = try await StoryComposer.build(items, assets: assets, transition: .crossfade)
        XCTAssertEqual(edit.duration, StoryTimeline.total([2, 2, 1.5], transition: .crossfade), accuracy: 0.05)
        XCTAssertEqual(edit.renderSize, CGSize(width: 160, height: 90), "landscape majority; the portrait clip is letterboxed")
        XCTAssertEqual(edit.entries.map(\.itemID), [1, 2, 3])
        XCTAssertEqual(edit.entries[1].overlapBefore, 0.4, accuracy: 1e-9)

        // Drawing instructions cover the whole edit without gaps; crossfades blend two layers.
        let instructions = edit.videoComposition.instructions
        XCTAssertEqual(CMTimeGetSeconds(instructions.first!.timeRange.start), 0, accuracy: 1e-6)
        for (a, b) in zip(instructions, instructions.dropFirst()) {
            XCTAssertEqual(CMTimeCompare(a.timeRange.end, b.timeRange.start), 0)
        }
        XCTAssertEqual(CMTimeGetSeconds(instructions.last!.timeRange.end), edit.composition.duration.seconds, accuracy: 1e-6)
        let blends = instructions.compactMap { $0 as? AVVideoCompositionInstruction }.filter { $0.layerInstructions.count == 2 }
        XCTAssertEqual(blends.count, 2)

        // Frames render (in the crossfade and in the last moment) at the edit's size.
        let generator = AVAssetImageGenerator(asset: edit.composition)
        generator.videoComposition = edit.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for seconds in [0.5, 1.8, 4.2] {
            let frame = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            XCTAssertEqual(frame.width, 160)
            XCTAssertEqual(frame.height, 90)
        }
        XCTAssertNotNil(edit.playerItem().videoComposition)

        let cut = try await StoryComposer.build(items, assets: assets, transition: .cut)
        XCTAssertEqual(cut.duration, 5.5, accuracy: 0.05)
        XCTAssertTrue(cut.videoComposition.instructions.allSatisfy { ($0 as? AVVideoCompositionInstruction)?.layerInstructions.count == 1 })

        // Export: a new file with the edit's size, length and the last moment's date.
        let output = folder.appendingPathComponent("edit.mov")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try await StoryExporter.export(edit, date: date, to: output) { _ in }
        let exported = AVURLAsset(url: output)
        let duration = try await exported.load(.duration).seconds
        XCTAssertEqual(duration, edit.duration, accuracy: 0.15)
        let tracks = try await exported.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size.width, 160, accuracy: 1)
        XCTAssertEqual(size.height, 90, accuracy: 1)
        let created = try await exported.load(.creationDate)
        let createdDate = try await created?.load(.dateValue)
        XCTAssertNotNil(createdDate, "the export carries a creation date")
        if let createdDate { XCTAssertEqual(createdDate.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 1) }
        // The sources are untouched.
        XCTAssertTrue(FileManager.default.fileExists(atPath: landscape.path))
    }

    func testNothingToPlay() async {
        do {
            _ = try await StoryComposer.build([], assets: [:], transition: .cut)
            XCTFail("expected an error")
        } catch {
            XCTAssertNotNil(error as? StoryComposeError)
        }
    }

    func testSoundScanMeasuresLevelsAndReportsMissingSound() async throws {
        let tone = AVURLAsset(url: try makeTone())
        let scan = try await StorySoundScan.scan(tone)
        XCTAssertTrue(scan.hasAudio)
        XCTAssertEqual(Double(scan.levels.count), 12, accuracy: 1)
        XCTAssertGreaterThan(scan.levels.first ?? -160, -15, "the tone is loud")
        XCTAssertLessThan(scan.levels.last ?? 0, -100, "then silence")
        XCTAssertGreaterThan(scan.profile.peakLevel, -15)

        let silentVideo = AVURLAsset(url: try await makeClip("silent", size: CGSize(width: 64, height: 64), seconds: 1, grey: 10))
        let none = try await StorySoundScan.scan(silentVideo)
        XCTAssertFalse(none.hasAudio)
        let read = try await StoryAudio.read(silentVideo, format: AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!) { _, _ in }
        XCTAssertFalse(read)
    }
}
