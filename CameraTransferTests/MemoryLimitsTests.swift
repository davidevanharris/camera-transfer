import XCTest
@testable import CameraTransfer

/// The app-wide limits on heavy image work (out-of-memory crashes of 2026-12-20). Cheap; part of the normal run.
final class MemoryLimitsTests: XCTestCase {
    // MARK: AnalysisGate

    /// Several jobs each asking for 4 photos at once share one limit.
    func testGateHoldsAllJobsToOneLimit() async throws {
        let gate = AnalysisGate(limit: { 2 })
        let running = Counter()
        let maxSeen = Counter()
        let highest = Counter()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    _ = try? await gate.run {
                        highest.raise(to: running.add(1))
                        try await Task.sleep(nanoseconds: 5_000_000)
                        running.add(-1)
                        maxSeen.add(1)
                    }
                }
            }
        }
        XCTAssertEqual(maxSeen.value, 12, "every photo ran")
        XCTAssertLessThanOrEqual(highest.value, 2)
        XCTAssertEqual(gate.peakInUse, 2)
        XCTAssertEqual(gate.active, 0, "every permit was given back")
    }

    /// A permit is given back only when the work has ended, even when the task was cancelled meanwhile.
    func testGateCountsCancelledWorkUntilItEnds() async throws {
        let gate = AnalysisGate(limit: { 1 })
        let started = expectation(description: "started")
        let release = DispatchSemaphore(value: 0)
        let task = Task {
            try await gate.run {
                try await CullBlockingWork.run(.analysis) {
                    started.fulfill()
                    release.wait()
                    return 1
                }
            }
        }
        await fulfillment(of: [started], timeout: 10)
        task.cancel()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(gate.active, 1, "the analysis still runs, so it still counts")
        release.signal()
        _ = try? await task.value
        XCTAssertEqual(gate.active, 0)
    }

    /// A cancelled job waiting for a permit does not run its work.
    func testGateSkipsWorkCancelledWhileWaiting() async throws {
        let gate = AnalysisGate(limit: { 1 })
        await gate.acquire()
        let ran = Counter()
        let waiting = Task { try await gate.run { ran.add(1) } }
        try await Task.sleep(nanoseconds: 20_000_000)
        waiting.cancel()
        gate.release()
        let result = await waiting.result
        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(ran.value, 0)
        XCTAssertEqual(gate.active, 0)
    }

    /// When the limit goes down (heat, low memory), nobody new starts until enough photos have finished.
    func testGateFollowsALowerLimit() async throws {
        let limit = LimitBox(3)
        let gate = AnalysisGate(limit: { limit.value })
        await gate.acquire(); await gate.acquire(); await gate.acquire()
        limit.value = 1
        let started = Counter()
        let waiter = Task { await gate.acquire(); started.add(1) }
        gate.release()
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(started.value, 0, "two still run, the limit is one")
        gate.release()
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(started.value, 0)
        gate.release()
        await waiter.value
        XCTAssertEqual(started.value, 1)
        gate.release()
        XCTAssertEqual(gate.active, 0)
    }

    // MARK: Blocking work

    func testBlockingWorkSkipsJobsCancelledBeforeTheyStart() async throws {
        let blocker = DispatchSemaphore(value: 0)
        let started = expectation(description: "the first decode holds the display lane")
        let waitingBefore = CullBlockingWork.waitingCount(.display)
        let first = Task {
            try await CullBlockingWork.run(.display) { started.fulfill(); blocker.wait(); return 1 }
        }
        await fulfillment(of: [started], timeout: 30)
        let ran = Counter()
        let second = Task { try await CullBlockingWork.run(.display) { ran.add(1); return 2 } }
        // The second decode is queued behind the first (not started) before it is cancelled.
        try await waitForCondition("the second decode waits for the lane") {
            CullBlockingWork.waitingCount(.display) == waitingBefore + 1
        }
        XCTAssertEqual(ran.value, 0)
        second.cancel()
        let result = await second.result
        XCTAssertThrowsError(try result.get())
        blocker.signal()
        _ = try await first.value
        XCTAssertEqual(ran.value, 0, "a swiped-past review image is never decoded")
        XCTAssertEqual(CullBlockingWork.waitingCount(.display), waitingBefore)
    }

    /// Waits for `condition` by yielding (no fixed sleeps); fails after `timeout` so a broken lane cannot hang.
    private func waitForCondition(_ what: String, timeout: TimeInterval = 30, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting: \(what)")
                throw CancellationError()
            }
            await Task.yield()
        }
    }

    func testDisplayDecodesRunOneAtATime() async throws {
        let running = Counter()
        let highest = Counter()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                group.addTask {
                    _ = try? await CullBlockingWork.run(.display) {
                        highest.raise(to: running.add(1))
                        Thread.sleep(forTimeInterval: 0.005)
                        running.add(-1)
                    }
                }
            }
        }
        XCTAssertEqual(highest.value, 1)
    }

    // MARK: Sizes

    func testNeighbourCopiesUseARawPreviewOf1600Pixels() {
        XCTAssertEqual(CullImageDecoder.displayPreviewEdge(for: 5000), 2400, "the current frame: 2400 px or a demosaic")
        XCTAssertEqual(CullImageDecoder.displayPreviewEdge(for: CullImageSizing.neighbourLongEdge), 1600)
        XCTAssertEqual(CullImageDecoder.displayPreviewEdge(for: 1200), 1200)
        XCTAssertEqual(CullImageDecoder.displayPreviewEdge(for: 2400), 2400)
    }

    func testThumbnailCostIsDecodedBytes() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 50), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }()).image { _ in }
        XCTAssertGreaterThanOrEqual(ThumbnailCacheLimits.cost(image), 100 * 50 * 4)
        XCTAssertLessThanOrEqual(ThumbnailCacheLimits.bytes, 64 * 1024 * 1024)
    }

    // MARK: Failures that are not lasting

    func testLowMemoryAndCancelledFailuresAreNotRemembered() {
        let unreadable = CullImageError.unreadable("P1")
        XCTAssertTrue(CullPipeline.isPermanentFailure(unreadable, cancelled: false, availableMB: nil))
        XCTAssertTrue(CullPipeline.isPermanentFailure(unreadable, cancelled: false, availableMB: 3000))
        XCTAssertFalse(CullPipeline.isPermanentFailure(unreadable, cancelled: false, availableMB: 500))
        XCTAssertFalse(CullPipeline.isPermanentFailure(unreadable, cancelled: true, availableMB: nil))
    }

    func testPipelineCeilingIsNotTheLimitOfTheMoment() {
        XCTAssertEqual(CullPipeline(source: FakeCullSource(items: []), analyzer: NoAnalyzer(), cache: CullAnalysisCache(directory: CullTestSupport.temporaryDirectory()),
                                    config: CullConfig()).concurrency, CullPipeline.maxConcurrency)
    }

    // MARK: Stores

    func testMetadataStoreKeepsEveryEntry() {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = CullMetadataCache(directory: folder)
        for index in 0..<500 {
            var meta = CullCaptureMetadata()
            meta.cameraModel = "M\(index)"
            cache.store(meta, forKey: "k\(index)")
        }
        XCTAssertEqual(cache.metadata(forKey: "k0")?.cameraModel, "M0")
        XCTAssertEqual(cache.metadata(forKey: "k499")?.cameraModel, "M499")
        cache.flush()
        XCTAssertEqual(CullMetadataCache(directory: folder).metadata(forKey: "k250")?.cameraModel, "M250")
    }

    func testAnalysisCacheLetsGoOfMemoryAndReadsBack() {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = CullAnalysisCache(directory: folder)
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = 0.42
        cache.store(analysis, forKey: "a")
        cache.storeFailure("bad", forKey: "b")
        cache.forgetFailures(forKeys: ["b"])
        XCTAssertEqual(cache.count, 1)  // a read loads the file; a change alone does not
        XCTAssertTrue(cache.isLoaded)
        cache.releaseMemory()
        XCTAssertFalse(cache.isLoaded)
        XCTAssertEqual(cache.analysis(forKey: "a")?.subjectSharpness, 0.42)
        XCTAssertTrue(cache.failures(forKeys: ["b"]).isEmpty, "a forgotten failure stays forgotten")
    }
}

private final class LimitBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int
    init(_ value: Int) { stored = value }
    var value: Int {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

private struct NoAnalyzer: FrameAnalyzing {
    func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis { FrameAnalysis() }
}
