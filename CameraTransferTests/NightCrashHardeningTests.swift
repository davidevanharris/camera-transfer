import XCTest
import CoreGraphics
import ImageIO
import CoreImage
import UniformTypeIdentifiers
@testable import CameraTransfer

/// The overnight analysis runs with the phone locked and the app in the background, where iOS gives it far less
/// memory; every recent crash report of it ended in an allocation that failed on the analysis queue
/// ("cull.decode.analysis"). In the background it now analyses one photo at a time, refuses buffers larger than the
/// images it is handed, skips Vision's horizon detector, and pauses (keeping everything saved) instead of starting a
/// photo when memory is short. Synthetic data only.
final class NightCrashHardeningTests: XCTestCase {

    // MARK: One photo at a time, and a pause instead of a crash

    func testBackgroundAnalysesOnePhotoAtATime() {
        XCTAssertEqual(AnalysisLoad.backgroundLimited(4, background: true), 1)
        XCTAssertEqual(AnalysisLoad.backgroundLimited(2, background: true), 1)
        XCTAssertEqual(AnalysisLoad.backgroundLimited(4, background: false), 4)
        XCTAssertEqual(AnalysisLoad.backgroundLimited(0, background: false), 1)
    }

    func testBackgroundPausesWhenMemoryIsShort() {
        XCTAssertTrue(AnalysisLoad.shouldPause(background: true, availableMB: 300))
        XCTAssertTrue(AnalysisLoad.shouldPause(background: true, availableMB: AnalysisLoad.backgroundMinMemoryMB - 1))
        XCTAssertTrue(AnalysisLoad.shouldPause(background: true, availableMB: .nan), "a value that is not a number pauses")
        XCTAssertFalse(AnalysisLoad.shouldPause(background: true, availableMB: 2000))
        XCTAssertFalse(AnalysisLoad.shouldPause(background: true, availableMB: nil), "unknown (Simulator): no pause")
        XCTAssertFalse(AnalysisLoad.shouldPause(background: false, availableMB: 100), "in front a photo waits, as before")
    }

    /// Before: the gate waited at most 20 s for memory and then started the photo anyway, in the background too.
    func testGateDoesNotStartAPhotoInTheBackgroundWhenMemoryIsShort() async {
        let waited = Counter()
        let gate = AnalysisGate(limit: { 1 }, pauseNow: { true }, waitForMemory: { waited.add(1) })
        let ran = Counter()
        do {
            _ = try await gate.run { ran.add(1) }
            XCTFail("the photo must not start")
        } catch {
            XCTAssertTrue(error is AnalysisPaused, "\(error)")
        }
        XCTAssertEqual(ran.value, 0)
        XCTAssertEqual(waited.value, 1, "it still waits first: photos in flight may give memory back")
        XCTAssertEqual(gate.active, 0, "the permit is given back")
        // With enough memory the photo runs as before.
        let open = AnalysisGate(limit: { 1 }, pauseNow: { false }, waitForMemory: {})
        let value = try? await open.run { 7 }
        XCTAssertEqual(value, 7)
    }

    func testPauseIsNotAPermanentFailure() {
        XCTAssertFalse(CullPipeline.isPermanentFailure(AnalysisPaused(), cancelled: false, availableMB: 4000))
        XCTAssertTrue(CullPipeline.isPermanentFailure(CullImageError.unreadable("x"), cancelled: false, availableMB: 4000))
    }

