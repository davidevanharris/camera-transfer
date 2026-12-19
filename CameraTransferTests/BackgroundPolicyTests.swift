import XCTest
@testable import CameraTransfer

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
        XCTAssertEqual(BackgroundPolicy.pausedPhase(done: 4212, total: 11070),
                       "Paused at 4,212 of 11,070 \u{00B7} open the app to continue")
        XCTAssertEqual(BackgroundPolicy.pausedPhase(done: 12, total: 40), "Paused at 12 of 40 \u{00B7} open the app to continue")
        XCTAssertEqual(BackgroundPolicy.pausedPhase(done: 0, total: 0), "Paused \u{00B7} open the app to continue")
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
        _ = machine.begin(title: "Analysing", subtitle: "100 photos")
        _ = machine.launched(attempt: 1, now: t0)
        let quiet = machine.heartbeat(now: t0.addingTimeInterval(5))
        XCTAssertFalse(quiet.contains { if case .setProgress = $0 { return true } else { return false } })
        let nudge = machine.heartbeat(now: t0.addingTimeInterval(11))
        XCTAssertTrue(nudge.contains { if case .setProgress = $0 { return true } else { return false } },
                      "after 10 s without progress the heartbeat reports, well inside the system's ~30 s")
    }

    func testPausedLiveActivityNamesTheCount() throws {
        let scheduler = FakeTaskScheduler()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: scheduler, isAppActive: { false },
                                  now: { t0 }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        work.activityCenter = nil
        let presenter = FakeLiveActivityPresenter()
        work.liveActivity = ImportLiveActivity(kind: .analysis, presenter: presenter, now: { t0 }, usesTimer: false)
        work.begin(title: "Analysing Dec 11", subtitle: "11070 photos")
        let submission = try XCTUnwrap(scheduler.submissions.first)
        let handle = FakeTaskHandle()
        submission.launched(handle)
        work.report(done: 4212, of: 11070, verb: "Analysed")
        submission.expired(handle)
        XCTAssertEqual(presenter.updates.last?.content.state, .paused)
        XCTAssertEqual(presenter.updates.last?.content.phase, "Paused at 4,212 of 11,070 \u{00B7} open the app to continue")
        work.finish(.cancelled)
    }
}
