import XCTest
import UIKit
import CoreImage
import CoreML
@testable import CameraTransfer

/// Leaving the app, pass 4: the analysis cache is written off the main thread under background time, a lost
/// camera connection reported after the return pauses instead of failing, late events of a stopped FTP server
/// change nothing, expired background time is not asked for again while the app is away, results sync takes
/// its time inside the notification, the story export stops and starts again around the background, and no
/// GPU work is asked for in the background. Synthetic data only.
@MainActor
final class LeaveAppPass4Tests: XCTestCase {
    private var savedBegin: ((String, @escaping () -> Void) -> UIBackgroundTaskIdentifier)!
    private var savedEnd: ((UIBackgroundTaskIdentifier) -> Void)!
    private var savedBackground = false
    private var handlers: [UIBackgroundTaskIdentifier: () -> Void] = [:]
    private var begun: [String] = []
    private var ended: [UIBackgroundTaskIdentifier] = []
    private var nextID = 4_000

    override func setUp() {
        super.setUp()
        savedBegin = GraceTime.systemBegin
        savedEnd = GraceTime.systemEnd
        savedBackground = BackgroundCompute.isBackground
        GraceTime.systemBegin = { [unowned self] name, handler in
            nextID += 1
            let id = UIBackgroundTaskIdentifier(rawValue: nextID)
            handlers[id] = handler
            begun.append(name)
            return id
        }
        GraceTime.systemEnd = { [unowned self] id in ended.append(id) }
    }

    override func tearDown() {
        GraceTime.systemBegin = savedBegin
        GraceTime.systemEnd = savedEnd
        BackgroundCompute.set(background: savedBackground)
        super.tearDown()
    }