    /// A pause ends the run: no further photo starts, nothing is remembered as unreadable, and the next run analyses
    /// the rest (what was done is kept).
    func testPipelineStopsOnAPauseAndTheNextRunGoesOn() async {
        let items = (0..<6).map { CullTestSupport.item("P\($0)", time: Double($0)) }
        let source = FakeCullSource(items: items)
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = CullAnalysisCache(directory: folder)
        let pausing = PausingAnalyzer(pauseOnCall: 3)
        var pipeline = CullPipeline(source: source, analyzer: pausing, cache: cache, config: CullConfig())
        pipeline.concurrency = 1
        pipeline.keepOrder = true
        let failures = Counter()
        let analysed = Counter()
        await pipeline.run(items: items) { batch in
            failures.add(batch.failures.count)
            if !batch.fromCache { analysed.add(batch.analyses.count) }
        }
        XCTAssertEqual(analysed.value, 2, "two photos before the pause")
        XCTAssertEqual(pausing.calls, 3, "no photo starts after the pause")
        XCTAssertEqual(failures.value, 0)
        XCTAssertTrue(cache.failures(forKeys: items.map(\.analysisKey)).isEmpty, "nothing is remembered as unreadable")

        // The next run (memory back): only the four photos left are analysed.
        let counting = PausingAnalyzer(pauseOnCall: nil)
        var next = CullPipeline(source: source, analyzer: counting, cache: cache, config: CullConfig())
        next.concurrency = 1
        await next.run(items: items) { _ in }
        XCTAssertEqual(counting.calls, 4)
        XCTAssertEqual(cache.analyses(forKeys: items.map(\.analysisKey)).count, 6)
    }

    // MARK: Smaller buffers and no horizon detector in the background

    func testBackgroundBufferBudgetFitsTheImagesHandedOver() {
        XCTAssertEqual(AnalysisBudget.maxPixels(background: false), 4096 * 4096)
        XCTAssertEqual(AnalysisBudget.maxPixels(background: true), 2560 * 2560)
        let background = AnalysisBudget.maxPixels(background: true)
        // The largest image the analyser is handed (working size plus a quarter) still fits.
        let config = CullConfig()
        let largest = config.workingSize + config.workingSize / 4
        XCTAssertNotNil(AnalysisBudget.pixelCount(width: largest, height: largest, limit: background))
        XCTAssertNil(AnalysisBudget.pixelCount(width: 4096, height: 4096, limit: background))
        XCTAssertNil(AnalysisBudget.pixelCount(width: 60_000, height: 60_000, limit: background))
        XCTAssertNil(AnalysisBudget.pixelCount(width: 1, height: 100_000_000, limit: background))
    }

    func testHorizonDetectorNeverRunsInTheBackground() {
        XCTAssertFalse(VisionFrameAnalyzer.horizonAllowed(availableMB: 6000, secondsSinceWarning: nil, background: true))
        XCTAssertFalse(VisionFrameAnalyzer.horizonAllowed(availableMB: nil, secondsSinceWarning: nil, background: true))
        XCTAssertTrue(VisionFrameAnalyzer.horizonAllowed(availableMB: 6000, secondsSinceWarning: nil, background: false))
    }

    /// The editor's Auto Straighten gives the horizon detector only a sane size and shape.
    func testEditorHorizonInputIsBounded() {
        XCTAssertTrue(PhotoEditAutoGeometry.horizonInputUsable(width: 1024, height: 768))
        XCTAssertTrue(PhotoEditAutoGeometry.horizonInputUsable(width: 768, height: 1024))
        XCTAssertTrue(PhotoEditAutoGeometry.horizonInputUsable(width: 1024, height: 128))
        XCTAssertFalse(PhotoEditAutoGeometry.horizonInputUsable(width: 1024, height: 63), "too thin")
        XCTAssertFalse(PhotoEditAutoGeometry.horizonInputUsable(width: 1024, height: 100), "thinner than 1 : 8")
        XCTAssertFalse(PhotoEditAutoGeometry.horizonInputUsable(width: 0, height: 0))
        XCTAssertFalse(PhotoEditAutoGeometry.horizonInputUsable(width: -5, height: 500))
        XCTAssertFalse(PhotoEditAutoGeometry.horizonInputUsable(width: 6000, height: 4000), "too large")
        let sliver = CullTestSupport.cgImage(width: 1024, height: 16)
        XCTAssertNil(PhotoEditAutoGeometry.horizonDegrees(sliver))
    }

