import XCTest
import UIKit
@testable import CameraTransfer

/// The analysis run across leaving and returning, stopping, closing and the overnight run: a stopped run never
/// starts again by itself, a run asked for twice runs once, a closed session starts nothing, Best Photos' session
/// and the Cull tab never clear each other's pill, and the overnight run measures photos although the app is not
/// on screen. Driven through the session's own notification centre and hooks, never the clock. Synthetic data.
@MainActor
final class CullLifecycleRunTests: XCTestCase {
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

    private final class SceneBox { var background = false }

    private struct Rig {
        let model: CullSessionModel
        let center: NotificationCenter
        let scene: SceneBox
        let analyzer: FakeAnalyzer
    }

    private func makeRig() -> Rig {
        let center = NotificationCenter()
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "lifecycle-run-\(UUID().uuidString)")!
        let analyzer = FakeAnalyzer()
        let model = CullSessionModel(analyzer: analyzer, cache: CullAnalysisCache(directory: directory),
                                     decisionStore: CullDecisionStore(directory: directory),
                                     burstEditStore: CullBurstEditStore(directory: directory),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: directory),
                                     lifecycle: center)
        model.makeBackgroundWork = { nil }
        model.speciesEnabled = { false }
        let scene = SceneBox()
        model.appInBackground = { scene.background }
        model.windDown = AnalysisWindDown(grace: BackgroundGracePeriod(begin: { _, _ in .invalid }, end: { _ in }))
        model.releaseImagesInBackground = {}
        started.append(model)
        return Rig(model: model, center: center, scene: scene, analyzer: analyzer)
    }

    /// `count` bursts of five frames, 0.1 s apart, ten minutes between bursts.
    private func bursts(_ count: Int, prefix: String = "B") -> [CullItem] {
        var list: [CullItem] = []
        for b in 0..<count {
            for f in 0..<5 {
                list.append(CullTestSupport.item("\(prefix)\(b)F\(f)", time: 1_700_000_000 + Double(b) * 600 + Double(f) * 0.1))
            }
        }
        return list
    }

    private func comeBack(_ rig: Rig) {
        rig.scene.background = false
        rig.center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    /// Lets any task already queued on the main actor run (a run started and orphaned would start here).
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 200_000_000)
        for _ in 0..<20 { await Task.yield() }
    }

    /// A source opened while the app is not on screen: the run waits, paused.
    private func startPausedInBackground(_ rig: Rig, items: [CullItem]) async {
        rig.scene.background = true
        rig.model.start(FakeCullSource(items: items))
        await rig.model.untilWorkEnds()
        XCTAssertTrue(rig.model.pausedInBackground, "set-up: paused because the app is not on screen")
        XCTAssertEqual(rig.analyzer.calls, 0)
    }

    // MARK: Overnight

    /// The overnight run is a background task iOS starts: before, every Best Photos day paused at once and
    /// stayed "Not finished overnight".
    func testOvernightRunMeasuresPhotosAlthoughTheAppIsNotOnScreen() async {
        let rig = makeRig()
        rig.scene.background = true
        rig.model.mayAnalyseInBackground = true
        rig.model.start(FakeCullSource(items: bursts(2)))
        await rig.model.untilWorkEnds()
        XCTAssertFalse(rig.model.pausedInBackground)
        XCTAssertEqual(rig.model.analyses.count, 10, "every photo measured in the background task")
    }

    /// The night ends (Best Photos stops its day) while the day's run is paused: opening the app in the morning
    /// must not start a hidden analysis of last night's day.
    func testStoppingARunPausedInTheBackgroundKeepsItStoppedOnReturn() async {
        let rig = makeRig()
        await startPausedInBackground(rig, items: bursts(2))
        rig.model.cancelAnalysis()
        XCTAssertFalse(rig.model.pausedInBackground, "stopped, not paused")
        comeBack(rig)
        await rig.model.untilWorkEnds()
        await settle()
        XCTAssertFalse(rig.model.isRunning)
        XCTAssertEqual(rig.analyzer.calls, 0, "nothing analysed after the stop")
    }

    /// Outside review #31/B23: the speed of an earlier run stayed for the next one, so its log (and anything
    /// reading the speed) named the old run's frames per second.
    func testASecondRunStartsWithoutTheFirstRunsSpeed() async {
        let rig = makeRig()
        await startPausedInBackground(rig, items: bursts(2))
        rig.model.rate = 42  // the speed an earlier run of this session measured
        comeBack(rig)
        rig.model.continueAnalysis()
        await rig.model.untilWorkEnds()
        await settle()
        XCTAssertEqual(rig.model.analyses.count, 10)
        XCTAssertNotEqual(rig.model.rate, 42, "the run measures its own speed, from nothing")
    }

    // MARK: Starting twice, closing before the start

    /// Back in front and Continue in the same turn: one run, which Pause and leaving the app can reach.
    func testTwoStartsInOneTurnRunTheAnalysisOnce() async {
        let rig = makeRig()
        await startPausedInBackground(rig, items: bursts(2))
        comeBack(rig)
        rig.model.continueAnalysis()
        await rig.model.untilWorkEnds()
        await settle()
        XCTAssertEqual(rig.model.analyses.count, 10)
        XCTAssertEqual(rig.analyzer.calls, 10, "each photo measured once, not by a second, unreachable run")
    }

    /// A run asked for and the session closed before its task began: nothing starts (before, the closed session
    /// said "analysing" and kept the screen awake with no run to end it).
    func testClosingBeforeTheRunBeginsStartsNothing() async {
        let rig = makeRig()
        await startPausedInBackground(rig, items: bursts(2))
        comeBack(rig)
        rig.model.close()
        await settle()
        XCTAssertEqual(rig.model.phase, .idle, "a closed session is not analysing")
        XCTAssertFalse(rig.model.isRunning)
        XCTAssertEqual(rig.analyzer.calls, 0)
    }

    // MARK: The activity pill

    /// Best Photos' session closing (or stopping) must not clear the Cull tab's "Analysis paused".
    func testBestPhotosNeverClearsTheCullTabsPausedPill() async {
        ActivityCenter.shared.end(.cullAnalysis)
        let cull = makeRig()
        await startPausedInBackground(cull, items: bursts(1, prefix: "C"))
        func cullPaused() -> Bool {
            ActivityCenter.shared.reports.values.contains { $0.kind == .cullAnalysis && $0.status == .paused && $0.instance == "" }
        }
        XCTAssertTrue(cullPaused(), "set-up: the Cull tab says paused")

        let best = makeRig()
        _ = BestOfDayModel(session: best.model)
        best.model.start(FakeCullSource(items: bursts(1, prefix: "D")))
        await best.model.untilWorkEnds()
        best.model.cancelAnalysis()
        best.model.close()
        XCTAssertTrue(cullPaused(), "the Cull tab's paused pill is still there")
        cull.model.close()
        XCTAssertFalse(cullPaused())
    }

    // MARK: Best Photos waits for the photos

    func testBestPhotosTreatsAPauseInTheBackgroundAsNotFinished() {
        XCTAssertFalse(BestOfDayModel.photosDone(phase: .finished, pausedInBackground: true),
                       "faces and videos must not start because the app left the screen")
        XCTAssertTrue(BestOfDayModel.photosDone(phase: .finished, pausedInBackground: false))
        XCTAssertFalse(BestOfDayModel.photosDone(phase: .analysing, pausedInBackground: false))
    }
}
