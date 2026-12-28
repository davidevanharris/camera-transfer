import XCTest
import UIKit
import Vision
@testable import CameraTransfer

/// Leaving the app, pass 3: expired background time is handed back at once on the thread iOS calls (never after
/// a hop to a busy main actor), nothing asks for the GPU once the app has left the screen, the overnight run
/// reports only what is true, and Library Analysis notices leaving the app without its screen. Synthetic data.
@MainActor
final class LeaveAppPass3Tests: XCTestCase {
    private var savedBegin: ((String, @escaping () -> Void) -> UIBackgroundTaskIdentifier)!
    private var savedEnd: ((UIBackgroundTaskIdentifier) -> Void)!
    private var savedBackground = false
    /// Expiry handlers given to the fake UIKit, by identifier; and the identifiers ended, in order.
    private var handlers: [UIBackgroundTaskIdentifier: () -> Void] = [:]
    private var ended: [UIBackgroundTaskIdentifier] = []
    private var events: [String] = []
    private var nextID = 900

    override func setUp() {
        super.setUp()
        savedBegin = GraceTime.systemBegin
        savedEnd = GraceTime.systemEnd
        savedBackground = BackgroundCompute.isBackground
        GraceTime.systemBegin = { [unowned self] _, handler in
            nextID += 1
            let id = UIBackgroundTaskIdentifier(rawValue: nextID)
            handlers[id] = handler
            return id
        }
        GraceTime.systemEnd = { [unowned self] id in
            ended.append(id)
            events.append("ended")
        }
    }

    override func tearDown() {
        GraceTime.systemBegin = savedBegin
        GraceTime.systemEnd = savedEnd
        BackgroundCompute.set(background: savedBackground)
        super.tearDown()
    }

    // MARK: Expiration handlers (outside review B10)

    private final class FakeContinuedHandle: ContinuedTaskHandle, @unchecked Sendable {
        let lock = NSLock()
        var completions: [Bool] = []
        func setProgress(completed: Int64, total: Int64) {}
        func updateTitle(_ title: String, subtitle: String) {}
        func complete(success: Bool) { lock.withLock { completions.append(success) } }
    }

