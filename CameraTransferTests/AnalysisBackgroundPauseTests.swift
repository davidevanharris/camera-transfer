import XCTest
import UIKit
@testable import CameraTransfer

/// Leaving the app stops photo analysis inside a short grace period, lets the big images go, and the analysis
/// goes on when the app is back, without measuring a saved frame again. The lifecycle is driven through the
/// session's own notification centre and its `appInBackground` hook, never by the clock. Synthetic data only.
@MainActor
final class AnalysisBackgroundPauseTests: XCTestCase {
    private var folder: URL!
    private var started: [CullSessionModel] = []

    override func setUp() {
        super.setUp()
        folder = CullTestSupport.temporaryDirectory()
        GentleScroll.shared.reset()
    }

    override func tearDown() {
        for model in started { model.close() }
        started = []
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    // MARK: Helpers

    /// Whether the test says the app is in the background now.
    private final class SceneBox { var background = false }

    /// Counts grace periods begun and ended, and keeps the expiry handler so the test can fire it.
    private final class GraceLog {
        var begun = 0
        var ended: [UIBackgroundTaskIdentifier] = []
        var expire: (@MainActor () -> Void)?
        var onEnd: (() -> Void)?
        var next = 1

        @MainActor var grace: BackgroundGracePeriod {
            BackgroundGracePeriod(begin: { [unowned self] _, expired in
                begun += 1
                expire = expired
                defer { next += 1 }
                return UIBackgroundTaskIdentifier(rawValue: next)
            }, end: { [unowned self] identifier in
                ended.append(identifier)
                onEnd?()
            })
        }
    }

    /// Measures frames until `close()`; from then on every frame waits until `open()` (frames "in flight" when the
    /// app leaves). Counts every call.
    private final class GateAnalyzer: FrameAnalyzing, @unchecked Sendable {
        private let condition = NSCondition()
        private var closed = false
        private(set) var calls = 0
        var onWaiting: (() -> Void)?

        func close() { condition.lock(); closed = true; condition.unlock() }

        func open() {
            condition.lock()
            closed = false
            condition.broadcast()
            condition.unlock()
        }

        var callCount: Int {
            condition.lock(); defer { condition.unlock() }
            return calls
        }

        func analyze(_ image: CullLoadedImage, config: CullConfig) throws -> FrameAnalysis {
            condition.lock()
            calls += 1
            let waits = closed
            condition.unlock()
            if waits { onWaiting?() }
            condition.lock()
            while closed { condition.wait() }
            condition.unlock()
            var analysis = FrameAnalysis()
            analysis.subjectSharpness = 0.5
            return analysis
        }
    }

    private struct Rig {
        let model: CullSessionModel
        let center: NotificationCenter
        let scene: SceneBox
        let grace: GraceLog
        let cache: CullAnalysisCache
        var imageReleases: () -> Int
    }

    private func makeRig(analyzer: FrameAnalyzing) -> Rig {
        let center = NotificationCenter()
        let cache = CullAnalysisCache(directory: folder)
        let defaults = UserDefaults(suiteName: "bg-pause-\(UUID().uuidString)")!
        let model = CullSessionModel(analyzer: analyzer, cache: cache,
                                     decisionStore: CullDecisionStore(directory: folder),
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder),
                                     lifecycle: center)
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        let scene = SceneBox()
        model.appInBackground = { scene.background }
        let grace = GraceLog()
        model.windDown = AnalysisWindDown(grace: grace.grace)
        final class Counter { var value = 0 }
        let releases = Counter()
        model.releaseImagesInBackground = { releases.value += 1 }
        started.append(model)
        return Rig(model: model, center: center, scene: scene, grace: grace, cache: cache, imageReleases: { releases.value })
    }

    /// `bursts` bursts of five frames, 0.1 s apart, ten minutes between bursts.
    private func bursts(_ count: Int) -> [CullItem] {
        var list: [CullItem] = []
        for b in 0..<count {
            for f in 0..<5 {
                list.append(CullTestSupport.item("B\(b)F\(f)", time: 1_700_000_000 + Double(b) * 600 + Double(f) * 0.1))
            }
        }
        return list
    }