    /// A background step waits here until the test opens it; it opens by itself after 30 s, so a test of code
    /// that waits for it on the main thread fails instead of hanging.
    private final class Gate: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let entered = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var opened = false
        private var passOpen = false
        func wait() {
            if lock.withLock({ passOpen }) { return }
            entered.signal()
            semaphore.wait()
        }
        func waitUntilEntered(seconds: Double = 30) -> Bool { entered.wait(timeout: .now() + seconds) == .success }
        func open() {
            lock.withLock { opened = true; passOpen = true }
            semaphore.signal()
        }
        var wasOpened: Bool { lock.withLock { opened } }
        func openLater(_ seconds: Double = 30) {
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in open() }
        }
    }

    private func analysis(_ value: Double) -> FrameAnalysis {
        var analysis = FrameAnalysis()
        analysis.subjectSharpness = value
        analysis.subjectArea = value
        return analysis
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, seconds: Double = 20) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    // MARK: 1. The analysis cache is written off the main thread when the app leaves

    /// Resigning active with thousands of buffered results: the notification returns while the write is still
    /// held, background time is held until the lines are on disk, then handed back once. Before, the write ran
    /// inside the notification on the main thread.
    func testLeavingTheAppWritesTheAnalysisCacheOffTheMainThreadUnderBackgroundTime() async throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let gate = Gate()
        let cache = CullAnalysisCache(directory: folder, appender: { url, data in
            gate.wait()
            try CullAnalysisCache.appendToFile(url, data)
        }, timer: { _, _ in })
        cache.batchSize = 100_000
        for index in 0..<4_000 { cache.store(analysis(Double(index % 100) / 100), forKey: "key\(index)") }
        XCTAssertEqual(cache.pendingLineCount, 4_000)
        let center = NotificationCenter()
        cache.observeLeavingTheApp(center: center)

        gate.openLater()
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertFalse(gate.wasOpened, "the main thread waited for the write")
        XCTAssertEqual(begun, ["Save photo analysis"], "background time taken inside the notification")
        XCTAssertTrue(ended.isEmpty, "held while the lines are not on disk")
        XCTAssertTrue(gate.waitUntilEntered(), "the write runs on its own queue")
        gate.open()
        await waitUntil { self.ended.count == 1 }
        XCTAssertEqual(ended.count, 1, "handed back once the lines are written")
        XCTAssertEqual(cache.pendingLineCount, 0)
        XCTAssertEqual(CullAnalysisCache(directory: folder).count, 4_000, "every result is on disk")

        // Entering the background with no analysis running also lets the analyses in memory go, off the main thread.
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        await waitUntil { self.ended.count == 2 }
        XCTAssertEqual(ended.count, 2)
        XCTAssertFalse(cache.isLoaded, "memory let go after the write")
    }

    /// Main-thread time spent when the app resigns active with 4,000 buffered results, real file writes: the
    /// old synchronous flush against the new hand-off. Printed for the report; the hand-off must be far shorter.
    func testMainThreadTimeWhenLeavingWithALargeCache() async throws {
        func filled(_ folder: URL) -> CullAnalysisCache {
            let cache = CullAnalysisCache(directory: folder, timer: { _, _ in })
            cache.batchSize = 100_000
            for index in 0..<4_000 { cache.store(analysis(Double(index % 100) / 100), forKey: "key\(index)") }
            return cache
        }
        let oldFolder = CullTestSupport.temporaryDirectory()
        let newFolder = CullTestSupport.temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: oldFolder)
            try? FileManager.default.removeItem(at: newFolder)
        }
        let old = filled(oldFolder)
        let start = Date()
        old.flush()
        let before = Date().timeIntervalSince(start)

        let fresh = filled(newFolder)
        let handOff = Date()
        fresh.flushBeforeSuspending(release: false)
        let after = Date().timeIntervalSince(handOff)
        await waitUntil { self.ended.count == 1 }
        print("Analysis cache, 4,000 buffered results: main thread \(Int(before * 1000)) ms before, \(Int(after * 1000)) ms after")
        XCTAssertEqual(CullAnalysisCache(directory: newFolder).count, 4_000)
        XCTAssertLessThan(after, before, "the hand-off costs the main thread less than the write itself")
    }

    // MARK: 2. A lost camera connection reported after the return pauses

    /// iOS suspends the app mid-file and drops the camera's Wi-Fi; the error is only delivered once the app is in
    /// front again. Before, that counted as "in front", so the file failed and every remaining file was tried
    /// on a dead connection. Now leaving at any time during the file pauses the download.
    func testAConnectionLostWhileTheAppWasAwayPausesEvenWhenReportedAfterTheReturn() {
        BackgroundCompute.set(background: false)
        let mark = BackgroundCompute.departuresSoFar
        XCTAssertFalse(BackgroundCompute.leftTheApp(since: mark), "never left: a real failure stays a failure")
        BackgroundCompute.set(background: true)
        XCTAssertTrue(BackgroundCompute.leftTheApp(since: mark))
        BackgroundCompute.set(background: false)
        XCTAssertTrue(BackgroundCompute.leftTheApp(since: mark), "left and came back during the file")
        XCTAssertTrue(LeaveAppPolicy.pausesInsteadOfFailing(connectionLost: true,
                                                            appInBackground: BackgroundCompute.leftTheApp(since: mark)))
        XCTAssertFalse(BackgroundCompute.leftTheApp(since: BackgroundCompute.departuresSoFar))
    }

    /// The camera does not answer when the app comes back to a paused download: the screen offers Connect (which
    /// continues the download) instead of still saying connected with nothing to tap.
    func testACameraThatDoesNotAnswerAfterAPauseShowsTheConnectionLost() {
        let model = CameraBrowserViewModel(camera: .olympus)
        model.connection = .connected("OM test body")
        model.cameraLostAfterPause()
        XCTAssertFalse(model.isConnected)
        XCTAssertTrue(model.pausedForBackground, "connecting again continues the paused download")
        XCTAssertEqual(model.connection, .failed(WirelessDownloadWording.pausedWake))
    }

    /// The grace period ends while a continued task is only submitted (not launched by the system): nothing keeps
    /// the app running, so the download pauses. Before, a submitted task counted as running.
    func testAWirelessDownloadPausesWhenItsContinuedTaskWasNeverLaunched() {
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .wirelessCatchUp, scheduler: scheduler, isAppActive: { false }, heartbeatInterval: 3_600)
        let helper = WirelessDownloadBackground(work: work)
        var paused = 0
        helper.onPause = { paused += 1 }
        helper.begin(name: "test", title: "Downloading from a camera", subtitle: "4 items")
        XCTAssertEqual(scheduler.submissions.count, 1)
        XCTAssertFalse(helper.continuedTaskActive, "submitted, not launched")
        helper.graceEnded()
        XCTAssertEqual(paused, 1)
        helper.finish(.paused)
        LiveActivityKeepAwake.setHeld(.wirelessDownload, false)
    }

    // MARK: 3. Late events of a stopped FTP server

    func testALateFailureOfAStoppedFTPServerDoesNotStopTheRunningOne() throws {
        let controller = FTPServerController()
        controller.wantsRunning = true
        controller.isRunning = true
        let stale = controller.serverGeneration - 1
        controller.receive(.failed("The FTP server stopped: Software caused connection abort"), from: stale)
        controller.receive(.clientDisconnected("camera"), from: stale)
        XCTAssertTrue(controller.isRunning, "the running server's state is kept")
        XCTAssertTrue(controller.wantsRunning, "the switch stays on")
        XCTAssertNil(controller.errorMessage)

        // A file the old server received is real: still counted.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pass4-\(UUID().uuidString).ARW")
        controller.receive(.fileReceived(name: file.lastPathComponent, size: 10, url: file), from: stale)
        XCTAssertEqual(controller.receivedCount, 1)

        // The running server's own failure still stops it.
        controller.receive(.failed("The FTP server stopped: test"), from: controller.serverGeneration)
        XCTAssertFalse(controller.isRunning)
        XCTAssertEqual(controller.errorMessage, "The FTP server stopped: test")
    }

    // MARK: 4. Expired import time is not asked for again while the app is away

    func testAfterIOSEndsTheImportsBackgroundTimeNoneIsAskedForUntilTheAppIsBack() {
        let activity = ImportBackgroundActivity(work: BackgroundWork(kind: .importing, scheduler: nil, isAppActive: { false }))
        var expiries: [@MainActor () -> Void] = []
        var names: [String] = []
        activity.beginTask = { name, expired in
            names.append(name)
            expiries.append(expired)
            return UIBackgroundTaskIdentifier(rawValue: 500 + names.count)
        }
        activity.endTask = { _ in }
        var active = false
        activity.isAppActive = { active }
        var paused = 0
        activity.onExpire = { paused += 1 }
        activity.start(title: "Importing from a card", subtitle: "3 items", totalBytes: 300)
        activity.beginItem("A.JPG")
        expiries[0]()
        XCTAssertEqual(paused, 1, "paused cleanly")
        activity.beginItem("A.JPG")  // the in-flight item's afterUnit hop, after the expiry
        activity.beginItem("B.JPG")
        XCTAssertEqual(names, ["Import A.JPG"], "nothing asked for again in that background session")
        active = true
        activity.beginItem("B.JPG")
        XCTAssertEqual(names.last, "Import B.JPG", "back in front: the resumed import takes time again")
        activity.finish(outcome: .paused)
    }

    /// A continued task only submitted keeps nothing running: the item's expiry pauses the import.
    func testAnImportPausesWhenItsContinuedTaskWasNeverLaunched() {
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .importing, scheduler: scheduler, isAppActive: { false },
                                  now: { Date() }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        let activity = ImportBackgroundActivity(work: work)
        var expiries: [@MainActor () -> Void] = []
        activity.beginTask = { _, expired in
            expiries.append(expired)
            return UIBackgroundTaskIdentifier(rawValue: 600 + expiries.count)
        }
        activity.endTask = { _ in }
        var paused = 0
        activity.onExpire = { paused += 1 }
        activity.start(title: "Importing from a card", subtitle: "3 items", totalBytes: 300)
        activity.beginItem("A.JPG")
        expiries[0]()
        XCTAssertEqual(paused, 1)
        activity.finish(outcome: .paused)
    }

    // MARK: 5. Results sync takes its background time inside the notification

    func testResultsSyncBeginsBackgroundTimeBeforeDidEnterBackgroundReturns() async {
        var kept = 0
        let coordinator = ResultsSyncCoordinator(makeTransport: { nil }, enabled: { true },
                                                 keepAlive: { kept += 1; return {} },
                                                 writtenDefaults: UserDefaults(suiteName: "pass4-sync-\(UUID().uuidString)")!)
        let center = NotificationCenter()
        coordinator.start(center: center)
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(kept, 1, "begun before the notification returned, not after a hop to the main actor")
        await coordinator.untilIdle()
    }

    // MARK: 6. The story export stops in the background and starts again on return

    func testGPUWorkStopsWhenTheAppLeavesAndStartsAgainWhenItIsBack() {
        var active = true
        let work = ForegroundOnlyWork(isAppActive: { active })
        var stops = 0, restarts = 0
        work.begin(stop: { stops += 1 }, restart: { restarts += 1 })
        active = false
        work.appEnteredBackground()
        XCTAssertEqual(stops, 1)
        XCTAssertTrue(work.stoppedForBackground, "ends as paused, not failed")
        work.ended()  // the export task returned, the app still away
        XCTAssertEqual(work.state, .paused)
        XCTAssertEqual(restarts, 0, "nothing starts in the background")
        active = true
        work.appBecameActive()
        XCTAssertEqual(restarts, 1)
        XCTAssertEqual(work.state, .idle)
        work.appBecameActive()
        XCTAssertEqual(restarts, 1, "once")
    }

    func testGPUWorkStoppedJustBeforeTheReturnStartsAgainWhenItsTaskEnds() {
        var active = false
        let work = ForegroundOnlyWork(isAppActive: { active })
        var restarts = 0
        work.begin(stop: {}, restart: { restarts += 1 })
        work.appEnteredBackground()
        active = true
        work.appBecameActive()  // back before the stopped export returned
        XCTAssertEqual(restarts, 0, "never two at once")
        work.ended()
        XCTAssertEqual(restarts, 1)
    }

    func testOnlyTheGPUPartIsStoppedAndACancelIsNeverRestarted() {
        let work = ForegroundOnlyWork(isAppActive: { false })
        var stops = 0, restarts = 0
        work.begin(stop: { stops += 1 }, restart: { restarts += 1 })
        work.leftGPUPart()  // adding to Photos goes on in the background
        work.appEnteredBackground()
        XCTAssertEqual(stops, 0)
        XCTAssertFalse(work.stoppedForBackground)

        work.begin(stop: { stops += 1 }, restart: { restarts += 1 })
        work.appEnteredBackground()
        work.ended()
        work.cancel()  // the person's Cancel while paused
        work.appBecameActive()
        XCTAssertEqual(restarts, 0)
    }

    // MARK: 7. No GPU in the background

    /// In the background the subject mask is made from Vision's instance map here (white wherever any instance
    /// is), stretched to the photo, instead of Vision's GPU upscale.
    func testTheBackgroundSubjectMaskComesFromTheInstanceMap() throws {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 4, 2, kCVPixelFormatType_OneComponent8, nil, &buffer)
        let labels = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(labels, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(labels)).assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(labels)
        let values: [[UInt8]] = [[0, 1, 2, 0], [0, 0, 3, 0]]
        for y in 0..<2 { for x in 0..<4 { base[y * row + x] = values[y][x] } }
        CVPixelBufferUnlockBaseAddress(labels, [])

        XCTAssertEqual(PhotoEditAIMaskFinder.instancesMask(labels, size: CGSize(width: 8, height: 4)).extent,
                       CGRect(x: 0, y: 0, width: 8, height: 4), "stretched to the photo")
        let mask = PhotoEditAIMaskFinder.instancesMask(labels, size: CGSize(width: 4, height: 2))
        let context = CIContext(options: [.useSoftwareRenderer: true, .workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var pixels = [UInt8](repeating: 0, count: 4 * 2 * 4)
        context.render(mask, toBitmap: &pixels, rowBytes: 4 * 4, bounds: CGRect(x: 0, y: 0, width: 4, height: 2), format: .RGBA8, colorSpace: nil)
        // Rendered rows run top to bottom, as the buffer's.
        for y in 0..<2 {
            for x in 0..<4 {
                let red = pixels[(y * 4 + x) * 4]
                if values[y][x] > 0 {
                    XCTAssertGreaterThan(red, 225, "instance at \(x),\(y) is white")
                } else {
                    XCTAssertLessThan(red, 30, "background at \(x),\(y) stays black")
                }
            }
        }
    }

    func testTheSubjectQualityModelNeverAsksForTheGPU() {
        XCTAssertEqual(CoreMLSubjectQualityScorer.configuration().computeUnits, .cpuAndNeuralEngine)
    }

    // MARK: 8. Auto-Transfer holds background time until its camera clean-up is done

    func testAutoTransferHoldsBackgroundTimeFromLeavingUntilItsRunHasEnded() async {
        let defaults = UserDefaults.standard
        let savedMode = defaults.object(forKey: AutoTransferSettings.modeKey)
        defaults.set(AutoTransferMode.standard.rawValue, forKey: AutoTransferSettings.modeKey)
        defer {
            if let savedMode { defaults.set(savedMode, forKey: AutoTransferSettings.modeKey) } else { defaults.removeObject(forKey: AutoTransferSettings.modeKey) }
        }
        let coordinator = AutoTransferCoordinator(camera: .olympus)
        coordinator.start(trigger: "test")
        XCTAssertTrue(coordinator.isRunning)
        coordinator.stopAfterCurrentFile()  // didEnterBackground
        XCTAssertTrue(coordinator.holdsWindDownTime, "taken inside the notification")
        await waitUntil { !coordinator.isRunning }
        XCTAssertFalse(coordinator.isRunning)
        XCTAssertFalse(coordinator.holdsWindDownTime, "handed back once the run (and its clean-up) ended")
        XCTAssertEqual(ended.count, begun.count)
    }

    // MARK: Crash audit, December 2026

    private final class LockedIDs: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int] = []
        func add(_ value: Int) { lock.withLock { values.append(value) } }
        var all: [Int] { lock.withLock { values } }
    }

    /// With no background time left, iOS calls the expiry handler before beginBackgroundTask returns: the handler's
    /// end comes before `start`. The identifier is handed back as soon as it is known. Before, it was stored and
    /// held until the decisions or results write finished, after iOS had ended it.
    func testAnExpiryBeforeTheTaskIsKnownIsHandedBackAtOnce() {
        let ended = LockedIDs()
        let task = CullDecisionStore.KeepAliveTask(endTask: { ended.add($0.rawValue) })
        task.end()  // the expiry handler, inside beginBackgroundTask
        task.start(UIBackgroundTaskIdentifier(rawValue: 77))
        XCTAssertEqual(ended.all, [77], "handed back at once")
        task.end()  // the write's own end, later
        XCTAssertEqual(ended.all, [77], "once")

        let normal = CullDecisionStore.KeepAliveTask(endTask: { ended.add($0.rawValue) })
        normal.start(UIBackgroundTaskIdentifier(rawValue: 78))
        XCTAssertEqual(ended.all, [77], "an ordinary start holds the time")
        normal.end()
        XCTAssertEqual(ended.all, [77, 78])
    }

    /// A photo save drawn on the GPU while the app left the screen is drawn again, whole, on the processor before
    /// anything is kept (iOS refuses GPU work in the background: an error, or a black or partial image).
    func testASaveDrawnOnTheGPUWhileTheAppLeftIsDrawnAgainOnTheProcessor() throws {
        BackgroundCompute.set(background: false)
        let gpu = CIContext(options: [.name: "test GPU"])
        let processor = CIContext(options: [.useSoftwareRenderer: true, .name: "test CPU"])
        func name(_ context: CIContext) -> String { context === gpu ? "gpu" : "processor" }
        func leaveAndReturn() {
            BackgroundCompute.set(background: true)
            BackgroundCompute.set(background: false)
        }
        var used: [String] = []
        try PhotoEditExporter.drawnSafely(gpu: gpu, processor: processor) { context in
            used.append(name(context))
            if context === gpu { leaveAndReturn() }  // no error, but the image cannot be trusted
        }
        XCTAssertEqual(used, ["gpu", "processor"])

        used = []
        try PhotoEditExporter.drawnSafely(gpu: gpu, processor: processor) { context in
            used.append(name(context))
            if context === gpu {
                leaveAndReturn()
                throw CocoaError(.fileWriteUnknown)  // the GPU refused
            }
        }
        XCTAssertEqual(used, ["gpu", "processor"], "drawn again, not failed")

        used = []
        try PhotoEditExporter.drawnSafely(gpu: gpu, processor: processor) { used.append(name($0)) }
        XCTAssertEqual(used, ["gpu"], "in front all along: drawn once")
        XCTAssertThrowsError(try PhotoEditExporter.drawnSafely(gpu: gpu, processor: processor) { _ in
            throw CocoaError(.fileWriteUnknown)
        }, "a failure with the app in front is a real failure")

        BackgroundCompute.set(background: true)
        used = []
        try PhotoEditExporter.drawnSafely(gpu: gpu, processor: processor) { used.append(name($0)) }
        XCTAssertEqual(used, ["processor"], "in the background only the processor")
    }
}