    /// The continued task is completed inside the expiration handler, before it returns; the job's own
    /// bookkeeping follows on the main actor. Before, completion waited for a hop to the main actor.
    func testAnExpiredContinuedTaskIsCompletedBeforeTheHandlerReturns() async throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("continued tasks start with iOS 26") }
        let handle = FakeContinuedHandle()
        let bookkeeping = expectation(description: "bookkeeping on the main actor")
        let handler = SystemContinuedTaskScheduler.expirationHandler(for: handle) { _ in bookkeeping.fulfill() }
        handler()
        XCTAssertEqual(handle.lock.withLock { handle.completions }, [true], "completed at once, on this thread")
        await fulfillment(of: [bookkeeping], timeout: 10)
    }

    /// iOS's expiry hands the time back first, then the owner's cleanup runs; the owner's own end later does nothing.
    func testExpiredGraceTimeIsHandedBackBeforeTheCleanupAndOnlyOnce() {
        var id = UIBackgroundTaskIdentifier.invalid
        id = GraceTime.begin("test") { [unowned self] in
            events.append("cleanup")
            GraceTime.end(id)  // the owner's own end in its cleanup
        }
        handlers[id]?()
        XCTAssertEqual(events, ["ended", "cleanup"])
        XCTAssertEqual(ended, [id])
        XCTAssertEqual(GraceTime.heldCount, 0)
    }

    /// The analysis wind-down's owner is gone when iOS ends the time: the time is still handed back (before, the
    /// expiry closure returned early and iOS ended the app for holding it).
    func testGraceTimeIsHandedBackEvenWhenTheWindDownIsGone() {
        var windDown: AnalysisWindDown? = AnalysisWindDown(grace: .system)
        let neverEnds = Task<Void, Never> { try? await Task.sleep(nanoseconds: 60_000_000_000) }
        defer { neverEnds.cancel() }
        windDown?.start(waitingFor: neverEnds) { _ in }
        XCTAssertEqual(handlers.count, 1, "the wind-down holds background time")
        windDown = nil
        handlers.values.first?()
        XCTAssertEqual(ended.count, 1, "handed back although its owner is gone")
    }

    /// The decisions write finished on its queue and asked the main queue to hand the time back; iOS's expiry
    /// came first on the main thread: it must hand it back itself, before returning. Before, the write had
    /// already taken the identifier, so the expiry handler ended nothing.
    func testAnExpiryAfterTheWriteFinishedButBeforeItsHopStillEndsTheTask() {
        let ended = LockedList()
        let task = CullDecisionStore.KeepAliveTask(endTask: { ended.add($0.rawValue) })
        task.start(UIBackgroundTaskIdentifier(rawValue: 31))
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            task.end()  // the write queue
            done.signal()
        }
        done.wait()  // the main thread is busy here, so the write's hop cannot have run
        task.end()   // iOS's expiry handler, on the main thread
        XCTAssertEqual(ended.all, [31], "ended before the expiry handler returns")
        let hop = expectation(description: "the write's hop")
        DispatchQueue.main.async { hop.fulfill() }
        wait(for: [hop], timeout: 10)
        XCTAssertEqual(ended.all, [31], "and not a second time")
    }

    private final class LockedList: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int] = []
        func add(_ value: Int) { lock.withLock { values.append(value) } }
        var all: [Int] { lock.withLock { values } }
    }

    // MARK: No GPU after leaving the app

    /// The app's background flag is watched from launch (the test host launched the app), not only once some
    /// job began.
    func testTheBackgroundFlagIsWatchedFromLaunch() {
        XCTAssertTrue(BackgroundCompute.isStarted)
    }

    /// In the background every stage of a Vision request is put on the CPU, also for requests that read the
    /// compute-device choice rather than the old flag.
    func testVisionRequestsRunOnTheCPUOnlyInTheBackground() throws {
        BackgroundCompute.set(background: true)
        let faces = VNDetectFaceRectanglesRequest()
        let mask = VNGenerateForegroundInstanceMaskRequest()
        let image = try XCTUnwrap(Self.blankImage())
        try? VNImageRequestHandler(cgImage: image, options: [:]).performBackgroundSafe([faces, mask])
        XCTAssertTrue(faces.runsOnCPUOnly)
        XCTAssertTrue(mask.runsOnCPUOnly)

        BackgroundCompute.set(background: false)
        let inFront = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).performBackgroundSafe([inFront])
        XCTAssertFalse(inFront.usesCPUOnly, "in front the GPU stays allowed")
    }

    /// The photo editor and the video frame renderer draw with a CPU context once the app has left the screen
    /// (a save or export still under way goes on there).
    func testEditorContextsAreCPUOnesInTheBackground() {
        let photo = PhotoEditRenderService()
        let video = EditorFrameRenderer()
        BackgroundCompute.set(background: false)
        let photoFront = photo.context, exportFront = photo.exportContext, videoFront = video.context
        BackgroundCompute.set(background: true)
        XCTAssertFalse(photo.context === photoFront)
        XCTAssertFalse(photo.exportContext === exportFront)
        XCTAssertFalse(video.context === videoFront)
        BackgroundCompute.set(background: false)
        XCTAssertTrue(photo.context === photoFront, "the GPU context again in front")
    }

    private static func blankImage() -> CGImage? {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(gray: 0.5, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return context?.makeImage()
    }

    // MARK: Overnight analysis reports only what is true

    private final class NightTask: NightTaskHandle, @unchecked Sendable {
        let lock = NSLock()
        var expirationHandler: (() -> Void)?
        var completions: [Bool] = []
        func setTaskCompleted(success: Bool) { lock.withLock { completions.append(success) } }
    }

    private final class NightScheduler: NightTaskScheduling, @unchecked Sendable {
        func submit(identifier: String, earliestBegin: Date) throws {}
        func cancel(identifier: String) {}
    }

    /// Work that finishes its last step after iOS ended the task and says nothing stopped it.
    private struct LateWork: NightWorking {
        let gate: Gate
        final class Gate: @unchecked Sendable {
            let lock = NSLock()
            var started = false
            var released = false
        }
        func run(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> NightRunSummary {
            gate.lock.withLock { gate.started = true }
            while !gate.lock.withLock({ gate.released }) { try? await Task.sleep(nanoseconds: 2_000_000) }
            return NightRunSummary(finishedAt: Date(), analysed: 16, days: 1, photosToReview: 16)
        }
    }

    private final class Summaries: @unchecked Sendable {
        let lock = NSLock()
        var all: [NightRunSummary] = []
    }

    func testANightIOSEndedIsReportedAsEndedByIOSAndCompletedAtOnce() async {
        let gate = LateWork.Gate()
        let summaries = Summaries()
        let controller = NightRunController(identifier: "x", scheduler: NightScheduler(), work: LateWork(gate: gate),
                                            isEnabled: { true }, now: { Date() },
                                            finished: { summary in summaries.lock.withLock { summaries.all.append(summary) } })
        let task = NightTask()
        let job = controller.handle(task)
        while !gate.lock.withLock({ gate.started }) { try? await Task.sleep(nanoseconds: 2_000_000) }
        task.expirationHandler?()
        XCTAssertEqual(task.lock.withLock { task.completions }, [false], "completed inside the expiration handler")
        gate.lock.withLock { gate.released = true }
        await job.value
        XCTAssertEqual(summaries.lock.withLock { summaries.all.map(\.stopReason) }, [.expired],
                       "never reported as a night that ended by itself")
        XCTAssertEqual(task.completions, [false], "completed once")
    }

    // MARK: Library Analysis notices leaving the app without its screen

    func testLibraryAnalysisHoldsBackgroundTimeWhenTheAppLeavesWithoutItsScreen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pass3-la-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 30))
        let analyzer = LAFakeAnalyzer()
        let release = LateWork.Gate()
        analyzer.beforeAnalyse = { _ in
            while !release.lock.withLock({ release.released }) { Thread.sleep(forTimeInterval: 0.005) }
        }
        let runner = LibraryAnalysisRunner(store: LibraryAnalysisStore(directory: directory),
                                           runStore: LibraryAnalysisRunStore(directory: directory)) { store, runStore in
            LibraryAnalysisEngine(library: library, analyzer: analyzer, store: store, runStore: runStore,
                                  conditions: LAFakeConditions(), clock: LAFakeClock())
        }
        runner.log = { _ in }
        let center = NotificationCenter()
        let model = LibraryAnalysisModel(runner: runner, center: center)
        let run = runner.start()
        for _ in 0..<500 where !runner.isRunning { try await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertTrue(runner.isRunning, "set-up: a run goes on, its screen closed")

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(handlers.count, 1, "leaving the app holds background time for the run")
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(ended.count, 1, "and hands it back on return")

        runner.pauseByUser()
        release.lock.withLock { release.released = true }
        _ = await run.value
        withExtendedLifetime(model) {}
    }

    /// Review 1228 night-library-07: a run the background processing task started (the app opened and left again
    /// meanwhile) took the short background time too, and its expiry stopped the run the task was holding.
    func testLibraryAnalysisLeavesAProcessingTaskRunToThatTask() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pass3-la-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 30))
        let analyzer = LAFakeAnalyzer()
        let release = LateWork.Gate()
        analyzer.beforeAnalyse = { _ in
            while !release.lock.withLock({ release.released }) { Thread.sleep(forTimeInterval: 0.005) }
        }
        let runner = LibraryAnalysisRunner(store: LibraryAnalysisStore(directory: directory),
                                           runStore: LibraryAnalysisRunStore(directory: directory)) { store, runStore in
            LibraryAnalysisEngine(library: library, analyzer: analyzer, store: store, runStore: runStore,
                                  conditions: LAFakeConditions(), clock: LAFakeClock())
        }
        runner.log = { _ in }
        let center = NotificationCenter()
        let model = LibraryAnalysisModel(runner: runner, center: center)
        let run = runner.start(heldBySystemTask: true)
        for _ in 0..<500 where !runner.isRunning { try await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertTrue(runner.isRunning, "set-up: the processing task's run goes on")
        XCTAssertTrue(runner.isHeldBySystemTask)

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(handlers.count, 0, "no short background time whose expiry would stop the task's run")

        runner.pauseByUser()
        release.lock.withLock { release.released = true }
        _ = await run.value
        XCTAssertFalse(runner.isHeldBySystemTask)
        withExtendedLifetime(model) {}
    }
}

