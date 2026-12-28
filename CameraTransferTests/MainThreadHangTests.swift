import XCTest
@testable import CameraTransfer

/// The main thread never waits for slow work while the app leaves the screen (iOS ends an app whose main thread
/// is stuck then), and stuck Photos reads never pile up threads.
///
/// No clock limits: each test holds the slow step at a gate, runs the main-thread calls, and checks that they
/// returned while the gate was still closed. Code that waited for the slow step could only return once the
/// gate opens (a safety opening after 30 s, so such a test fails instead of hanging), so the result does not
/// depend on how fast the Mac is.
final class MainThreadHangTests: XCTestCase {
    /// A gate a background step waits at until the test opens it.
    private final class Gate: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let entered = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var opened = false
        func wait() { entered.signal(); semaphore.wait() }
        /// Waits until the background step is at the gate.
        func waitUntilEntered(seconds: Double = 30) -> Bool { entered.wait(timeout: .now() + seconds) == .success }
        func open(_ count: Int = 1) {
            lock.lock(); opened = true; lock.unlock()
            for _ in 0..<count { semaphore.signal() }
        }
        /// Whether the gate was ever opened (by the test or by the safety opening).
        var wasOpened: Bool { lock.lock(); defer { lock.unlock() }; return opened }
        /// Opens by itself after `seconds`, so a test of code that would wait at it fails instead of hanging.
        func openLater(_ seconds: Double = 30) {
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in open() }
        }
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
        // The load holds the model lock now. Everything the main thread calls returns while it is held.
        do {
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
        XCTAssertFalse(gate.wasOpened, "the main thread waited for the model load")
        gate.open()
        let line = await preparing.value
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
        do {
            cache.flush()                          // leaving the app, Control Center
            cache.store(fresh, forKey: "key7")     // species write-back
            cache.storeFailure("unreadable", forKey: "new-failure")
            cache.forgetFailures(forKeys: ["new-failure"])
            cache.flush()
        }
        XCTAssertFalse(gate.wasOpened, "the main thread waited for the file read")
        gate.open()
        let count = await reading.value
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

    /// The race held open: a compaction has written its new file and waits; meanwhile results are stored and
    /// written (to the old file). None is lost when the new file replaces the old one, and the newest result
    /// for a key wins.
    func testAStoreDuringAHeldCompactionIsNotLost() async throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = 0.5
        let json = String(decoding: try CullAnalysisCache.makeEncoder().encode(analysis), as: UTF8.self)
        var text = ""
        for index in 0..<3_000 { text += "{\"k\":\"k\(index % 10)\",\"a\":\(json)}\n" }  // mostly superseded lines
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent("analysis.jsonl"))
        let gate = Gate()
        let cache = CullAnalysisCache(directory: folder, beforeCompactionSwap: { gate.wait() })
        let reading = Task.detached { cache.analysis(forKey: "k3") }  // reads, then compacts
        XCTAssertTrue(gate.waitUntilEntered(), "the compaction started")
        gate.openLater()
        for index in 0..<5 {
            var fresh = FrameAnalysis()
            fresh.subjectSharpness = Double(index)
            cache.store(fresh, forKey: "new\(index)")
        }
        var newer = FrameAnalysis()
        newer.subjectSharpness = 0.9
        cache.store(newer, forKey: "k3")
        cache.flush()
        XCTAssertFalse(gate.wasOpened, "storing and writing never wait for the compaction")
        gate.open()
        let before = await reading.value
        XCTAssertEqual(before?.subjectSharpness, 0.5)
        cache.flush()
        let reopened = CullAnalysisCache(directory: folder)
        XCTAssertEqual(reopened.count, 15)
        XCTAssertEqual(reopened.analysis(forKey: "k3")?.subjectSharpness, 0.9, "the newer result wins")
        XCTAssertEqual(reopened.analysis(forKey: "new4")?.subjectSharpness, 4)
        let lines = try String(contentsOf: folder.appendingPathComponent("analysis.jsonl"), encoding: .utf8)
            .split(separator: "\n").count
        XCTAssertEqual(lines, 16, "the compacted 10 lines and the 6 written meanwhile")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("analysis.jsonl.compacting").path))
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

        /// A mark is appended to the decisions' log: held the same way.
        func append(_ lines: [Data], _ url: URL) throws {
            lock.lock()
            let first = !held
            held = true
            lock.unlock()
            if first { wait() }
            try ChangeLog.append(lines, to: url)
        }
    }

    @MainActor
    func testLeavingTheAppDoesNotWaitForTheDecisionsFileOnTheMainThread() throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let gate = Gate()
        let writer = HeldWriter(wait: { gate.wait() })
        let store = CullDecisionStore(directory: folder, writer: { try writer.write($0, $1) },
                                      appender: { try writer.append($0, $1) })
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
        model.appEnteredBackground()
        XCTAssertFalse(gate.wasOpened, "the main thread waited for the decisions file")
        gate.open()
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
        // Slots of its own, so the app-wide ones are untouched by the stuck work.
        let slots = CullWorkerSlots(count: 3)
        // Two passes, as the Photos listing does, and a second listing opened meanwhile. Each run ends (the
        // short time limit only decides when a batch counts as not answered; nothing is asserted on time).
        var pending = batches
        for _ in 0..<2 where !pending.isEmpty {
            pending = try await CullBoundedBatchRunner.run(batches: pending, concurrency: 3, seconds: 0.3, slots: slots,
                                                           work: work, finished: { _ in })
        }
        let again = try await CullBoundedBatchRunner.run(batches: batches, concurrency: 3, seconds: 0.3, slots: slots,
                                                         work: work, finished: { _ in })
        let started = workers.started
        let peak = workers.peak
        XCTAssertEqual(slots.inUse, 3, "the stuck reads still hold their slots")
        stuck.signal(count: 100)
        XCTAssertLessThanOrEqual(started, 3, "threads stuck in the read: \(started)")
        XCTAssertLessThanOrEqual(peak, 3)
        XCTAssertEqual(Set(pending.flatMap { $0 }), Set(0..<40), "every unread photo is handed back as not read")
        XCTAssertEqual(Set(again.flatMap { $0 }), Set(0..<40))
        // Once the reads return, the slots are free again and a run reads everything.
        for _ in 0..<3_000 where slots.inUse > 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(slots.inUse, 0, "every slot is given back when its read returns")
        let read = CullReadCounter()
        let late = try await CullBoundedBatchRunner.run(batches: batches, concurrency: 3, seconds: 30, slots: slots,
                                                        work: { _ in }, finished: { _ = read.add($0.count) })
        XCTAssertTrue(late.isEmpty)
        XCTAssertEqual(read.add(0), 40)
    }
}

