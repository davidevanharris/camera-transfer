import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import CameraTransfer

/// Peak memory of photo analysis on large photos. Heavy (minutes, gigabytes of temporary files), so it
/// runs only when asked: set MEMORY_STRESS=1 in the test runner's environment
/// (`TEST_RUNNER_MEMORY_STRESS=1 xcodebuild test ... -only-testing:CameraTransferTests/MemoryStressTests`).
/// MEMORY_STRESS_COUNT sets how many photos (default 200); MEMORY_STRESS_EDGE their long edge (default 8000).
/// Each test prints a line starting "MEMSTRESS" with the peak footprint.
final class MemoryStressTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var count: Int { Int(environment["MEMORY_STRESS_COUNT"] ?? "") ?? 200 }
    private var edge: Int { Int(environment["MEMORY_STRESS_EDGE"] ?? "") ?? 8000 }

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["MEMORY_STRESS"] == "1", "Set MEMORY_STRESS=1 to run the memory stress tests")
    }

    /// The main analysis alone over large JPEGs.
    func testPipelineOnLargePhotos() async throws {
        let folder = try MemoryStressPhotos.folder(count: count, longEdge: edge)
        let source = FileCullSource(folder: folder, metadataCache: CullMetadataCache(directory: folder.appendingPathComponent(".meta")))
        defer { source.close() }
        let items = try await source.loadItems { _ in }
        let sampler = FootprintSampler()
        sampler.start()
        let baseline = sampler.current
        let cacheFolder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: cacheFolder) }
        let pipeline = CullPipeline(source: source, analyzer: VisionFrameAnalyzer(), cache: CullAnalysisCache(directory: cacheFolder),
                                    config: CullConfig())
        let started = Date()
        let analysed = Counter()
        await pipeline.run(items: items) { batch in analysed.add(batch.analyses.count) }
        let peak = sampler.stop()
        print(String(format: "MEMSTRESS pipeline photos=%d edge=%d analyzed=%d baseline=%.0fMB peak=%.0fMB seconds=%.1f",
                     items.count, edge, analysed.value, baseline, peak, Date().timeIntervalSince(started)))
        XCTAssertEqual(analysed.value, items.count)
    }

    /// The overnight path: the analysis as the night worker runs it (two at once asked for, batches of 16) with the
    /// app in the background, where the limits of the background apply. Prints "MEMSTRESS night".
    func testNightPathInTheBackground() async throws {
        let folder = try MemoryStressPhotos.folder(count: count, longEdge: edge)
        let source = FileCullSource(folder: folder, metadataCache: CullMetadataCache(directory: folder.appendingPathComponent(".meta")))
        defer { source.close() }
        let items = try await source.loadItems { _ in }
        BackgroundCompute.set(background: true)
        defer { BackgroundCompute.set(background: false) }
        let cacheFolder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: cacheFolder) }
        let cache = CullAnalysisCache(directory: cacheFolder)
        let sampler = FootprintSampler()
        sampler.start()
        let baseline = sampler.current
        let started = Date()
        let analysed = Counter()
        AnalysisGate.shared.resetPeak()
        for range in CullIncremental.batches(count: items.count, size: NightPlanner.batchSize) {
            var pipeline = CullPipeline(source: source, analyzer: VisionFrameAnalyzer(), cache: cache, config: CullConfig())
            pipeline.concurrency = 2
            pipeline.keepOrder = true
            await pipeline.run(items: Array(items[range])) { batch in if !batch.fromCache { analysed.add(batch.analyses.count) } }
        }
        let peak = sampler.stop()
        print(String(format: "MEMSTRESS night photos=%d edge=%d analyzed=%d atOnce=%d baseline=%.0fMB peak=%.0fMB seconds=%.1f",
                     items.count, edge, analysed.value, AnalysisGate.shared.peakInUse, baseline, peak, Date().timeIntervalSince(started)))
        XCTAssertEqual(analysed.value, items.count)
        XCTAssertEqual(AnalysisGate.shared.peakInUse, 1, "one photo at a time in the background")
    }

    /// The main analysis, the people check and the gaze refresh at once over the same photos (as when the
    /// Cull tab analyses while Best Photos refreshes faces and the Wildlife log checks for people).
    func testOverlappingJobsOnLargePhotos() async throws {
        let folder = try MemoryStressPhotos.folder(count: count, longEdge: edge)
        let source = FileCullSource(folder: folder, metadataCache: CullMetadataCache(directory: folder.appendingPathComponent(".meta")))
        defer { source.close() }
        let items = try await source.loadItems { _ in }
        let sampler = FootprintSampler()
        sampler.start()
        let baseline = sampler.current
        let cacheFolder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: cacheFolder) }
        let started = Date()
        let entries = items.map { (item: $0, analysis: FrameAnalysis()) }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                let pipeline = CullPipeline(source: source, analyzer: VisionFrameAnalyzer(),
                                            cache: CullAnalysisCache(directory: cacheFolder.appendingPathComponent("a")), config: CullConfig())
                await pipeline.run(items: items) { _ in }
            }
            group.addTask {
                let pipeline = CullPipeline(source: source, analyzer: VisionFrameAnalyzer(),
                                            cache: CullAnalysisCache(directory: cacheFolder.appendingPathComponent("b")), config: CullConfig())
                await pipeline.run(items: items.reversed()) { _ in }
            }
            group.addTask {
                await GazeRefresher(source: source, cache: CullAnalysisCache(directory: cacheFolder.appendingPathComponent("g")))
                    .run(entries) { _, _ in }
            }
            group.addTask {
                await HumanRefresher(source: source, cache: CullAnalysisCache(directory: cacheFolder.appendingPathComponent("h")))
                    .run(entries) { _, _ in }
            }
        }
        let peak = sampler.stop()
        print(String(format: "MEMSTRESS overlap photos=%d edge=%d baseline=%.0fMB peak=%.0fMB seconds=%.1f",
                     items.count, edge, baseline, peak, Date().timeIntervalSince(started)))
    }

    /// A whole Cull session over the photos (the review's model, as the app runs it), then the app leaves the
    /// screen: the peak while analysing, and what is still held a moment after leaving (what iOS weighs when it
    /// picks an app to end). Prints "MEMSTRESS session".
    @MainActor
    func testSessionThenLeavingTheScreen() async throws {
        let folder = try MemoryStressPhotos.folder(count: count, longEdge: edge)
        let source = FileCullSource(folder: folder, metadataCache: CullMetadataCache(directory: folder.appendingPathComponent(".meta")))
        let state = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: state) }
        let cache = CullAnalysisCache(directory: state)
        let defaults = UserDefaults(suiteName: "memstress-\(UUID().uuidString)")!
        let center = NotificationCenter()
        let model = CullSessionModel(analyzer: VisionFrameAnalyzer(), cache: cache,
                                     decisionStore: CullDecisionStore(directory: state),
                                     burstEditStore: CullBurstEditStore(directory: state),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: state),
                                     lifecycle: center)
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        model.skipCameraChooser = true
        model.windDown = AnalysisWindDown(grace: BackgroundGracePeriod(begin: { _, _ in .invalid }, end: { _ in }))
        var background = false
        model.appInBackground = { background }
        let sampler = FootprintSampler()
        sampler.start()
        let baseline = sampler.current
        let started = Date()
        model.start(source)
        await model.untilWorkEnds()
        let peak = sampler.stop()
        let afterRun = FootprintSampler.footprintMB()
        // Leaving: the session's own release, and every registered image cache (as UIKit's notification does).
        background = true
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        ImageCacheRegistry.shared.releaseAll()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let afterLeaving = FootprintSampler.footprintMB()
        print(String(format: "MEMSTRESS session photos=%d edge=%d analyzed=%d baseline=%.0fMB peak=%.0fMB afterRun=%.0fMB afterLeaving=%.0fMB analysesInMemory=%@ seconds=%.1f",
                     model.items.count, edge, model.analyses.count, baseline, peak, afterRun, afterLeaving,
                     cache.isLoaded ? "yes" : "no", Date().timeIntervalSince(started)))
        XCTAssertEqual(model.analyses.count, model.items.count)
        XCTAssertFalse(cache.isLoaded, "the analyses in memory go when the app leaves with nothing running")
        model.close()
        source.close()
    }

    /// 30 fast swipes in a review: each shows the next photo at full review size and its neighbours reduced,
    /// and the previous loads are cancelled after 80 ms (the photo was swiped past).
    @MainActor
    func testFastSwipes() async throws {
        let folder = try MemoryStressPhotos.folder(count: 40, longEdge: edge)
        let source = FileCullSource(folder: folder, metadataCache: CullMetadataCache(directory: folder.appendingPathComponent(".meta")))
        defer { source.close() }
        let items = try await source.loadItems { _ in }
        let cache = CullImageCache()
        let sampler = FootprintSampler()
        sampler.start()
        let baseline = sampler.current
        let started = Date()
        var loads: [Task<Void, Never>] = []
        for index in 0..<30 {
            let item = items[index]
            let next = items[index + 1]
            let previous = items[max(0, index - 1)]
            loads.forEach { $0.cancel() }
            loads = [
                Task { _ = await cache.display(for: item, source: source) },
                Task { _ = await cache.reducedImage(for: next, source: source) },
                Task { _ = await cache.reducedImage(for: previous, source: source) }
            ]
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        for load in loads { await load.value }
        let peak = sampler.stop()
        print(String(format: "MEMSTRESS swipes=30 edge=%d baseline=%.0fMB peak=%.0fMB seconds=%.1f",
                     edge, baseline, peak, Date().timeIntervalSince(started)))
        cache.removeAll()
    }

    /// Every analysis field of photos at different sharpness, printed as "MEMDUMP" lines, to compare builds
    /// (the same lines before and after a change mean the same rankings).
    func testAnalysisDump() async throws {
        let folder = try MemoryStressPhotos.blurSeries(longEdge: 3000)
        let source = FileCullSource(folder: folder, metadataCache: CullMetadataCache(directory: folder.appendingPathComponent(".meta")))
        defer { source.close() }
        let items = try await source.loadItems { _ in }.sorted { $0.name < $1.name }
        let config = CullConfig()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for item in items {
            let loaded = try await source.image(for: item, maxPixelSize: config.workingSize, purpose: .analysis)
            var analysis = try VisionFrameAnalyzer().analyze(loaded, config: config)
            analysis.assessorMillis = nil
            let json = String(data: try encoder.encode(analysis), encoding: .utf8) ?? ""
            print("MEMDUMP \(item.name) \(json)")
        }
    }

    /// Bytes one photo's analysis allocates at its peak, measured one photo at a time.
    func testOnePhotoPeak() async throws {
        let folder = try MemoryStressPhotos.folder(count: 4, longEdge: edge)
        let source = FileCullSource(folder: folder, metadataCache: CullMetadataCache(directory: folder.appendingPathComponent(".meta")))
        defer { source.close() }
        let items = try await source.loadItems { _ in }
        let config = CullConfig()
        // Warm up models first so their one-time load is not counted.
        let first = try await source.image(for: items[0], maxPixelSize: config.workingSize, purpose: .analysis)
        _ = try VisionFrameAnalyzer().analyze(first, config: config)
        for item in items {
            let sampler = FootprintSampler()
            sampler.start()
            let baseline = sampler.current
            let loaded = try await source.image(for: item, maxPixelSize: config.workingSize, purpose: .analysis)
            let afterDecode = FootprintSampler.footprintMB()
            _ = try VisionFrameAnalyzer().analyze(loaded, config: config)
            let peak = sampler.stop()
            print(String(format: "MEMSTRESS one image=%dx%d baseline=%.0fMB afterDecode=%.0fMB peak=%.0fMB",
                         loaded.image.width, loaded.image.height, baseline, afterDecode, peak))
        }
    }
}