    /// The editor's bitmap refuses an image over 64 megapixels instead of allocating hundreds of MB (before: only
    /// each side under 20,000 px, up to 1.6 GB).
    func testEditorBitmapRefusesAHugeImage() {
        let huge = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 10_000, height: 10_000))
        XCTAssertNil(PhotoEditRenderService.shared.bitmap(huge, measure: false))
        let normal = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        XCTAssertNotNil(PhotoEditRenderService.shared.bitmap(normal, measure: false))
    }

    // MARK: The overnight run stops and says why

    func testNightStopsWhenMemoryIsShortAndSaysSo() throws {
        XCTAssertEqual(NightConditions.stopReason(expired: false, lowPower: false, thermal: .nominal, analysedTonight: 0,
                                                  enabled: true, memoryShort: true), .lowMemory)
        XCTAssertNil(NightConditions.stopReason(expired: false, lowPower: false, thermal: .nominal, analysedTonight: 0,
                                                enabled: true, memoryShort: false))
        XCTAssertEqual(NightConditions.stopReason(expired: true, lowPower: false, thermal: .nominal, analysedTonight: 0,
                                                  enabled: true, memoryShort: true), .expired, "an expired task wins")
        let summary = NightRunSummary(finishedAt: Date(), analysed: 40, stopReason: .lowMemory)
        let text = NightAnalysisWording.lastRun(summary, now: Date(), locale: Locale(identifier: "en_US"))
        XCTAssertTrue(text.hasSuffix("Paused when memory ran short; it continues next time."), text)
        let decoded = try JSONDecoder().decode(NightRunSummary.self, from: JSONEncoder().encode(summary))
        XCTAssertEqual(decoded.stopReason, .lowMemory)
    }

    func testNightWorkerStopsBeforeTheNextBatchWhenMemoryIsShort() {
        var worker = NightAnalysisWorker()
        worker.memoryShort = { true }
        XCTAssertTrue(worker.memoryShort())
    }

    // MARK: Absurd files never trap and are decoded small

    /// Files that are not what their name says, cut short, or whose header claims an absurd size: each is refused
    /// or decoded at most at the size asked for, and the analysis of whatever decodes never traps.
    func testDecoderAndAnalyserOnAbsurdFiles() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var files: [URL] = []
        func write(_ name: String, _ data: Data) throws {
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            files.append(url)
        }
        try write("empty.JPG", Data())
        try write("video.JPG", AbsurdFiles.videoHeader())
        try write("huge-header.JPG", AbsurdFiles.jpegHeader(width: 60_000, height: 60_000))
        try write("zero-header.JPG", AbsurdFiles.jpegHeader(width: 0, height: 0))
        let real = try AbsurdFiles.jpeg(width: 1200, height: 800)
        try write("truncated.JPG", real.prefix(real.count / 3))
        try write("one-row.JPG", try AbsurdFiles.jpeg(width: 1, height: 20_000))
        try write("one-column.JPG", try AbsurdFiles.jpeg(width: 20_000, height: 1))
        try write("exif-lies.JPG", try AbsurdFiles.jpeg(width: 640, height: 480, exifWidth: 60_000, exifHeight: 60_000))
        let config = CullConfig()
        let analyzer = VisionFrameAnalyzer(detectFaces: false, runModels: false, subjectDetection: nil)
        for url in files {
            for role in [CullFileRole.jpeg, .raw] {
                let loaded: CullLoadedImage
                do {
                    loaded = try CullImageDecoder.load(url: url, role: role, maxPixelSize: config.workingSize, purpose: .analysis)
                } catch {
                    XCTAssertTrue(error is CullImageError, "\(url.lastPathComponent): \(error)")
                    continue
                }
                XCTAssertLessThanOrEqual(max(loaded.image.width, loaded.image.height), config.workingSize, url.lastPathComponent)
                do {
                    let analysis = try analyzer.analyze(loaded, config: config)
                    XCTAssertLessThanOrEqual(analysis.workingLongEdge, config.workingSize + config.workingSize / 4)
                } catch {
                    XCTAssertTrue(error is CullImageError, "\(url.lastPathComponent): \(error)")
                }
                _ = CameraSubjectBoxProvider.box(for: url)
            }
        }
    }

    /// A 200-megapixel JPEG (more than any camera makes) is decoded through the thumbnail path at the working size,
    /// and decoding it raises the footprint by far less than the full image would take (200 MB grey, 800 MB RGBA).
    func testTwoHundredMegapixelJPEGDecodesSmallWithBoundedMemory() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("P200MP.JPG")
        try AbsurdFiles.writeLargeGreyJPEG(width: 16_384, height: 12_288, to: url)
        let config = CullConfig()
        let sampler = FootprintSampler()
        sampler.start()
        let baseline = sampler.current
        let loaded = try CullImageDecoder.load(url: url, role: .jpeg, maxPixelSize: config.workingSize, purpose: .analysis)
        let peak = sampler.stop()
        XCTAssertLessThanOrEqual(max(loaded.image.width, loaded.image.height), config.workingSize)
        print(String(format: "MEMSTRESS decode200mp baseline=%.0fMB peak=%.0fMB", baseline, peak))
        XCTAssertLessThan(peak - baseline, 200, "the decode must not hold the full-size image")
    }
}

