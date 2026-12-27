import XCTest
@testable import CameraTransfer

@MainActor
final class BackgroundPolicyTests: XCTestCase {
    func testContinuationByOSVersion() {
        XCTAssertEqual(BackgroundPolicy.continuation(osMajorVersion: 26, hasScheduler: true), .continuedTask)
        XCTAssertEqual(BackgroundPolicy.continuation(osMajorVersion: 27, hasScheduler: true), .continuedTask)
        XCTAssertEqual(BackgroundPolicy.continuation(osMajorVersion: 18, hasScheduler: false), .suspendsWithApp)
        XCTAssertEqual(BackgroundPolicy.continuation(osMajorVersion: 26, hasScheduler: false), .suspendsWithApp)
    }

    func testResumeDecision() {
        XCTAssertTrue(BackgroundPolicy.shouldResume(pausedInBackground: true, hasSource: true, isRunning: false, appIsActive: true))
        XCTAssertFalse(BackgroundPolicy.shouldResume(pausedInBackground: false, hasSource: true, isRunning: false, appIsActive: true))
        XCTAssertFalse(BackgroundPolicy.shouldResume(pausedInBackground: true, hasSource: false, isRunning: false, appIsActive: true))
        XCTAssertFalse(BackgroundPolicy.shouldResume(pausedInBackground: true, hasSource: true, isRunning: true, appIsActive: true))
        XCTAssertFalse(BackgroundPolicy.shouldResume(pausedInBackground: true, hasSource: true, isRunning: false, appIsActive: false))
    }

    func testPausedWording() {
        let paused = JobSnapshot(state: .paused, done: 4212, total: 11070)
        XCTAssertEqual(JobStatusRules.systemSubtitle(.analysis, paused), "Open the app to continue \u{00B7} 4,212 of 11,070")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.analysis, JobSnapshot(state: .paused)), "Open the app to continue")
    }

    func testCPUOnlyInBackgroundOnly() {
        XCTAssertTrue(BackgroundPolicy.cpuOnly(appIsInBackground: true))
        XCTAssertFalse(BackgroundPolicy.cpuOnly(appIsInBackground: false))
        BackgroundCompute.set(background: true)
        XCTAssertTrue(BackgroundCompute.cpuOnly)
        BackgroundCompute.set(background: false)
        XCTAssertFalse(BackgroundCompute.cpuOnly)
    }

    func testProgressCadenceKeepsTaskAlive() {
        var machine = BackgroundWorkMachine()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        _ = machine.begin(title: "Analyzing", subtitle: "100 photos")
        _ = machine.launched(attempt: 1, now: t0)
        let quiet = machine.heartbeat(now: t0.addingTimeInterval(5))
        XCTAssertFalse(quiet.contains { if case .setProgress = $0 { return true } else { return false } })
        let nudge = machine.heartbeat(now: t0.addingTimeInterval(11))
        XCTAssertTrue(nudge.contains { if case .setProgress = $0 { return true } else { return false } },
                      "after 10 s without progress the heartbeat reports, well inside the system's ~30 s")
    }

    /// Expired in the background with a continued task: the system's indicator says paused (the Live
    /// Activity stays off: one indicator per job, and ActivityKit cannot start one from the background).
    func testPausedInTheBackgroundSaysPausedOnTheSystemIndicatorOnly() throws {
        let scheduler = FakeTaskScheduler()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: scheduler, isAppActive: { false },
                                  now: { t0 }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        work.activityCenter = nil
        let presenter = FakeLiveActivityPresenter()
        work.liveActivity = ImportLiveActivity(kind: .analysis, presenter: presenter, now: { t0 }, usesTimer: false)
        work.begin(title: "Analyzing Dec 11", subtitle: "11070 photos")
        let submission = try XCTUnwrap(scheduler.submissions.first)
        let handle = FakeTaskHandle()
        submission.launched(handle)
        work.report(done: 4212, of: 11070, verb: "Analyzed")
        submission.expired(handle)
        XCTAssertEqual(handle.titles.last?.0, "Analysis paused")
        XCTAssertEqual(handle.titles.last?.1, "iOS stopped it \u{00B7} Open to continue \u{00B7} 4,212 of 11,070")
        XCTAssertEqual(handle.completions.first, true)
        XCTAssertTrue(presenter.requests.isEmpty, "no second indicator")
        work.finish(.paused)
        XCTAssertTrue(presenter.requests.isEmpty)
    }
}

final class RunBreadcrumbTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func store() -> RunBreadcrumbStore {
        let defaults = UserDefaults(suiteName: "RunBreadcrumbTests-\(UUID().uuidString)")!
        return RunBreadcrumbStore(defaults: defaults)
    }

    func testBackgroundEndIsToldApartFromForegroundCrash() {
        let inBackground = RunBreadcrumb(kind: "importing", phase: .running, scene: .background, at: t0, detail: "12 of 40")
        let inFront = RunBreadcrumb(kind: "importing", phase: .running, scene: .foreground, at: t0, detail: "12 of 40")
        XCTAssertTrue(inBackground.verdict(now: t0.addingTimeInterval(600))?.contains("iOS ended it while it was in the background") == true)
        XCTAssertTrue(inFront.verdict(now: t0.addingTimeInterval(600))?.contains("a crash, or the app was closed") == true)
        XCTAssertTrue(inBackground.verdict(now: t0.addingTimeInterval(600))?.contains("10 minutes before") == true)
    }

    func testFinishedRunsSayNothing() {
        for phase in [RunBreadcrumb.Phase.finished, .stoppedByUser, .failed] {
            XCTAssertNil(RunBreadcrumb(kind: "importing", phase: phase, scene: .foreground, at: t0).verdict(now: t0))
        }
    }

    func testPausedByIOSIsReported() {
        let paused = RunBreadcrumb(kind: "cullingAnalysis", phase: .pausedByIOS, scene: .background, at: t0, detail: "4212 of 11070")
        XCTAssertTrue(paused.verdict(now: t0.addingTimeInterval(7200))?.contains("paused by iOS") == true)
    }

    func testStoreWritesThrottlesAndReportsOnce() {
        let store = store()
        store.write(kind: "importing", phase: .started, scene: .foreground, now: t0)
        store.write(kind: "importing", phase: .running, scene: .foreground, detail: "1 of 9", now: t0.addingTimeInterval(5), force: false)
        XCTAssertEqual(store.load()?.phase, .started, "a running update within 15 s is held back")
        store.write(kind: "importing", phase: .running, scene: .foreground, detail: "5 of 9", now: t0.addingTimeInterval(20), force: false)
        XCTAssertEqual(store.load()?.detail, "5 of 9")
        store.sceneChanged(.background, now: t0.addingTimeInterval(30))
        XCTAssertEqual(store.load()?.scene, .background)
        var lines: [String] = []
        store.reportPreviousRun(now: t0.addingTimeInterval(900)) { lines.append($0) }
        XCTAssertEqual(lines.count, 1)
        store.reportPreviousRun(now: t0.addingTimeInterval(901)) { lines.append($0) }
        XCTAssertEqual(lines.count, 1, "told once")
    }

    func testFinishedRunIsNotOverwrittenBySceneChange() {
        let store = store()
        store.write(kind: "importing", phase: .finished, scene: .foreground, now: t0)
        store.sceneChanged(.background, now: t0.addingTimeInterval(5))
        XCTAssertEqual(store.load()?.scene, .foreground)
    }
}
