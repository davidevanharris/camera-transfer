import XCTest
@testable import CameraTransfer

/// The main thread never waits for slow work while the app leaves the screen (iOS ends an app whose main thread
/// is stuck then), and stuck Photos reads never pile up threads.
final class MainThreadHangTests: XCTestCase {
    /// A gate a background step waits at until the test opens it.
    private final class Gate: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let entered = DispatchSemaphore(value: 0)
        func wait() { entered.signal(); semaphore.wait() }
        /// Waits until the background step is at the gate.
        func waitUntilEntered(seconds: Double = 10) -> Bool { entered.wait(timeout: .now() + seconds) == .success }
        func open(_ count: Int = 1) { for _ in 0..<count { semaphore.signal() } }
        /// Opens by itself after `seconds`, so a test of code that would wait at it fails instead of hanging.
        func openLater(_ seconds: Double = 1.5) {
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in open() }
        }
    }

    /// Runs `body` on the main thread and returns how long it took.
    @MainActor
    private func timed(_ body: () -> Void) -> TimeInterval {
        let start = Date()
        body()
        return Date().timeIntervalSince(start)
    }

    // MARK: Finding 1: species model load

    @MainActor
    func testSpeciesPassCallsDoNotWaitForAModelLoad() async throws {
        let gate = Gate()
        let identifier = SpeciesIdentifier(loadOverride: { _ in
            gate.wait()  // a model load that takes as long as the test wants
            return "test load"
        })
        let preparing = Task.detached { await identifier.prepareInBackground() }
        XCTAssertTrue(gate.waitUntilEntered(), "the load started")
        gate.openLater()
        // The load holds the model lock now. Everything the main thread calls returns at once.
        let seconds = timed {
            identifier.beginPass()
            _ = identifier.claim("frame-1")
            identifier.release("frame-1")
            _ = identifier.failure
            _ = identifier.computeUnits
            _ = identifier.loadSeconds
            _ = identifier.isLoaded
            identifier.handleEnteredBackground()
            identifier.endPass()
        }
        gate.open()
        let line = await preparing.value
        XCTAssertLessThan(seconds, 0.2, "the main thread waited \(seconds) s for the model load")
        XCTAssertEqual(line, "test load")
    }

    // MARK: Finding 2: analysis cache file decode

    private func writeLargeAnalysisFile(in folder: URL, lines: Int) throws {
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = 0.5
        let json = String(decoding: try CullAnalysisCache.makeEncoder().encode(analysis), as: UTF8.self)
        var text = ""
        text.reserveCapacity(lines * (json.count + 20))
        for index in 0..<lines { text += "{\"k\":\"key\(index)\",\"a\":\(json)}\n" }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("analysis.jsonl"))
    }

    @MainActor
    func testFlushStoreAndForgetDoNotWaitForAWholeFileRead() async throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeLargeAnalysisFile(in: folder, lines: 5_000)
        let gate = Gate()
        let cache = CullAnalysisCache(directory: folder, beforeDecode: { gate.wait() })
        // A pipeline run reading the whole file back on a pool thread (held at the decode).
        let reading = Task.detached { cache.count }
        XCTAssertTrue(gate.waitUntilEntered(), "the read started")
        gate.openLater()
        var fresh = FrameAnalysis()
        fresh.subjectSharpness = 0.9
        let seconds = timed {
            cache.flush()                          // leaving the app, Control Center
            cache.store(fresh, forKey: "key7")     // species write-back
            cache.storeFailure("unreadable", forKey: "new-failure")
            cache.forgetFailures(forKeys: ["new-failure"])
            cache.flush()
        }
        gate.open()
        let count = await reading.value
        XCTAssertLessThan(seconds, 0.2, "the main thread waited \(seconds) s for the file read")
        // Changes made during the read are not lost and win over the file.
        XCTAssertEqual(count, 5_000)
        XCTAssertEqual(cache.analysis(forKey: "key7")?.subjectSharpness, 0.9)
        XCTAssertEqual(cache.analysis(forKey: "key8")?.subjectSharpness, 0.5)
        XCTAssertTrue(cache.failures(forKeys: ["new-failure"]).isEmpty)
        cache.flush()
        XCTAssertEqual(CullAnalysisCache(directory: folder).analysis(forKey: "key7")?.subjectSharpness, 0.9)
    }

    func testChangesWhileReleasedAreKeptAndReadBack() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeLargeAnalysisFile(in: folder, lines: 50)
        let cache = CullAnalysisCache(directory: folder)
        XCTAssertEqual(cache.count, 50)
        cache.storeFailure("bad", forKey: "f")
        cache.releaseMemory()
        XCTAssertFalse(cache.isLoaded)
        var fresh = FrameAnalysis()
        fresh.subjectSharpness = 0.1
        cache.store(fresh, forKey: "key3")
        cache.store(fresh, forKey: "brand-new")
        var older = FrameAnalysis()
        older.version = FrameAnalysis.currentVersion - 1
        cache.store(older, forKey: "key4")        // an earlier result never replaces a current one
        cache.storeFailure("bad", forKey: "g")
        cache.forgetFailures(forKeys: ["f"])
        XCTAssertFalse(cache.isLoaded, "a change does not read the file")
        XCTAssertEqual(cache.count, 51)
        XCTAssertEqual(cache.analysis(forKey: "key3")?.subjectSharpness, 0.1)
        XCTAssertEqual(cache.analysis(forKey: "key4")?.subjectSharpness, 0.5)
        XCTAssertTrue(cache.staleAnalyses(forKeys: ["key4"]).isEmpty)
        XCTAssertEqual(cache.failures(forKeys: ["f", "g"]), ["g": "bad"])
    }

    /// A file that ends in a torn line, and a result stored before anything was read: the new line is not
    /// glued to the torn one.
    func testAStoreBeforeTheFirstReadStartsANewLineAfterATornOne() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeLargeAnalysisFile(in: folder, lines: 3)
        let handle = try FileHandle(forWritingTo: folder.appendingPathComponent("analysis.jsonl"))
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"k\":\"torn\",\"a\":{\"vers".utf8))
        try handle.close()
        let cache = CullAnalysisCache(directory: folder)
        var fresh = FrameAnalysis()
        fresh.subjectSharpness = 0.3
        cache.store(fresh, forKey: "after-torn")
        cache.flush()
        let reopened = CullAnalysisCache(directory: folder)
        XCTAssertEqual(reopened.analysis(forKey: "after-torn")?.subjectSharpness, 0.3)
        XCTAssertEqual(reopened.count, 4)
    }

    /// Lines written while a compaction runs end up in the compacted file.
    func testCompactionKeepsLinesWrittenWhileItRuns() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = 0.5
        let json = String(decoding: try CullAnalysisCache.makeEncoder().encode(analysis), as: UTF8.self)
        var text = ""
        for index in 0..<3_000 { text += "{\"k\":\"k\(index % 10)\",\"a\":\(json)}\n" }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("analysis.jsonl"))
        let cache = CullAnalysisCache(directory: folder)
        let writer = DispatchQueue(label: "writer")
        let done = DispatchSemaphore(value: 0)
        writer.async {
            for index in 0..<200 {
                var fresh = FrameAnalysis()
                fresh.subjectSharpness = Double(index)
                cache.store(fresh, forKey: "w\(index)")
                cache.flush()
            }
            done.signal()
        }
        XCTAssertEqual(cache.analysis(forKey: "k3")?.subjectSharpness, 0.5)  // reads and compacts
        done.wait()
        cache.flush()
        let reopened = CullAnalysisCache(directory: folder)
        XCTAssertEqual(reopened.count, 210)
        XCTAssertEqual(reopened.analysis(forKey: "w199")?.subjectSharpness, 199)
    }

    // MARK: Finding 9: decisions saved when leaving the app

    /// Holds the first write of the decisions file at a gate; later writes go straight through.
    final class HeldWriter: @unchecked Sendable {
        private let lock = NSLock()
        private var held = false
        private let wait: () -> Void
        init(wait: @escaping () -> Void) { self.wait = wait }
        func write(_ data: Data, _ url: URL) throws {
            lock.lock()
            let first = !held
            held = true
            lock.unlock()
            if first { wait() }
            try data.write(to: url, options: .atomic)
        }
    }

    @MainActor
    func testLeavingTheAppDoesNotWaitForTheDecisionsFileOnTheMainThread() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let gate = Gate()
        let writer = HeldWriter(wait: { gate.wait() })
        let store = CullDecisionStore(directory: folder, writer: { try writer.write($0, $1) })
        let defaults = UserDefaults(suiteName: "hang-\(UUID().uuidString)")!
        let model = CullSessionModel(cache: CullAnalysisCache(directory: folder), decisionStore: store,
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder),
                                     lifecycle: NotificationCenter())
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        store.set(.keep, for: [CullContentID(rawValue: "photo-1")])
        XCTAssertTrue(gate.waitUntilEntered(), "the decision's write is slow (a busy disk)")
        gate.openLater()
        let seconds = timed { model.appEnteredBackground() }
        XCTAssertLessThan(seconds, 0.2, "the main thread waited \(seconds) s for the decisions file")
        store.flush()
        XCTAssertEqual(CullDecisionStore(directory: folder).decision(for: CullContentID(rawValue: "photo-1")), .keep)
    }

    // MARK: Finding 3: stuck Photos reads

    private final class Workers: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var started = 0
        private(set) var running = 0
        private(set) var peak = 0
        func begin() { lock.lock(); started += 1; running += 1; peak = max(peak, running); lock.unlock() }
        func end() { lock.lock(); running -= 1; lock.unlock() }
    }

    func testAReaderThatNeverReturnsHoldsAFixedNumberOfThreadsAndTheRunEnds() async throws {
        let workers = Workers()
        let stuck = DispatchSemaphore(value: 0)
        let batches = CullBoundedBatchRunner.batches(of: Array(0..<40), size: 4)
        let work: @Sendable ([Int]) -> Void = { _ in
            workers.begin()
            stuck.wait()  // Photos never answers
            workers.end()
        }
        let start = Date()
        // Two passes, as the Photos listing does, and a second listing opened meanwhile.
        var pending = batches
        for _ in 0..<2 where !pending.isEmpty {
            pending = try await CullBoundedBatchRunner.run(batches: pending, concurrency: 3, seconds: 0.3,
                                                           work: work, finished: { _ in })
        }
        let again = try await CullBoundedBatchRunner.run(batches: batches, concurrency: 3, seconds: 0.3,
                                                         work: work, finished: { _ in })
        let seconds = Date().timeIntervalSince(start)
        let started = workers.started
        let peak = workers.peak
        // Let the stuck threads go, so the shared slots are free for other tests.
        stuck.signal(count: 100)
        for _ in 0..<200 where CullWorkerSlots.photosReads.inUse > 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertLessThanOrEqual(started, 3, "threads stuck in the read: \(started)")
        XCTAssertLessThanOrEqual(peak, 3)
        XCTAssertEqual(Set(pending.flatMap { $0 }), Set(0..<40), "every unread photo is handed back as not read")
        XCTAssertEqual(Set(again.flatMap { $0 }), Set(0..<40))
        XCTAssertLessThan(seconds, 10, "the runs end")
    }
}

private extension DispatchSemaphore {
    func signal(count: Int) { for _ in 0..<count { signal() } }
}
