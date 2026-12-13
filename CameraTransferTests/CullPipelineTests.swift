import XCTest
@testable import CameraTransfer

final class CullPipelineTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var analysed: [CullContentID: FrameAnalysis] = [:]
        private(set) var failed: [CullContentID: String] = [:]
        private(set) var batches = 0
        private(set) var lastDone = 0
        private(set) var sawCache = false

        func add(_ batch: CullAnalysisBatch) {
            lock.lock()
            defer { lock.unlock() }
            batches += 1
            lastDone = batch.done
            if batch.fromCache { sawCache = true }
            for (id, analysis) in batch.analyses { analysed[id] = analysis }
            for (id, reason) in batch.failures { failed[id] = reason }
        }
    }

    private func items(_ count: Int) -> [CullItem] {
        (0..<count).map { CullTestSupport.item(String(format: "P%04d", $0), time: 1000 + Double($0) * 0.1) }
    }

    func testAnalysesEveryItemAndCachesResults() async {
        let list = items(30)
        let source = FakeCullSource(items: list, failing: ["P0003"])
        let analyzer = FakeAnalyzer(sharpness: 2)
        let cache = CullAnalysisCache(directory: directory)
        var pipeline = CullPipeline(source: source, analyzer: analyzer, cache: cache, config: CullConfig())
        pipeline.concurrency = 3
        pipeline.batchSize = 4
        let collector = Collector()
        await pipeline.run(items: list) { collector.add($0) }

        XCTAssertEqual(collector.analysed.count, 29)
        XCTAssertEqual(collector.failed.count, 1)
        XCTAssertNotNil(collector.failed[list[3].id])
        XCTAssertEqual(collector.lastDone, 30)
        XCTAssertGreaterThan(collector.batches, 1, "results arrive progressively")
        XCTAssertEqual(analyzer.calls, 29)
        XCTAssertEqual(CullAnalysisCache(directory: directory).count, 29, "flushed to disk")

        // Second run (e.g. re-opening the card): all from the cache, the analyser is not called again.
        let analyzer2 = FakeAnalyzer(sharpness: 5)
        let source2 = FakeCullSource(items: list, failing: ["P0003"])
        let pipeline2 = CullPipeline(source: source2, analyzer: analyzer2, cache: CullAnalysisCache(directory: directory), config: CullConfig())
        let collector2 = Collector()
        await pipeline2.run(items: list) { collector2.add($0) }
        XCTAssertTrue(collector2.sawCache)
        XCTAssertEqual(analyzer2.calls, 0)
        XCTAssertEqual(source2.imageRequests, 1, "only the uncached (failed) item is read again")
        XCTAssertEqual(collector2.analysed[list[0].id]?.subjectSharpness, 2)
    }

    func testCancellationStopsEarlyAndKeepsResults() async {
        let list = items(200)
        let source = FakeCullSource(items: list)
        let analyzer = FakeAnalyzer()
        let cache = CullAnalysisCache(directory: directory)
        var pipeline = CullPipeline(source: source, analyzer: analyzer, cache: cache, config: CullConfig())
        pipeline.concurrency = 2
        pipeline.batchSize = 1
        let collector = Collector()
        let task = Task {
            await pipeline.run(items: list) { batch in
                collector.add(batch)
                if collector.analysed.count >= 10 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
        }
        await task.value
        XCTAssertGreaterThanOrEqual(collector.analysed.count, 10)
        XCTAssertLessThan(analyzer.calls, 200)
        XCTAssertTrue(collector.failed.isEmpty, "cancelled items are not failures")
        XCTAssertEqual(CullAnalysisCache(directory: directory).count, analyzer.calls)
    }

    func testPartitionOrdersRemainingByCaptureTime() {
        let cache = CullAnalysisCache(directory: directory)
        let list = [CullTestSupport.item("C", time: 30), CullTestSupport.item("A", time: 10),
                    CullTestSupport.item("N", time: nil), CullTestSupport.item("B", time: 20)]
        cache.store(FrameAnalysis(), forKey: list[3].analysisKey)
        let (cached, remaining) = CullPipeline.partition(list, cache: cache)
        XCTAssertEqual(cached.map { $0.0 }, [list[3].id])
        XCTAssertEqual(remaining.map(\.name), ["A", "C", "N"])
    }

    /// End to end on pure parts: fake analyses -> grouping -> ranking.
    func testGroupingAndRankingFromAnalyses() {
        let list = items(6) + [CullTestSupport.item("LATE", time: 2000)]
        var analyses: [CullContentID: FrameAnalysis] = [:]
        let sharpness: [Double] = [3, 9, 4, 8.9, 2, 1, 5]
        for (index, item) in list.enumerated() {
            var analysis = FrameAnalysis()
            analysis.subjectSharpness = sharpness[index]
            analysis.meanLuma = 0.4
            analyses[item.id] = analysis
        }
        let bursts = BurstGrouper.group(list.map(BurstFrame.init(item:)), config: CullConfig())
        XCTAssertEqual(bursts.map(\.count), [6, 1])
        let ranks = CullRanker.rank(frameIDs: bursts[0].frameIDs, analyses: analyses, config: CullConfig())
        let best = bursts[0].frameIDs.filter { ranks[$0]?.suggestion == .best }
        XCTAssertEqual(Set(best), [list[1].id, list[3].id])
        XCTAssertEqual(CullRanker.rank(frameIDs: bursts[1].frameIDs, analyses: analyses, config: CullConfig())[list[6].id]?.suggestion, .best)
    }

    func testProbeCIRunsCullTests() {
        XCTFail("CULL-PROBE: temporary failure to confirm the culling tests run in CI")
    }
}