private extension DispatchSemaphore {
    func signal(count: Int) { for _ in 0..<count { signal() } }
}

/// Two Photos listings that overlap number their own photos from 0. A stuck batch of one must not stop the
/// other's batch at the same positions (other photos) from being read.
final class CullBatchKeyCollisionTests: XCTestCase {
    func testOverlappingListingsDoNotShareABatchByPosition() async throws {
        let slots = CullWorkerSlots(count: 3)
        let stuck = DispatchSemaphore(value: 0)
        let firstIDs = ["A0", "A1", "A2", "A3"]
        let secondIDs = ["B0", "B1", "B2", "B3"]
        let first = try await CullBoundedBatchRunner.run(
            batches: [[0, 1, 2, 3]], concurrency: 1, seconds: 0.2, slots: slots,
            key: { CullBatchKey.photos($0, identifiers: firstIDs) },
            work: { _ in stuck.wait() }, finished: { _ in })
        XCTAssertEqual(first, [[0, 1, 2, 3]], "the stuck batch is handed back")
        XCTAssertEqual(slots.inUse, 1)
        // The second listing's batch has the same positions but other photos: it is read.
        let read = CullReadCounter()
        let second = try await CullBoundedBatchRunner.run(
            batches: [[0, 1, 2, 3]], concurrency: 1, seconds: 30, slots: slots,
            key: { CullBatchKey.photos($0, identifiers: secondIDs) },
            work: { _ in }, finished: { _ = read.add($0.count) })
        XCTAssertTrue(second.isEmpty)
        XCTAssertEqual(read.add(0), 4)
        // The same photos again (the first listing's retry) are still not sent while the read is stuck.
        let retry = try await CullBoundedBatchRunner.run(
            batches: [[0, 1, 2, 3]], concurrency: 1, seconds: 30, slots: slots,
            key: { CullBatchKey.photos($0, identifiers: firstIDs) },
            work: { _ in XCTFail("sent twice") }, finished: { _ in })
        XCTAssertEqual(retry, [[0, 1, 2, 3]])
        stuck.signal()
    }

    func testPhotosKeyNamesThePhotos() {
        XCTAssertEqual(CullBatchKey.photos([1, 2], identifiers: ["a", "b", "c"]), "b\nc")
        XCTAssertNotEqual(CullBatchKey.photos([0, 1], identifiers: ["a", "b"]), CullBatchKey.photos([0, 1], identifiers: ["x", "y"]))
    }
}