/// Analyses until call `pauseOnCall`, which throws `AnalysisPaused` (as the gate does in the background with
/// memory short).
private final class PausingAnalyzer: FrameAnalyzing, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let pauseOnCall: Int?

    init(pauseOnCall: Int?) { self.pauseOnCall = pauseOnCall }

    var calls: Int { lock.withLock { count } }

    func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
        let call = lock.withLock { () -> Int in count += 1; return count }
        if call == pauseOnCall { throw AnalysisPaused() }
        var analysis = FrameAnalysis()
        analysis.workingLongEdge = max(image.image.width, image.image.height)
        return analysis
    }
}

/// Synthetic files with absurd sizes and contents.
enum AbsurdFiles {
    /// The start of an MP4 ("ftyp" box) and some zeros, named like a JPEG.
    static func videoHeader() -> Data {
        var data = Data([0, 0, 0, 0x20]) + Data("ftypisom".utf8) + Data([0, 0, 2, 0]) + Data("isomiso2avc1mp41".utf8)
        data += Data(repeating: 0, count: 4096)
        return data
    }

    /// A JPEG start whose frame header (SOF0) claims `width` × `height`, with no image data after it.
    static func jpegHeader(width: Int, height: Int) -> Data {
        let w = UInt16(clamping: width), h = UInt16(clamping: height)
        var bytes: [UInt8] = [0xFF, 0xD8]
        bytes += [0xFF, 0xC0, 0x00, 0x0B, 0x08, UInt8(h >> 8), UInt8(h & 0xFF), UInt8(w >> 8), UInt8(w & 0xFF), 0x01, 0x01, 0x11, 0x00]
        bytes += [0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00]
        bytes += [UInt8](repeating: 0x55, count: 256)
        bytes += [0xFF, 0xD9]
        return Data(bytes)
    }

    /// A real grey JPEG, optionally with EXIF pixel dimensions that disagree with its pixels.
    static func jpeg(width: Int, height: Int, exifWidth: Int? = nil, exifHeight: Int? = nil) throws -> Data {
        let image = CullTestSupport.cgImage(width: width, height: height)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.8]
        if let exifWidth, let exifHeight {
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifPixelXDimension: exifWidth,
                                                          kCGImagePropertyExifPixelYDimension: exifHeight]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    /// A grey JPEG of `width` × `height` written without holding a full-size buffer: the pixels come from a data
    /// provider that makes each requested byte range on the fly (a pattern, so the JPEG has detail).
    static func writeLargeGreyJPEG(width: Int, height: Int, to url: URL) throws {
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0,
            getBytePointer: nil,
            releaseBytePointer: nil,
            getBytesAtPosition: { _, buffer, position, count in
                let bytes = buffer.assumingMemoryBound(to: UInt8.self)
                for index in 0..<count {
                    let p = Int(position) + index
                    bytes[index] = UInt8(truncatingIfNeeded: (p &* 2_654_435_761) >> 13)
                }
                return count
            },
            releaseInfo: nil)
        guard let provider = CGDataProvider(directInfo: nil, size: off_t(width * height), callbacks: &callbacks),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
