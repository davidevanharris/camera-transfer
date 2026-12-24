import XCTest
import CoreGraphics
@testable import CameraTransfer

/// Peak memory and live thread count while a long burst of large photos goes through `CullPipeline` with
/// the real analyser. Heavy (several minutes, about 1 GB of temporary JPEGs), so it runs only when asked:
/// `TEST_RUNNER_CULL_BURST_MEASURE=1 xcodebuild test ... -only-testing:CameraTransferTests/AnalysisBurstMeasureTests`.
/// CULL_BURST_COUNT sets the number of photos (default 200), CULL_BURST_EDGE their long edge (default 5472,
/// a 20-megapixel 3:2 frame is 5472 × 3648; these are 4:3). Prints one "CULLBURST" line with the numbers.
final class AnalysisBurstMeasureTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        try XCTSkipUnless(environment["CULL_BURST_MEASURE"] == "1", "Set CULL_BURST_MEASURE=1 to measure a long burst")
    }

    func testLongBurstThroughPipeline() async throws {
        let count = Int(environment["CULL_BURST_COUNT"] ?? "") ?? 200
        let edge = Int(environment["CULL_BURST_EDGE"] ?? "") ?? 5472
        let folder = try MemoryStressPhotos.folder(count: count, longEdge: edge)
        let files = FileCullSource(folder: folder, metadataCache: CullMetadataCache(directory: folder.appendingPathComponent(".meta")))
        defer { files.close() }
        let source = CountingSource(files)
        let items = try await source.loadItems { _ in }
        let analyzer = CountingAnalyzer(VisionFrameAnalyzer())
        source.watch(analyzer)
        let cacheFolder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: cacheFolder) }
        let pipeline = CullPipeline(source: source, analyzer: analyzer, cache: CullAnalysisCache(directory: cacheFolder), config: CullConfig())
        AnalysisGate.shared.resetPeak()
        let sampler = ProcessSampler()
        let baseline = sampler.start()
        let started = Date()
        let analysed = Counter()
        await pipeline.run(items: items) { batch in analysed.add(batch.analyses.count) }
        let peak = sampler.stop()
        print(String(format: "CULLBURST photos=%d edge=%d analysed=%d baselineMB=%.0f peakMB=%.0f baselineThreads=%d peakThreads=%d "
                     + "peakAnalysing=%d peakImagesHeld=%d gatePeak=%d seconds=%.1f",
                     items.count, edge, analysed.value, baseline.footprint, peak.footprint, baseline.threads, peak.threads,
                     analyzer.peak, source.peakHeld(analyzer), AnalysisGate.shared.peakInUse, Date().timeIntervalSince(started)))
        XCTAssertEqual(analysed.value, items.count)
        XCTAssertLessThanOrEqual(analyzer.peak, CullPipeline.maxConcurrency)
    }
}

/// Footprint (MB) and live threads, sampled every 10 ms on a thread of its own; keeps the peaks.
final class ProcessSampler: @unchecked Sendable {
    struct Sample { var footprint: Double; var threads: Int }
    private let lock = NSLock()
    private var peak = Sample(footprint: 0, threads: 0)
    private var running = false

    func start() -> Sample {
        let now = ProcessSampler.sample()
        lock.lock(); running = true; peak = now; lock.unlock()
        Thread { [self] in
            while isRunning {
                let s = ProcessSampler.sample()
                lock.lock(); peak.footprint = max(peak.footprint, s.footprint); peak.threads = max(peak.threads, s.threads); lock.unlock()
                Thread.sleep(forTimeInterval: 0.01)
            }
        }.start()
        return now
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    func stop() -> Sample {
        let last = ProcessSampler.sample()
        lock.lock(); running = false
        peak.footprint = max(peak.footprint, last.footprint); peak.threads = max(peak.threads, last.threads)
        let result = peak
        lock.unlock()
        return result
    }

    static func sample() -> Sample { Sample(footprint: FootprintSampler.footprintMB(), threads: threadCount()) }

    static func threadCount() -> Int {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return 0 }
        for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
        return Int(count)
    }
}

/// The analyser, counting how many frames it analyses at once.
final class CountingAnalyzer: FrameAnalyzing, @unchecked Sendable {
    private let inner: FrameAnalyzing
    private let lock = NSLock()
    private var now = 0
    private var high = 0
    private(set) var finished = 0
    init(_ inner: FrameAnalyzing) { self.inner = inner }
    var peak: Int { lock.lock(); defer { lock.unlock() }; return high }
    var done: Int { lock.lock(); defer { lock.unlock() }; return finished }

    func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
        lock.lock(); now += 1; high = max(high, now); lock.unlock()
        defer { lock.lock(); now -= 1; finished += 1; lock.unlock() }
        return try inner.analyze(image, config: config)
    }
}

/// A source that counts decodes for analysis, so decoded images held (decoded, not yet analysed) can be read.
final class CountingSource: CullSource, @unchecked Sendable {
    private let inner: CullSource
    private let lock = NSLock()
    private var decoded = 0
    private var highHeld = 0
    private weak var analyzer: CountingAnalyzer?
    init(_ inner: CullSource) { self.inner = inner }
    var kind: CullSourceKind { inner.kind }
    var title: String { inner.title }
    var canDelete: Bool { false }
    func loadItems(progress: @escaping @Sendable (Int) -> Void) async throws -> [CullItem] { try await inner.loadItems(progress: progress) }
    func delete(_ items: [CullItem]) async -> CullDeleteOutcome { CullDeleteOutcome() }
    func close() { inner.close() }

    func image(for item: CullItem, maxPixelSize: Int, purpose: CullImagePurpose) async throws -> CullLoadedImage {
        let image = try await inner.image(for: item, maxPixelSize: maxPixelSize, purpose: purpose)
        countDecode()
        return image
    }

    private func countDecode() {
        lock.lock(); decoded += 1; let held = decoded - (analyzer?.done ?? 0); highHeld = max(highHeld, held); lock.unlock()
    }

    func peakHeld(_ analyzer: CountingAnalyzer) -> Int { lock.lock(); defer { lock.unlock() }; return highHeld }
    func watch(_ analyzer: CountingAnalyzer) { lock.lock(); self.analyzer = analyzer; lock.unlock() }
}
