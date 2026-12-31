import XCTest
import CoreImage
@testable import CameraTransfer

/// Threading fixes from the 2026-12-28 concurrency audit (P1, P3, P4, P5).
final class ConcurrencyAudit1228Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ConcurrencyAudit1228-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        BackgroundCompute.set(background: false)
        try? FileManager.default.removeItem(at: folder)
    }

    // P1: the background (CPU) contexts are one object each, whichever thread reaches them first.
    func testBackgroundContextsAreTheSameFromEveryThread() {
        BackgroundCompute.set(background: true)
        for _ in 0..<20 {
            let service = PhotoEditRenderService()
            let lock = NSLock()
            var preview = Set<ObjectIdentifier>()
            var export = Set<ObjectIdentifier>()
            DispatchQueue.concurrentPerform(iterations: 16) { _ in
                let a = ObjectIdentifier(service.context)
                let b = ObjectIdentifier(service.exportContext)
                lock.lock()
                preview.insert(a)
                export.insert(b)
                lock.unlock()
            }
            XCTAssertEqual(preview.count, 1)
            XCTAssertEqual(export.count, 1)
            XCTAssertNotEqual(preview, export)
        }
    }

    // P3: a download cancelled before its Progress arrives, whose cancel finishes it at once on the same
    // thread, used to deadlock (finish() waited for the lock attach held).
    func testAttachingToACancelledDownloadThatFinishesAtOnceDoesNotHang() {
        final class FinishingProgress: Progress, @unchecked Sendable {
            var onCancel: (() -> Void)?
            override func cancel() {
                super.cancel()
                onCancel?()
            }
        }
        let box = DownloadBox()
        box.cancel()
        let progress = FinishingProgress()
        progress.totalUnitCount = 10
        let finished = expectation(description: "attach returned")
        var wasCancelled = false
        progress.onCancel = { wasCancelled = box.finish() }
        Thread.detachNewThread {
            box.attach(progress) { _ in }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
        XCTAssertTrue(wasCancelled)
        XCTAssertTrue(progress.isCancelled)
    }

    func testAttachStillReportsProgress() {
        let box = DownloadBox()
        let progress = Progress(totalUnitCount: 10)
        let reported = expectation(description: "fraction")
        reported.assertForOverFulfill = false
        box.attach(progress) { fraction in if fraction >= 0.5 { reported.fulfill() } }
        progress.completedUnitCount = 5
        wait(for: [reported], timeout: 2)
        XCTAssertFalse(box.finish())
    }

    // P4: off the main thread the reading is made on the main thread, never on the caller's.
    func testSnapshotReadsOnlyOnTheMainThread() {
        let lock = NSLock()
        var threads: [Bool] = []
        var counter: Int64 = 0
        let snapshot = MainThreadSnapshot<Int64> {
            lock.lock()
            threads.append(Thread.isMainThread)
            counter += 1
            let value = counter
            lock.unlock()
            return value
        }
        let done = expectation(description: "polled")
        var seen: [Int64?] = []
        DispatchQueue.global().async {
            seen.append(snapshot.value)
            // Let the main thread make the reading it was asked for.
            let main = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { main.signal() }
            main.wait()
            seen.append(snapshot.value)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        // Built on the main thread (this test): a first reading is there at once.
        XCTAssertEqual(seen.first, 1)
        XCTAssertNotNil(seen.last ?? nil)
        XCTAssertGreaterThan((seen.last ?? nil) ?? 0, 1)
        lock.lock()
        XCTAssertTrue(threads.allSatisfy { $0 })
        lock.unlock()
    }

    func testSnapshotMadeOffTheMainThreadStartsEmpty() {
        // The main thread (this test) is held, not left running its loop: otherwise it can make the
        // reading between the snapshot being built and its value being read, and the test saw 7.
        let made = DispatchSemaphore(value: 0)
        var first: Int?? = .none
        DispatchQueue.global().async {
            let snapshot = MainThreadSnapshot { 7 }
            first = .some(snapshot.value)
            made.signal()
        }
        XCTAssertEqual(made.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(first, .some(nil))
    }

    // P5: an observer of the review history that reads the decision store, on the posting thread, used to
    // deadlock inside restore (the notification was posted under the store's lock).
    func testRestoreDoesNotPostUnderTheStoreLock() {
        let history = ReviewHistoryStore(directory: folder.appendingPathComponent("history"),
                                         legacyDecisionsURL: folder.appendingPathComponent("none.json"))
        let store = CullDecisionStore(directory: folder.appendingPathComponent("decisions"), reviewHistory: history)
        var readInObserver: [String: CullDecision]?
        let observer = NotificationCenter.default.addObserver(forName: ReviewHistoryStore.didChange, object: history,
                                                              queue: nil) { _ in
            readInObserver = store.snapshot()
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let done = expectation(description: "restored")
        Thread.detachNewThread {
            store.restore(["P|asset-1": .keep, "P|asset-2": .reject])
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(store.snapshot()["P|asset-1"], .keep)
        XCTAssertNotNil(readInObserver)
    }

    // P2: teardown waits for an append under way, and nothing reaches the writer after it.
    func testWriterGateTeardownWaitsForTheAppendUnderWay() {
        let gate = ExportWriterGate()
        let lock = NSLock()
        var events: [String] = []
        func log(_ event: String) { lock.lock(); events.append(event); lock.unlock() }
        let inside = DispatchSemaphore(value: 0)
        let pumped = expectation(description: "pump")
        DispatchQueue.global().async {
            gate.run {
                inside.signal()
                Thread.sleep(forTimeInterval: 0.2)
                log("append")
            }
            pumped.fulfill()
        }
        inside.wait()
        gate.close { log("cancel") }
        wait(for: [pumped], timeout: 5)
        XCTAssertNil(gate.run { log("late append") })
        XCTAssertTrue(gate.isClosed)
        lock.lock()
        XCTAssertEqual(events, ["append", "cancel"])
        lock.unlock()
    }
}