/// Synthetic large photos: a few distinct ones encoded once (noise, gradients and a few shapes, so the
/// subject mask and focus measures have something to find), cloned under many names. Kept between runs.
enum MemoryStressPhotos {
    static func folder(count: Int, longEdge: Int) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MemoryStress-\(longEdge)", isDirectory: true)
        let dcim = root.appendingPathComponent("DCIM/100TEST", isDirectory: true)
        try FileManager.default.createDirectory(at: dcim, withIntermediateDirectories: true)
        let distinct = 3
        var masters: [URL] = []
        for index in 0..<distinct {
            let url = root.appendingPathComponent("master\(index).jpg")
            if !FileManager.default.fileExists(atPath: url.path) {
                try write(seed: index, longEdge: longEdge, to: url)
            }
            masters.append(url)
        }
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: dcim.path)) ?? []
        for name in existing { try? FileManager.default.removeItem(at: dcim.appendingPathComponent(name)) }
        for index in 0..<count {
            let target = dcim.appendingPathComponent(String(format: "P%05d.JPG", index))
            try FileManager.default.copyItem(at: masters[index % distinct], to: target)
        }
        return root
    }

    /// The same scene at eight levels of blur (drawn small and scaled up), plus a tilted horizon.
    static func blurSeries(longEdge: Int) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MemoryStressBlur-\(longEdge)", isDirectory: true)
        let dcim = root.appendingPathComponent("DCIM/100TEST", isDirectory: true)
        try FileManager.default.createDirectory(at: dcim, withIntermediateDirectories: true)
        let master = root.appendingPathComponent("master.jpg")
        if !FileManager.default.fileExists(atPath: master.path) { try write(seed: 3, longEdge: longEdge, to: master) }
        guard let source = CGImageSourceCreateWithURL(master as CFURL, nil),
              let sharp = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadUnknown) }
        for level in 0..<8 {
            let url = dcim.appendingPathComponent(String(format: "B%02d.JPG", level))
            if FileManager.default.fileExists(atPath: url.path) { continue }
            let factor = 1 << level  // 1, 2, 4 ... 128 times smaller, then scaled back up
            let smallWidth = max(8, sharp.width / factor), smallHeight = max(8, sharp.height / factor)
            let space = CGColorSpaceCreateDeviceRGB()
            guard let small = CGContext(data: nil, width: smallWidth, height: smallHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                  let big = CGContext(data: nil, width: sharp.width, height: sharp.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
            small.interpolationQuality = .high
            small.draw(sharp, in: CGRect(x: 0, y: 0, width: smallWidth, height: smallHeight))
            guard let reduced = small.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            big.interpolationQuality = .high
            // A dark band across the lower part, tilted a little more at each level: a horizon.
            big.draw(reduced, in: CGRect(x: 0, y: 0, width: sharp.width, height: sharp.height))
            big.setFillColor(CGColor(gray: 0.1, alpha: 0.6))
            big.rotate(by: CGFloat(level) * 0.01)
            big.fill(CGRect(x: -sharp.width, y: 0, width: sharp.width * 3, height: sharp.height / 4))
            guard let image = big.makeImage(),
                  let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        }
        return root
    }

    static func write(seed: Int, longEdge: Int, to url: URL) throws {
        let width = longEdge, height = longEdge * 3 / 4
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        let phase = Double(seed) / 6
        let colors = [CGColor(red: phase, green: 0.5, blue: 1 - phase, alpha: 1), CGColor(red: 1 - phase, green: 0.3, blue: phase, alpha: 1)]
        if let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        }
        // A subject: a large dark ellipse with an eye-like spot and fine stripes.
        context.setFillColor(CGColor(red: 0.15, green: 0.1, blue: 0.05, alpha: 1))
        context.fillEllipse(in: CGRect(x: width / 3, y: height / 4, width: width / 3, height: height / 2))
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        for stripe in stride(from: width / 3, to: 2 * width / 3, by: 24) {
            context.fill(CGRect(x: stripe, y: height / 4, width: 4, height: height / 2))
        }
        context.setFillColor(CGColor(gray: 0.02, alpha: 1))
        context.fillEllipse(in: CGRect(x: width / 2, y: height / 2, width: width / 40, height: width / 40))
        // Noise: a random tile drawn over the whole frame (the JPEG then has real detail to decode).
        if let tile = noiseTile(side: 1024, seed: seed) {
            context.setAlpha(0.35)
            context.draw(tile, in: CGRect(x: 0, y: 0, width: 1024, height: 1024), byTiling: true)
            context.setAlpha(1)
        }
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}