/// Group photos: a passer-by much closer to the camera than the group, in a few frames of the burst, does not make
/// the group count as bystanders there. One-person bursts are judged as before. Synthetic face measurements only.
final class GroupPasserByTests: XCTestCase {
    private let config = CullConfig()
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "passer\(n)") }

    private func person(_ x: Double, height: Double = 0.1, good: Bool = true) -> CullFace {
        var face = CullFace(box: NormRect(x: x, y: 0.3, width: height * 0.75, height: height), quality: 0.6,
                            smiling: good, eyeClosed: !good, eyeAspect: good ? 0.3 : 0.05, sharpness: 1)
        face.yaw = good ? 0 : 0.8
        face.pitch = 0
        return face
    }

    /// Ten frames of `subjects`; in frames 3...5 a much larger face (four times the height) passes close to the camera.
    private func burst(_ subjects: [CullFace], passerIn frames: ClosedRange<Int> = 3...5) -> [CullContentID: [CullFace]] {
        var faces: [CullContentID: [CullFace]] = [:]
        for n in 0..<10 {
            faces[id(n)] = subjects + (frames.contains(n) ? [person(0.6, height: 0.4, good: false)] : [])
        }
        return faces
    }

    func testAPasserByCloseToTheCameraDoesNotMakeTheGroupBystanders() {
        let faces = burst([person(0.2), person(0.4)])
        let result = CullPeopleScoring.bonuses(faces, frameCount: 10, config: config)
        let withPasser = result[id(4)], without = result[id(0)]
        XCTAssertEqual(withPasser?.why.group?.counted, 2, "the two people of the group are judged in that frame")
        XCTAssertEqual(withPasser?.why.group?.missing, 0)
        XCTAssertEqual(withPasser?.why.group?.everyone, true)
        XCTAssertEqual(withPasser?.bonus ?? 0, without?.bonus ?? -1, accuracy: 1e-9,
                       "the passer-by neither helps nor hurts the frame")
    }

    func testAFacePresentInMostFramesIsASubjectWhateverItsSize() {
        // The large face is there in every frame: it is the subject, the small ones far behind are bystanders
        // (as before): not a group.
        let faces = burst([person(0.2), person(0.4)], passerIn: 0...9)
        let result = CullPeopleScoring.bonuses(faces, frameCount: 10, config: config)
        XCTAssertNil(result[id(0)]?.why.group)
        XCTAssertNil(result[id(4)]?.why.group)
    }

    func testOnePersonBurstsAreJudgedAsBefore() {
        let faces = burst([person(0.2)])
        let result = CullPeopleScoring.bonuses(faces, frameCount: 10, config: config)
        XCTAssertNil(result[id(4)]?.why.group, "one person and a passer-by is not a group")
        XCTAssertEqual(result[id(4)]?.why.faces, 2, "the passer-by's face is still among the frame's faces, as before")
        let animal = CullPeopleScoring.bonuses(faces, frameCount: 10, config: config, allowGroup: false)
        XCTAssertEqual(animal[id(4)]?.why.faces, 2)
    }

    func testTheRuleNeedsMoreThanTwoFrames() {
        let faces: [CullContentID: [CullFace]] = [id(0): [person(0.2), person(0.4)],
                                                  id(1): [person(0.2), person(0.4), person(0.6, height: 0.4)]]
        XCTAssertEqual(GroupPeople.withoutPassersBy(faces), faces)
    }
}