    private func leave(_ rig: Rig) {
        rig.scene.background = true
        rig.center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    private func comeBack(_ rig: Rig) {
        rig.scene.background = false
        rig.center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    // MARK: The reported case: analysis running when the person leaves the app

    func testLeavingStopsTheRunInsideOneGracePeriodAndComingBackFinishesWithoutMeasuringAgain() async {
        let analyzer = GateAnalyzer()
        let rig = makeRig(analyzer: analyzer)
        let items = bursts(12)
        let waiting = expectation(description: "a frame is in flight")
        waiting.assertForOverFulfill = false
        analyzer.onWaiting = { waiting.fulfill() }
        analyzer.close()
        rig.model.start(FakeCullSource(items: items))
        await fulfillment(of: [waiting], timeout: 10)
        XCTAssertEqual(rig.model.phase, .analysing)

        // The person leaves while frames are being measured.
        let ended = expectation(description: "grace period handed back")
        rig.grace.onEnd = { ended.fulfill() }
        leave(rig)
        XCTAssertEqual(rig.model.phase, .finished)
        XCTAssertTrue(rig.model.pausedInBackground)
        XCTAssertEqual(rig.grace.begun, 1, "one grace period for the wind-down")
        XCTAssertTrue(rig.grace.ended.isEmpty, "held while frames are still in flight")
        XCTAssertEqual(rig.imageReleases(), 1, "the big images go when the app leaves")

        // The frames in flight finish; the grace period is handed back once; nothing new started meanwhile.
        analyzer.open()
        await fulfillment(of: [ended], timeout: 10)
        XCTAssertEqual(rig.grace.ended.count, 1)
        XCTAssertFalse(rig.model.windDown.isHolding)
        let measured = analyzer.callCount
        XCTAssertGreaterThan(measured, 0)
        XCTAssertLessThanOrEqual(measured, CullPipeline.maxConcurrency, "no frame starts while the app is in the background")
        XCTAssertEqual(rig.cache.analyses(forKeys: items.map(\.analysisKey)).count, measured,
                       "every frame that was being measured is saved")

        // iOS's expiry arriving late does nothing more.
        rig.grace.expire?()
        XCTAssertEqual(rig.grace.ended.count, 1)

        // Back in front: the rest is measured, the saved frames are not measured again.
        comeBack(rig)
        XCTAssertFalse(rig.model.pausedInBackground)
        await rig.model.untilWorkEnds()
        XCTAssertEqual(rig.model.phase, .finished)
        XCTAssertEqual(rig.model.analyses.count, items.count)
        XCTAssertEqual(analyzer.callCount, items.count, "every frame measured exactly once")
        XCTAssertFalse(rig.model.analysisIsIncomplete)
    }

    func testComingBackBeforeTheFramesInFlightEndEndsTheWindDownAtOnce() async {
        let analyzer = GateAnalyzer()
        let rig = makeRig(analyzer: analyzer)
        let items = bursts(6)
        let waiting = expectation(description: "a frame is in flight")
        waiting.assertForOverFulfill = false
        analyzer.onWaiting = { waiting.fulfill() }
        analyzer.close()
        rig.model.start(FakeCullSource(items: items))
        await fulfillment(of: [waiting], timeout: 10)

        leave(rig)
        XCTAssertTrue(rig.model.windDown.isHolding)
        // Back in front before the old frames end: the old wind-down ends now, so it cannot end (and let the
        // analyses in memory go) later under the resumed run.
        comeBack(rig)
        XCTAssertFalse(rig.model.windDown.isHolding)
        XCTAssertEqual(rig.grace.ended.count, 1)
        analyzer.open()
        await rig.model.untilWorkEnds()
        XCTAssertEqual(rig.grace.ended.count, 1, "never ended twice")
        XCTAssertTrue(rig.cache.isLoaded, "the analyses the resumed run used are still in memory")
        XCTAssertEqual(rig.model.analyses.count, items.count)
    }

    func testIOSEndingTheGracePeriodFirstHandsItBackOnceAndTheRunStillGoesOnLater() async {
        let analyzer = GateAnalyzer()
        let rig = makeRig(analyzer: analyzer)
        let items = bursts(6)
        let waiting = expectation(description: "a frame is in flight")
        waiting.assertForOverFulfill = false
        analyzer.onWaiting = { waiting.fulfill() }
        analyzer.close()
        rig.model.start(FakeCullSource(items: items))
        await fulfillment(of: [waiting], timeout: 10)

        leave(rig)
        XCTAssertEqual(rig.grace.begun, 1)
        // Time is up before the frames in flight end (the expiry handler runs on the main thread).
        rig.grace.expire?()
        XCTAssertEqual(rig.grace.ended.count, 1, "ended at once on expiry")
        XCTAssertFalse(rig.model.windDown.isHolding)

        // The frames end later (after the app was suspended and woken): nothing is ended twice.
        analyzer.open()
        comeBack(rig)
        await rig.model.untilWorkEnds()
        XCTAssertEqual(rig.grace.ended.count, 1)
        XCTAssertEqual(rig.model.analyses.count, items.count)
        XCTAssertLessThanOrEqual(analyzer.callCount, items.count + CullPipeline.maxConcurrency)
    }

    func testAnalysisNeverStartsWhileTheAppIsInTheBackground() async {
        let analyzer = FakeAnalyzer()
        let rig = makeRig(analyzer: analyzer)
        let items = bursts(4)
        // The source finishes reading after the person left.
        rig.scene.background = true
        rig.model.start(FakeCullSource(items: items))
        await rig.model.untilWorkEnds()
        XCTAssertEqual(analyzer.calls, 0)
        XCTAssertTrue(rig.model.pausedInBackground)
        XCTAssertEqual(rig.model.phase, .finished)

        comeBack(rig)
        await rig.model.untilWorkEnds()
        XCTAssertEqual(analyzer.calls, items.count)
        XCTAssertEqual(rig.model.analyses.count, items.count)
        XCTAssertFalse(rig.model.pausedInBackground)
    }

    func testLeavingWithNothingRunningAsksForNoGracePeriodButStillLetsImagesGo() async {
        let rig = makeRig(analyzer: FakeAnalyzer())
        rig.model.start(FakeCullSource(items: bursts(2)))
        await rig.model.untilWorkEnds()
        XCTAssertEqual(rig.model.phase, .finished)

        leave(rig)
        XCTAssertEqual(rig.grace.begun, 0)
        XCTAssertEqual(rig.imageReleases(), 1)
        XCTAssertFalse(rig.model.pausedInBackground)
        comeBack(rig)
        XCTAssertFalse(rig.model.isRunning, "nothing to resume")
    }

    func testObserversStopWhenTheirHolderGoesAway() {
        let center = NotificationCenter()
        var calls = 0
        var observers: NotificationObservers? = NotificationObservers(center: center, [
            (UIApplication.didEnterBackgroundNotification, { calls += 1 }),
        ])
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(calls, 1, "runs at once when posted on the main thread")
        XCTAssertNotNil(observers)
        observers = nil
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(calls, 1, "removed with their holder")
    }

    // MARK: Wind-down (the grace period itself)

    func testWindDownEndsOnceWhenTheWorkEnds() async {
        let grace = GraceLog()
        let windDown = AnalysisWindDown(grace: grace.grace)
        var finished = 0
        let ended = expectation(description: "ended")
        grace.onEnd = { ended.fulfill() }
        let work = Task<Void, Never> { await Task.yield() }
        windDown.start(waitingFor: work) { _ in finished += 1 }
        XCTAssertTrue(windDown.isHolding)
        await fulfillment(of: [ended], timeout: 5)
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(grace.ended.count, 1)
        grace.expire?()
        windDown.complete()
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(grace.ended.count, 1)
    }

    func testANewWindDownFinishesTheOneStillUnderWay() async {
        let grace = GraceLog()
        let windDown = AnalysisWindDown(grace: grace.grace)
        var finished: [String] = []
        let never = Task<Void, Never> { try? await Task.sleep(nanoseconds: 60_000_000_000) }
        defer { never.cancel() }
        windDown.start(waitingFor: never) { _ in finished.append("first") }
        let firstExpiry = grace.expire
        windDown.start(waitingFor: nil) { _ in finished.append("second") }
        XCTAssertEqual(finished.first, "first", "the earlier one is finished before the next starts")
        XCTAssertEqual(grace.ended.map(\.rawValue).first, 1)
        // The earlier expiry firing late does not end the newer grace period.
        firstExpiry?()
        XCTAssertEqual(grace.ended.count, 1)
        windDown.complete()
        XCTAssertEqual(finished, ["first", "second"])
        XCTAssertEqual(grace.ended.map(\.rawValue), [1, 2])
    }

    func testNoGracePeriodFromIOSStillFinishes() async {
        let windDown = AnalysisWindDown(grace: BackgroundGracePeriod(begin: { _, _ in .invalid }, end: { _ in
            XCTFail("an invalid grace period is never ended")
        }))
        var finished = 0
        windDown.start(waitingFor: nil) { _ in finished += 1 }
        XCTAssertFalse(windDown.isHolding)
        windDown.complete()
        XCTAssertEqual(finished, 1)
    }

    func testComingBackSupersedesTheWindDownSoALateEndCannotLetMemoryGo() async {
        let grace = GraceLog()
        let windDown = AnalysisWindDown(grace: grace.grace)
        var calls: [Bool] = []
        let gate = AsyncStream<Void>.makeStream()
        let work = Task<Void, Never> { for await _ in gate.stream { break } }
        windDown.start(waitingFor: work) { superseded in calls.append(superseded) }
        let lateExpiry = grace.expire
        windDown.supersede()
        XCTAssertEqual(calls, [true], "ends at once, told that a newer run may be under way")
        XCTAssertFalse(windDown.isHolding, "the grace period is handed back on return")
        XCTAssertEqual(grace.ended.count, 1)
        // The old work ending later, and iOS's expiry arriving late, do nothing more.
        gate.continuation.yield()
        gate.continuation.finish()
        await work.value
        for _ in 0..<5 { await Task.yield() }
        lateExpiry?()
        windDown.complete()
        XCTAssertEqual(calls, [true])
        XCTAssertEqual(grace.ended.count, 1)
    }

    func testSupersedingWithNoWindDownDoesNothing() {
        let grace = GraceLog()
        let windDown = AnalysisWindDown(grace: grace.grace)
        windDown.supersede()
        XCTAssertTrue(grace.ended.isEmpty)
        var calls: [Bool] = []
        windDown.start(waitingFor: nil) { calls.append($0) }
        windDown.complete()
        XCTAssertEqual(calls, [false], "a wind-down that ends normally may let memory go")
    }

    // MARK: Coming back to the same burst and frame after iOS ended the app

    func testTheFrameOnScreenIsSavedWhenLeavingAndOpenedAgainAfterARelaunch() async {
        let store = CullLastSourceStore(directory: folder)
        let rig = makeRig(analyzer: FakeAnalyzer())
        rig.model.lastSourceStore = store
        let items = bursts(3)
        rig.model.start(FakeCullSource(items: items))
        await rig.model.untilWorkEnds()
        guard let burst = rig.model.visibleBursts.dropFirst().first else { return XCTFail("no second burst") }
        rig.model.selectedBurstID = burst.id
        rig.model.rememberOpenBurst()
        let frame = burst.frameIDs[3]
        rig.model.rememberOpenFrame(frame)
        leave(rig)
        let saved = store.load()
        XCTAssertEqual(saved?.openBurst, burst.id.rawValue)
        XCTAssertEqual(saved?.openFrame, frame.rawValue)

        // The relaunch: a new session opens the same source on that burst, and the review on that frame (once).
        let next = makeRig(analyzer: FakeAnalyzer())
        next.model.start(FakeCullSource(items: items), openBurst: saved?.openBurst.map { CullContentID(rawValue: $0) },
                         openFrame: saved?.openFrame.map { CullContentID(rawValue: $0) })
        await next.model.untilWorkEnds()
        XCTAssertEqual(next.model.selectedBurstID, burst.id)
        guard let reopened = next.model.burst(burst.id) else { return XCTFail("burst not found") }
        XCTAssertEqual(next.model.takeRestoredFrame(in: reopened), frame)
        XCTAssertNil(next.model.takeRestoredFrame(in: reopened), "used once")
    }

    func testAFrameOfAnotherBurstIsNotSaved() async {
        let store = CullLastSourceStore(directory: folder)
        let rig = makeRig(analyzer: FakeAnalyzer())
        rig.model.lastSourceStore = store
        rig.model.start(FakeCullSource(items: bursts(2)))
        await rig.model.untilWorkEnds()
        let list = rig.model.visibleBursts
        XCTAssertEqual(list.count, 2)
        rig.model.selectedBurstID = list[0].id
        rig.model.rememberOpenFrame(list[1].frameIDs[2])
        XCTAssertNil(rig.model.openFrameToSave)
        leave(rig)
        XCTAssertNil(store.load()?.openFrame)
    }

    func testLastSourceStoreKeepsTheFrameUntilAnotherBurstOrClose() {
        let store = CullLastSourceStore(directory: folder)
        store.save(CullLastSource(kind: .library, openBurst: "burst-a"))
        store.updateOpenFrame("frame-3")
        XCTAssertEqual(store.load()?.openFrame, "frame-3")
        store.updateOpenBurst("burst-b")
        XCTAssertNil(store.load()?.openFrame, "another burst: the old frame does not apply")
        store.updateOpenFrame("frame-1")
        store.markClosed()
        store.updateOpenFrame("frame-2")
        XCTAssertNil(store.load()?.openFrame, "nothing is reopened after Close")
    }

    func testARecordSavedBeforeFramesWereSavedStillLoads() throws {
        let store = CullLastSourceStore(directory: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let older = #"{"kind":"library","excludeFavorites":false,"openBurst":"burst-a","savedAt":0}"#
        try Data(older.utf8).write(to: store.fileURL)
        XCTAssertEqual(store.load()?.openBurst, "burst-a")
        XCTAssertNil(store.load()?.openFrame)
    }

    // MARK: No continued task for photo analysis

    func testPhotoAnalysisNoLongerAsksForAContinuedTask() {
        let work = BackgroundWork.inAppOnly(kind: .cullingAnalysis)
        XCTAssertEqual(work.surface, .liveActivity)
        XCTAssertFalse(work.isActive)
    }
}