/// Random grey pixels, the same for the same seed (so builds can be compared on the same photos).
func noiseTile(side: Int, seed: Int) -> CGImage? {
    var generator = SeededGenerator(seed: UInt64(seed + 1))
    var bytes = [UInt8](repeating: 0, count: side * side)
    var index = 0
    while index < bytes.count {
        var word = generator.next()
        for _ in 0..<8 where index < bytes.count {
            bytes[index] = UInt8(truncatingIfNeeded: word)
            word >>= 8
            index += 1
        }
    }
    guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
    return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Samples this process's physical footprint every 10 ms on its own thread and keeps the peak.
final class FootprintSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var peak: Double = 0
    private var running = false
    private var thread: Thread?

    var current: Double { FootprintSampler.footprintMB() }

    func start() {
        lock.lock(); running = true; peak = FootprintSampler.footprintMB(); lock.unlock()
        let thread = Thread { [weak self] in
            while let self, self.isRunning {
                let now = FootprintSampler.footprintMB()
                self.lock.lock(); self.peak = max(self.peak, now); self.lock.unlock()
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        self.thread = thread
        thread.start()
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    /// Stops sampling and returns the peak in MB.
    func stop() -> Double {
        let last = FootprintSampler.footprintMB()
        lock.lock(); running = false; peak = max(peak, last); let result = peak; lock.unlock()
        return result
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var total = 0
    @discardableResult
    func add(_ n: Int) -> Int { lock.lock(); defer { lock.unlock() }; total += n; return total }
    func raise(to n: Int) { lock.lock(); total = max(total, n); lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return total }
}
