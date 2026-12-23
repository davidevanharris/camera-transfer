import XCTest
import AVFoundation
import ImageIO
import CoreImage
import UniformTypeIdentifiers
@testable import CameraTransfer

/// Make Live Photo and Change Key Photo: the pair the writer makes (read back with ImageIO and
/// AVFoundation), the rules of the sheet and its wording. Synthetic images only.
final class LivePhotoTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("LivePhotoTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Synthetic images

    private static func image(width: Int, height: Int, shade: Int, space: CGColorSpace? = nil) -> CGImage {
        let colorSpace = space ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [CGFloat(shade % 256) / 255, 0.4, 0.6, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!)
        context.fill(CGRect(x: shade * 7 % max(1, width - 20), y: height / 3, width: 20, height: 20))
        return context.makeImage()!
    }

    /// A JPEG with orientation 6, a capture date, GPS and a Display P3 profile (all made up).
    private static func keyJPEG(width: Int = 1600, height: Int = 1200) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:05:01 10:00:00",
                                             kCGImagePropertyExifSubsecTimeOriginal: "25"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 10.5, kCGImagePropertyGPSLatitudeRef: "S",
                                            kCGImagePropertyGPSLongitude: 20.25, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Sample Maker", kCGImagePropertyTIFFOrientation: 6]
        ]
        CGImageDestinationAddImage(destination, image(width: width, height: height, shade: 200,
                                                      space: CGColorSpace(name: CGColorSpace.displayP3)!), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String] = []
        private var active = 0
        private(set) var maxActive = 0
        func append(_ line: String) { lock.lock(); storage.append(line); lock.unlock() }
        func begin() { lock.lock(); active += 1; maxActive = max(maxActive, active); lock.unlock() }
        func end() { lock.lock(); active -= 1; lock.unlock() }
        var lines: [String] { lock.lock(); defer { lock.unlock() }; return storage }
    }

    private func input(count: Int, key: Int, fps: Int, log: Log? = nil,
                       size: @escaping @Sendable (Int) -> (Int, Int) = { _ in (2400, 1800) }) -> LivePhotoInput {
        LivePhotoInput(frameCount: count, keyIndex: key, fps: fps, still: .data(Self.keyJPEG())) { index, maxPixelSize in
            log?.begin()
            defer { log?.end() }
            log?.append("load \(index)")
            let (width, height) = size(index)
            let scale = min(1, Double(maxPixelSize) / Double(max(width, height)))
            return Self.image(width: Int(Double(width) * scale), height: Int(Double(height) * scale), shade: index * 10)
        }
    }

    // MARK: Writer

    func testWriterPairsPhotoAndVideoAndMarksTheKeyFrame() async throws {
        // A UUID, as Photos uses (ImageIO stores maker note 17 in a 36-character field).
        let id = UUID().uuidString
        let files = try await LivePhotoWriter.write(input(count: 12, key: 7, fps: 10), to: folder, name: "PAIR", identifier: id)

        // Photo: HEIC with the identifier in the Apple maker note.
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(files.photoURL as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.heic.identifier)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let maker = try XCTUnwrap(properties[kCGImagePropertyMakerAppleDictionary] as? [String: Any])
        XCTAssertEqual(maker["17"] as? String, id)

        // Video: same identifier at the top level; still-image-time at frame 7 of 10 fps.
        let movie = AVURLAsset(url: files.videoURL)
        let metadata = try await movie.load(.metadata)
        let content = metadata.first { $0.identifier?.rawValue == "mdta/" + LivePhotoWriter.contentIdentifierKey }
        let contentValue = try await content?.load(.stringValue)
        XCTAssertEqual(contentValue, id)
        print("Live Photo test codec: \(files.videoCodec.rawValue), photo \(files.photoBytes) B, video \(files.videoBytes) B")
        let stillTime = try await LivePhotoLibrary.stillImageTime(of: movie)
        XCTAssertEqual(try XCTUnwrap(stillTime), 0.7, accuracy: 0.001)
        let duration = try await movie.load(.duration).seconds
        XCTAssertEqual(duration, 1.2, accuracy: 0.02)
        let tracks = try await movie.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let natural = try await track.load(.naturalSize)
        XCTAssertEqual(natural, CGSize(width: 1920, height: 1440), "video frames fitted to 1920 on the long edge")
        XCTAssertEqual(files.videoPixelSize, CGSize(width: 1920, height: 1440))
        XCTAssertEqual(files.photoBytes, LivePhotoWriter.fileSize(files.photoURL))
        XCTAssertGreaterThan(files.videoBytes, 0)
    }

    func testKeyPhotoKeepsFullSizeAndMetadata() async throws {
        let files = try await LivePhotoWriter.write(input(count: 3, key: 1, fps: 10), to: folder, name: "META")
        XCTAssertEqual(files.stillPixelSize, CGSize(width: 1600, height: 1200), "the still is not scaled")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(files.photoURL as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 1600)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 1200)
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6)
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, "2024:05:01 10:00:00")
        let gps = try XCTUnwrap(properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        let coordinate = try XCTUnwrap(LivePhotoPlan.coordinate(gps: gps))
        XCTAssertEqual(coordinate.latitude, -10.5, accuracy: 0.0001)
        XCTAssertEqual(coordinate.longitude, 20.25, accuracy: 0.0001)
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        XCTAssertEqual(tiff[kCGImagePropertyTIFFMake] as? String, "Sample Maker")
        let profile = try XCTUnwrap(properties[kCGImagePropertyProfileName] as? String)
        XCTAssertTrue(profile.contains("P3"), "colour profile kept: \(profile)")
        XCTAssertEqual(LivePhotoLibrary.location(ofImageAt: files.photoURL)?.coordinate.latitude ?? 0, -10.5, accuracy: 0.0001)
    }

    func testFramesAreReadOneAtATimeInOrderWithTheKeyFirst() async throws {
        let log = Log()
        _ = try await LivePhotoWriter.write(input(count: 6, key: 3, fps: 5, log: log), to: folder, name: "LAZY") { done, _ in
            log.append("wrote \(done)")
        }
        let lines = log.lines
        XCTAssertEqual(lines.filter { $0.hasPrefix("load") }, ["load 3", "load 0", "load 1", "load 2", "load 4", "load 5"],
                       "each frame loaded once; the key frame first and reused")
        XCTAssertEqual(log.maxActive, 1, "never two frames decoding at once")
        // A frame is loaded only after the one before it was written ("wrote n": n frames done).
        for index in [1, 2, 4, 5] {
            let load = try XCTUnwrap(lines.firstIndex(of: "load \(index)"))
            let previousWritten = try XCTUnwrap(lines.firstIndex(of: "wrote \(index)"))
            XCTAssertGreaterThan(load, previousWritten)
        }
        XCTAssertEqual(lines.last, "wrote 6")
    }

    func testMixedOrientationsAndSizesFitTheKeyFramesShape() async throws {
        // A portrait key frame among landscape frames of other sizes.
        let files = try await LivePhotoWriter.write(input(count: 5, key: 2, fps: 10, size: { index in
            index == 2 ? (1200, 1600) : (index.isMultiple(of: 2) ? (4000, 3000) : (900, 600))
        }), to: folder, name: "MIXED")
        XCTAssertEqual(files.videoPixelSize, CGSize(width: 1200, height: 1600), "smaller than 1920: not enlarged")
        let movie = AVURLAsset(url: files.videoURL)
        let stillTime = try await LivePhotoLibrary.stillImageTime(of: movie)
        XCTAssertEqual(try XCTUnwrap(stillTime), 0.2, accuracy: 0.001)
    }

    func testFirstFrameAsKey() async throws {
        let files = try await LivePhotoWriter.write(input(count: 4, key: 0, fps: 8), to: folder, name: "FIRST")
        let stillTime = try await LivePhotoLibrary.stillImageTime(of: AVURLAsset(url: files.videoURL))
        XCTAssertEqual(try XCTUnwrap(stillTime), 0, accuracy: 0.001)
    }

    func testUnreadableKeyPhotoFailsAndLeavesNoFiles() async {
        var bad = input(count: 3, key: 1, fps: 10)
        bad.still = .data(Data("not an image".utf8))
        do {
            _ = try await LivePhotoWriter.write(bad, to: folder, name: "BAD")
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The key photo could not be read.")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("BAD.HEIC").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("BAD.MOV").path))
    }

    func testStillPropertiesReplaceOnlyTheIdentifier() {
        let original: [CFString: Any] = [
            kCGImagePropertyPixelWidth: 10, kCGImagePropertyPixelHeight: 20,
            kCGImagePropertyMakerAppleDictionary: ["17": "OLD", "8": "kept"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifPixelXDimension: 10]
        ]
        let result = LivePhotoWriter.stillProperties(original, identifier: "NEW", width: 300, height: 200)
        XCTAssertNil(result[kCGImagePropertyPixelWidth])
        let maker = result[kCGImagePropertyMakerAppleDictionary] as? [String: Any]
        XCTAssertEqual(maker?["17"] as? String, "NEW")
        XCTAssertEqual(maker?["8"] as? String, "kept")
        XCTAssertEqual((result[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifPixelXDimension] as? Int, 300)
    }

    // MARK: Plan

    func testFrameRateFollowsTheBurstWithinLimits() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        func dates(_ count: Int, gap: Double) -> [Date?] { (0..<count).map { start.addingTimeInterval(Double($0) * gap) } }
        XCTAssertEqual(LivePhotoPlan.frameRate(captureDates: dates(10, gap: 0.1)), 10)
        XCTAssertEqual(LivePhotoPlan.frameRate(captureDates: dates(10, gap: 0.05)), 20)
        XCTAssertEqual(LivePhotoPlan.frameRate(captureDates: dates(6, gap: 1.0)), 2, "slow bursts play at 2 fps at least")
        XCTAssertEqual(LivePhotoPlan.frameRate(captureDates: dates(4, gap: 0.01)), 30, "at most 30 fps")
        XCTAssertEqual(LivePhotoPlan.frameRate(captureDates: [nil, nil, nil]), 10, "no times: 10 fps")
        // 100 frames at 10 fps would be 10 s: sped up to last 5 s.
        XCTAssertEqual(LivePhotoPlan.frameRate(captureDates: dates(100, gap: 0.1)), 20)
        XCTAssertEqual(LivePhotoPlan.keyFrameSeconds(index: 7, fps: 10), 0.7, accuracy: 1e-9)
    }

    func testEstimate() {
        let estimate = LivePhotoPlan.estimate(sourceBytes: [10_000_000, 12_000_000, -5], frameCount: 2, stillPixels: 12_000_000,
                                              videoSize: CGSize(width: 1920, height: 1440))
        XCTAssertEqual(estimate.before, 22_000_000)
        // 2 × 1920 × 1440 × 0.4 / 8 = 276,480; 12 MP × 0.25 = 3,000,000; + 60,000.
        XCTAssertEqual(estimate.after, 276_480 + 3_000_000 + 60_000)
        XCTAssertEqual(estimate.saved, 22_000_000 - 3_336_480)
        XCTAssertEqual(LivePhotoPlan.videoBitRate(size: CGSize(width: 1920, height: 1440), fps: 10), 11_059_200)
        XCTAssertEqual(LivePhotoPlan.videoSize(upright: CGSize(width: 6000, height: 4000)), CGSize(width: 1920, height: 1280))
        XCTAssertEqual(LivePhotoPlan.videoSize(upright: CGSize(width: 3000, height: 4000)), CGSize(width: 1440, height: 1920))
    }

    func testWording() {
        let estimate = LivePhotoPlan.Estimate(before: 412_000_000, after: 9_000_000)
        XCTAssertEqual(LivePhotoPlan.summary(frameCount: 38, estimate: estimate), "38 photos \u{00B7} 412 MB \u{2192} about 9 MB")
        XCTAssertEqual(LivePhotoPlan.tradeOff(frameCount: 38),
                       "The key photo keeps full quality. The other 37 frames become a short video at lower quality.")
        XCTAssertEqual(LivePhotoPlan.tradeOff(frameCount: 2),
                       "The key photo keeps full quality. The other frame becomes a short video at lower quality.")
        XCTAssertEqual(LivePhotoPlan.keepTitle(frameCount: 38), "Keep the 38 originals")
        XCTAssertEqual(LivePhotoPlan.rejectTitle(frameCount: 38), "Reject the other 37 frames")
        XCTAssertEqual(LivePhotoPlan.rejectTitle(frameCount: 2), "Reject the other frame")
        XCTAssertEqual(LivePhotoPlan.confirmTitle, "Use This Photo")
        XCTAssertEqual(LivePhotoPlan.chooseAnotherTitle, "Choose Another")
        XCTAssertEqual(LivePhotoPlan.makeTitle, "Make Live Photo")
        XCTAssertEqual(LivePhotoPlan.videoFrameNote(video: CGSize(width: 1440, height: 1920), original: CGSize(width: 3024, height: 4032)),
                       "The new key photo comes from the video: 1440 \u{00D7} 1920 instead of 3024 \u{00D7} 4032.")
    }

    func testLivePhotoCannotBeMadeUntilTheKeyPhotoIsConfirmed() {
        var choice = LivePhotoPlan.KeyChoice(suggested: 4)
        XCTAssertEqual(choice.selected, 4)
        XCTAssertFalse(choice.isConfirmed, "a suggestion is not a confirmation")
        XCTAssertNil(choice.keyIndex)
        XCTAssertFalse(LivePhotoPlan.canMake(choice: choice, frameCount: 10, busy: false))

        choice.confirm()
        XCTAssertEqual(choice.keyIndex, 4)
        XCTAssertTrue(LivePhotoPlan.canMake(choice: choice, frameCount: 10, busy: false))
        XCTAssertFalse(LivePhotoPlan.canMake(choice: choice, frameCount: 10, busy: true))

        // Choosing another frame takes the confirmation back.
        choice.select(6)
        XCTAssertFalse(choice.isConfirmed)
        XCTAssertNil(choice.keyIndex)
        XCTAssertFalse(LivePhotoPlan.canMake(choice: choice, frameCount: 10, busy: false))
        choice.select(6)
        XCTAssertFalse(choice.isConfirmed, "tapping the same frame again does not confirm it")
        choice.confirm()
        XCTAssertEqual(choice.keyIndex, 6)

        XCTAssertFalse(LivePhotoPlan.canMake(choice: choice, frameCount: 1, busy: false))
        XCTAssertFalse(LivePhotoPlan.canMake(choice: choice, frameCount: LivePhotoPlan.maximumFrames + 1, busy: false))
    }

    func testOriginalsStepKeepsEverythingByDefault() {
        let frames = ["a", "b", "c", "d"].map { CullContentID(rawValue: $0) }
        XCTAssertEqual(LivePhotoPlan.defaultOriginalsChoice, .keepAll)
        XCTAssertEqual(LivePhotoPlan.rejections(frames: frames, key: frames[2], choice: LivePhotoPlan.defaultOriginalsChoice), [:])
        let rejected = LivePhotoPlan.rejections(frames: frames, key: frames[2], choice: .rejectOthers)
        XCTAssertEqual(Set(rejected.keys), Set([frames[0], frames[1], frames[3]]), "never the key photo's original")
        XCTAssertTrue(rejected.values.allSatisfy { $0 == .reject }, "rejects only, never a delete")
    }

    func testSuggestedKeyIsYourKeepElseTheBestPick() {
        let ids = ["f1", "f2", "f3"].map { CullContentID(rawValue: $0) }
        let burst = CullBurstState(burst: Burst(frameIDs: ids, startTime: 0, cameraKey: "c"), ranks: [:], isReady: true)
        XCTAssertEqual(BurstLivePhotoSheet.suggestedIndex(burst: burst, decisions: [:]), 0, "no picks yet: the best (first) frame")
        XCTAssertEqual(BurstLivePhotoSheet.suggestedIndex(burst: burst, decisions: [ids[2]: .keep]), 2)
        XCTAssertEqual(BurstLivePhotoSheet.suggestedIndex(burst: burst, decisions: [ids[1]: .reject]), 0)
    }

    func testOrientationInverse() {
        XCTAssertEqual(LivePhotoPlan.inverse(.right), .left)
        XCTAssertEqual(LivePhotoPlan.inverse(.left), .right)
        for orientation: CGImagePropertyOrientation in [.up, .down, .upMirrored, .downMirrored, .leftMirrored, .rightMirrored] {
            XCTAssertEqual(LivePhotoPlan.inverse(orientation), orientation)
        }
        // Turning an upright image back and showing it again gives the upright size.
        let upright = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 30, height: 40))
        let stored = upright.oriented(LivePhotoPlan.inverse(.right))
        XCTAssertEqual(stored.extent.size, CGSize(width: 40, height: 30))
        XCTAssertEqual(stored.oriented(.right).extent.size, CGSize(width: 30, height: 40))
    }

    func testFillCoversTheTarget() {
        let image = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 1440, height: 1080))
        let filled = LivePhotoLibrary.fill(image, into: CGRect(x: 0, y: 0, width: 4032, height: 3024))
        XCTAssertEqual(filled.extent, CGRect(x: 0, y: 0, width: 4032, height: 3024))
    }
}
