import XCTest
@testable import CameraTransfer

@MainActor
final class FakeLiveActivityPresenter: LiveActivityPresenting {
    struct Refused: Error {}

    var areActivitiesEnabled = true
    var isAlive = false
    var wasReplaced = false
    var refuse = false
    var requests: [(kind: ImportActivityAttributes.Kind, content: ImportActivityAttributes.ContentState, staleDate: Date?)] = []
    var updates: [(content: ImportActivityAttributes.ContentState, staleDate: Date?)] = []
    var ends: [(content: ImportActivityAttributes.ContentState, dismissAt: Date)] = []

    func request(kind: ImportActivityAttributes.Kind, content: ImportActivityAttributes.ContentState, staleDate: Date?) throws {
        if refuse { throw Refused() }
        requests.append((kind: kind, content: content, staleDate: staleDate))
        isAlive = true
    }

    func update(content: ImportActivityAttributes.ContentState, staleDate: Date?) {
        updates.append((content: content, staleDate: staleDate))
    }

    func end(content: ImportActivityAttributes.ContentState, dismissAt: Date) {
        ends.append((content: content, dismissAt: dismissAt))
        isAlive = false
    }
}

@MainActor
final class LiveActivityTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)

    private func make(_ presenter: FakeLiveActivityPresenter, clock: @escaping () -> Date,
                      kind: ImportActivityAttributes.Kind = .importing) -> ImportLiveActivity {
        let activity = ImportLiveActivity(kind: kind, presenter: presenter, now: clock,
                                          throttle: LiveActivityThrottle(minInterval: 3, keepAliveInterval: 30),
                                          usesTimer: false)
        activity.log = { _ in }
        return activity
    }

    // MARK: Content

    func testContentStateProgressAndText() {
        var state = ImportActivityAttributes.ContentState(title: "Importing", done: 120, total: 800)
        XCTAssertEqual(state.progress ?? -1, 0.15, accuracy: 0.0001)
        XCTAssertEqual(state.countLine, "120 of 800")
        XCTAssertEqual(state.shortCount, "120/800")
        XCTAssertEqual(state.percentText, "15%")
        state.fraction = 0.426
        XCTAssertEqual(state.percentText, "42%", "a fraction wins over the count")
        state.fraction = .nan
        XCTAssertEqual(state.percentText, "15%", "NaN falls back to the count")

        let empty = ImportActivityAttributes.ContentState(title: "Downloading")
        XCTAssertNil(empty.progress, "no count, no fraction: indeterminate")
        XCTAssertNil(empty.countLine)
        XCTAssertNil(empty.percentText)
        let done = ImportActivityAttributes.ContentState(title: "Downloading", state: .done)
        XCTAssertEqual(done.progress, 1)
    }

    func testCountdownOnlyWhileRunningAndInTheFuture() {
        var progress = LiveActivityProgress(title: "Importing", secondsRemaining: 600)
        var state = progress.contentState(now: t0)
        XCTAssertEqual(state.estimatedEnd, t0.addingTimeInterval(600))
        XCTAssertTrue(state.showsCountdown(now: t0))
        XCTAssertFalse(state.showsCountdown(now: t0.addingTimeInterval(601)))
        progress.state = .paused
        state = progress.contentState(now: t0)
        XCTAssertNil(state.estimatedEnd)
        XCTAssertFalse(state.showsCountdown(now: t0))
        progress = LiveActivityProgress(title: "x", fraction: 7, secondsRemaining: -.infinity)
        state = progress.contentState(now: t0)
        XCTAssertEqual(state.fraction, 1, "clamped")
        XCTAssertNil(state.estimatedEnd)
    }

    // MARK: Throttle

    func testThrottle() {
        var throttle = LiveActivityThrottle(minInterval: 3, keepAliveInterval: 30)
        var p = LiveActivityProgress(title: "Importing", done: 1, total: 10)
        XCTAssertEqual(throttle.decide(p, now: t0), .sendNow, "first update goes at once")
        throttle.didSend(p, at: t0)

        p.done = 2
        XCTAssertEqual(throttle.decide(p, now: t0.addingTimeInterval(1)), .wait(until: t0.addingTimeInterval(3)))
        XCTAssertEqual(throttle.decide(p, now: t0.addingTimeInterval(3)), .sendNow)

        var paused = p
        paused.state = .paused
        XCTAssertEqual(throttle.decide(paused, now: t0.addingTimeInterval(0.5)), .sendNow, "state changes are not held back")

        let same = LiveActivityProgress(title: "Importing", done: 1, total: 10, secondsRemaining: nil)
        XCTAssertEqual(throttle.decide(same, now: t0.addingTimeInterval(10)), .skip)
        XCTAssertEqual(throttle.decide(same, now: t0.addingTimeInterval(30)), .sendNow, "keep-alive moves the stale date")

        var eta = same
        eta.secondsRemaining = 100
        throttle.didSend(eta, at: t0)
        eta.secondsRemaining = 98
        XCTAssertEqual(throttle.decide(eta, now: t0.addingTimeInterval(10)), .skip, "a 2 s change of the estimate is noise")
    }

    // MARK: Controller

    func testLifecycleThrottledAndEnded() throws {
        let presenter = FakeLiveActivityPresenter()
        var clock = t0
        let activity = make(presenter, clock: { clock })
        activity.start(LiveActivityProgress(title: "Importing from OM-3", phase: "800 items"))
        XCTAssertEqual(presenter.requests.count, 1)
        XCTAssertEqual(presenter.requests[0].kind, .importing)
        XCTAssertEqual(presenter.requests[0].staleDate, t0.addingTimeInterval(activity.staleAfter))

        for i in 1...20 {
            clock = t0.addingTimeInterval(Double(i) * 0.1)
            activity.report(done: i, total: 800)
        }
        XCTAssertEqual(presenter.updates.count, 0, "within the interval nothing is sent")
        clock = t0.addingTimeInterval(3)
        activity.tick()
        XCTAssertEqual(presenter.updates.count, 1, "the timer sends the latest held-back value")
        XCTAssertEqual(presenter.updates[0].content.done, 20)
        activity.tick()
        XCTAssertEqual(presenter.updates.count, 1, "nothing new")

        clock = t0.addingTimeInterval(3.5)
        activity.pause()
        XCTAssertEqual(presenter.updates.last?.content.state, .paused)
        XCTAssertNil(presenter.updates.last?.staleDate, "a paused activity does not go stale")

        clock = t0.addingTimeInterval(4)
        activity.finish(.success)
        let end = try XCTUnwrap(presenter.ends.first)
        XCTAssertEqual(end.content.state, .done)
        XCTAssertEqual(end.content.done, 800)
        XCTAssertEqual(end.dismissAt, clock.addingTimeInterval(activity.dismissAfter))
        XCTAssertFalse(activity.isShowing)
        activity.report(done: 801, total: 800)
        activity.tick()
        XCTAssertEqual(presenter.updates.count, 2, "nothing after the end")
        XCTAssertEqual(presenter.ends.count, 1)
    }

    func testOutcomes() {
        let cases: [(BackgroundWorkOutcome, ImportActivityAttributes.RunState)] = [
            (.cancelled, .stopped), (.failure, .needsYou), (.success, .done)
        ]
        for (outcome, state) in cases {
            let presenter = FakeLiveActivityPresenter()
            let activity = make(presenter, clock: { self.t0 })
            activity.start(LiveActivityProgress(title: "Analyzing"))
            activity.report(fraction: 0.4)
            activity.finish(outcome)
            XCTAssertEqual(presenter.ends.first?.content.state, state)
            let expected: Double = outcome == .success ? 1 : 0.4
            XCTAssertEqual(presenter.ends.first?.content.fraction, expected)
        }
    }

    func testSwitchedOffRefusedOrRemovedByTheUser() {
        let off = FakeLiveActivityPresenter()
        off.areActivitiesEnabled = false
        let a = make(off, clock: { self.t0 })
        a.start(LiveActivityProgress(title: "Importing"))
        a.report(done: 1, total: 2)
        a.finish(.success)
        XCTAssertTrue(off.requests.isEmpty && off.updates.isEmpty && off.ends.isEmpty)

        let refusing = FakeLiveActivityPresenter()
        refusing.refuse = true
        let b = make(refusing, clock: { self.t0 })
        b.start(LiveActivityProgress(title: "Importing"))
        XCTAssertFalse(b.isShowing)
        b.finish(.success)
        XCTAssertTrue(refusing.ends.isEmpty)

        let removed = FakeLiveActivityPresenter()
        var clock = t0
        let c = make(removed, clock: { clock })
        c.start(LiveActivityProgress(title: "Importing"))
        removed.isAlive = false
        clock = clock.addingTimeInterval(10)
        c.report(done: 5, total: 10)
        XCTAssertFalse(c.isShowing, "removed by the user: not brought back")
        XCTAssertTrue(removed.updates.isEmpty)
        c.finish(.success)
        XCTAssertTrue(removed.ends.isEmpty)
    }

    /// Work the user stopped leaves the Lock Screen at once; only a result stays for a while.
    func testStoppedWorkIsRemovedAtOnce() throws {
        let presenter = FakeLiveActivityPresenter()
        let activity = make(presenter, clock: { self.t0 }, kind: .analysis)
        activity.start(LiveActivityProgress(title: "Analyzing", done: 10, total: 100))
        activity.finish(.cancelled)
        let end = try XCTUnwrap(presenter.ends.first)
        XCTAssertEqual(end.content.state, .stopped)
        XCTAssertEqual(end.dismissAt, t0, "a stopped analysis must not linger beside the next one")

        let failed = FakeLiveActivityPresenter()
        let other = make(failed, clock: { self.t0 }, kind: .analysis)
        other.start(LiveActivityProgress(title: "Analyzing"))
        other.finish(.failure)
        XCTAssertEqual(failed.ends.first?.dismissAt, t0.addingTimeInterval(other.dismissAfter))
        XCTAssertLessThanOrEqual(other.dismissAfter, 10 * 60, "a result stays a few minutes at most")
    }

    /// Newer work of the same kind took the activity: this job does not fight to get it back.
    func testReplacedJobDoesNotAskAgainUntilItsNextJob() {
        let presenter = FakeLiveActivityPresenter()
        var clock = t0
        let activity = make(presenter, clock: { clock }, kind: .analysis)
        activity.start(LiveActivityProgress(title: "Analyzing", done: 1, total: 10))
        presenter.isAlive = false
        presenter.wasReplaced = true
        clock = t0.addingTimeInterval(10)
        activity.report(done: 2, total: 10)
        XCTAssertFalse(activity.isShowing)
        XCTAssertTrue(activity.replaced)
        activity.start(LiveActivityProgress(title: "Analyzing", done: 3, total: 10))
        XCTAssertEqual(presenter.requests.count, 1, "no second activity for the same job")
        activity.newJob()
        activity.start(LiveActivityProgress(title: "Analyzing", done: 0, total: 5))
        XCTAssertEqual(presenter.requests.count, 2, "the next job shows again")
    }

    /// Pausing and resuming an analysis keeps the one activity it had; it is never requested twice.
    func testPausedAnalysisResumesInTheSameActivity() throws {
        let presenter = FakeLiveActivityPresenter()
        var clock = t0
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: nil, isAppActive: { true }, now: { clock })
        work.log = { _ in }
        work.activityCenter = nil
        work.liveActivity = make(presenter, clock: { clock }, kind: .analysis)
        work.begin(title: "Analyzing OM-3", subtitle: "300 photos")
        clock = t0.addingTimeInterval(5)
        work.report(done: 30, of: 300, verb: "Analyzed", subtitle: "OM-3")
        clock = t0.addingTimeInterval(6)
        work.finish(.paused)
        XCTAssertEqual(presenter.updates.last?.content.state, .paused)
        XCTAssertTrue(presenter.ends.isEmpty, "a pause is not an end")
        clock = t0.addingTimeInterval(60)
        work.begin(title: "Analyzing OM-3", subtitle: "300 photos")
        work.report(done: 31, of: 300, verb: "Analyzed", subtitle: "OM-3")
        XCTAssertEqual(presenter.requests.count, 1, "the same activity continues")
        XCTAssertEqual(presenter.updates.last?.content.state, .running)
        clock = t0.addingTimeInterval(70)
        work.finish(.cancelled)
        XCTAssertEqual(presenter.ends.count, 1)
        XCTAssertEqual(presenter.ends.first?.content.state, .stopped)
        XCTAssertEqual(presenter.ends.first?.dismissAt, clock, "stopped by the user: removed at once")
    }

    func testKeepAliveWhileRunning() {
        let presenter = FakeLiveActivityPresenter()
        var clock = t0
        let activity = make(presenter, clock: { clock })
        activity.start(LiveActivityProgress(title: "Importing", done: 1, total: 10))
        clock = t0.addingTimeInterval(29)
        activity.tick()
        XCTAssertTrue(presenter.updates.isEmpty)
        clock = t0.addingTimeInterval(30)
        activity.tick()
        XCTAssertEqual(presenter.updates.count, 1)
        XCTAssertEqual(presenter.updates[0].staleDate, clock.addingTimeInterval(activity.staleAfter))
    }

    func testNoRealActivitiesInUnitTests() {
        XCTAssertTrue(ImportLiveActivity.isRunningUnitTests)
        XCTAssertNil(ImportLiveActivity.makeDefault(kind: .importing))
        XCTAssertNil(BackgroundWork(kind: .importing).liveActivity)
    }

    // MARK: Hooks

    func testBackgroundWorkDrivesTheActivityWithoutAContinuedTask() throws {
        let presenter = FakeLiveActivityPresenter()
        var clock = t0
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: nil, isAppActive: { true }, now: { clock })
        work.log = { _ in }
        work.activityCenter = nil
        work.liveActivity = make(presenter, clock: { clock }, kind: ImportActivityAttributes.Kind(.cullingAnalysis))
        work.begin(title: "Analyzing OM-3", subtitle: "300 photos")
        XCTAssertEqual(presenter.requests.first?.kind, .analysis)
        XCTAssertEqual(presenter.requests.first?.content.title, "Analyzing photos")
        clock = t0.addingTimeInterval(5)
        work.report(done: 30, of: 300, verb: "Analyzed", subtitle: "OM-3")
        let update = try XCTUnwrap(presenter.updates.last)
        XCTAssertEqual(update.content.title, "Analyzing photos", "a short title that fits; the count is shown on its own")
        XCTAssertEqual(update.content.phase, "OM-3")
        XCTAssertEqual(update.content.countLine, "30 of 300")
        clock = t0.addingTimeInterval(10)
        work.setTimeRemaining(120)
        XCTAssertEqual(presenter.updates.last?.content.estimatedEnd, clock.addingTimeInterval(120))
        work.finish(.success)
        XCTAssertEqual(presenter.ends.first?.content.state, .done)
        XCTAssertEqual(presenter.ends.first?.content.title, "Photos ready to review")
        XCTAssertEqual(presenter.ends.first?.content.phase, "300 analyzed")
    }

    /// While a continued task holds the job, iOS shows its indicator: the app's Live Activity stays off.
    func testBackgroundWorkShowsOnlyOneIndicator() throws {
        let scheduler = FakeTaskScheduler()
        let presenter = FakeLiveActivityPresenter()
        let work = BackgroundWork(kind: .importing, scheduler: scheduler, isAppActive: { false },
                                  now: { self.t0 }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        work.activityCenter = nil
        work.liveActivity = make(presenter, clock: { self.t0 })
        var paused = 0
        work.onPause = { paused += 1 }
        work.begin(title: "Importing from OM-3", subtitle: "10 items")
        XCTAssertEqual(work.surface, .system)
        let submission = try XCTUnwrap(scheduler.submissions.first)
        XCTAssertEqual(submission.title, "Importing photos")
        let handle = FakeTaskHandle()
        submission.launched(handle)
        work.report(fraction: 0.3, subtitle: "3 of 10 in Photos", done: 3, total: 10)
        XCTAssertTrue(presenter.requests.isEmpty, "no Live Activity beside the system's indicator")
        submission.expired(handle)
        XCTAssertEqual(paused, 1)
        XCTAssertEqual(handle.titles.last?.0, "Import paused", "an interrupted import is paused, never done")
        XCTAssertEqual(handle.titles.last?.1, "iOS stopped it \u{00B7} Open to continue \u{00B7} 3 of 10")
        XCTAssertFalse(handle.progress.contains { $0.0 == BackgroundWorkMachine.totalUnits }, "the bar never fills for a pause")
        XCTAssertTrue(presenter.requests.isEmpty, "not started from the background")
        work.finish(.paused)
        XCTAssertTrue(presenter.requests.isEmpty)
    }

    /// The continued task ended while the app is open: the work goes on and the Live Activity takes over.
    func testLiveActivityTakesOverWhenTheTaskEndsInTheOpenApp() throws {
        let scheduler = FakeTaskScheduler()
        let presenter = FakeLiveActivityPresenter()
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: scheduler, isAppActive: { true },
                                  now: { self.t0 }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        work.activityCenter = nil
        work.liveActivity = make(presenter, clock: { self.t0 }, kind: .analysis)
        var surfaces: [JobSurface] = []
        work.onSurfaceChange = { surfaces.append($0) }
        var paused = 0
        work.onPause = { paused += 1 }
        work.begin(title: "Analyzing Latest 2000 photos", subtitle: "1939 photos")
        let submission = try XCTUnwrap(scheduler.submissions.first)
        let handle = FakeTaskHandle()
        submission.launched(handle)
        work.report(done: 557, of: 1939, verb: "Analyzed", subtitle: "Latest 2000 photos")
        XCTAssertTrue(presenter.requests.isEmpty)
        submission.expired(handle)
        XCTAssertEqual(paused, 0, "in the open app the work goes on")
        XCTAssertEqual(handle.titles.last?.1, JobStatusRules.continuesInApp)
        XCTAssertEqual(handle.completions.first, true)
        XCTAssertEqual(work.surface, .liveActivity)
        XCTAssertEqual(surfaces, [.system, .liveActivity])
        let shown = try XCTUnwrap(presenter.requests.first?.content)
        XCTAssertEqual(shown.title, "Analyzing photos")
        XCTAssertEqual(shown.countLine, "557 of 1,939", "the same count the system showed")
        work.finish(.success)
        XCTAssertEqual(presenter.ends.first?.content.title, "Photos ready to review")
    }

    /// The system refused the continued task: the Live Activity shows the job instead.
    func testLiveActivityShowsWhenTheTaskIsRefused() throws {
        let scheduler = FakeTaskScheduler()
        let presenter = FakeLiveActivityPresenter()
        let work = BackgroundWork(kind: .importing, scheduler: scheduler, isAppActive: { true },
                                  now: { self.t0 }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        work.activityCenter = nil
        work.liveActivity = make(presenter, clock: { self.t0 })
        work.begin(title: "Importing from OM-3", subtitle: "10 items")
        XCTAssertTrue(presenter.requests.isEmpty)
        scheduler.submissions[0].failed("busy")
        XCTAssertEqual(presenter.requests.count, 1)
        XCTAssertEqual(presenter.requests.first?.content.title, "Importing photos")
        work.finish(.failure)
        XCTAssertEqual(presenter.ends.first?.content.state, .needsYou)
        XCTAssertEqual(presenter.ends.first?.content.title, "Import needs you")
        XCTAssertEqual(presenter.ends.first?.content.phase, JobStatusRules.openForDetails)
    }

    func testKeepAwakeStartsOnlyForWirelessDownloads() {
        let presenter = FakeLiveActivityPresenter()
        let originalMake = LiveActivityKeepAwake.make
        let originalApply = KeepAwake.apply
        KeepAwake.apply = { _ in }
        LiveActivityKeepAwake.make = { [unowned self] _ in self.make(presenter, clock: { self.t0 }, kind: .wireless) }
        defer {
            for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
            LiveActivityKeepAwake.make = originalMake
            KeepAwake.apply = originalApply
        }
        for reason in KeepAwake.Reason.allCases { KeepAwake.end(reason) }
        LiveActivityKeepAwake.setHeld(.wirelessDownload, false)

        KeepAwake.begin(.cardImport)
        XCTAssertTrue(presenter.requests.isEmpty, "imports get theirs from BackgroundWork")
        KeepAwake.begin(.wirelessDownload)
        XCTAssertEqual(presenter.requests.count, 1)
        XCTAssertEqual(presenter.requests.first?.kind, .wireless)
        KeepAwake.begin(.wirelessDownload)
        XCTAssertEqual(presenter.requests.count, 1, "one per reason")
        KeepAwake.end(.wirelessDownload)
        XCTAssertEqual(presenter.ends.count, 1)
        XCTAssertEqual(presenter.ends.first?.dismissAt, t0, "no outcome given: removed at once")

        KeepAwake.begin(.wirelessDownload)
        LiveActivityKeepAwake.finish(.wirelessDownload, outcome: .success)
        KeepAwake.end(.wirelessDownload)
        XCTAssertEqual(presenter.ends.count, 2)
        XCTAssertEqual(presenter.ends.last?.content.state, .done)
        XCTAssertEqual(presenter.ends.last?.content.title, "Download finished")
        XCTAssertTrue(LiveActivityKeepAwake.activities.isEmpty)

        // Held by a continued task: none of its own; it starts with the latest count when released.
        LiveActivityKeepAwake.setHeld(.wirelessDownload, true)
        KeepAwake.begin(.wirelessDownload)
        LiveActivityKeepAwake.report(.wirelessDownload, done: 3, total: 10)
        XCTAssertEqual(presenter.requests.count, 2, "no Live Activity beside the system's indicator")
        LiveActivityKeepAwake.setHeld(.wirelessDownload, false)
        XCTAssertEqual(presenter.requests.count, 3)
        XCTAssertEqual(presenter.requests.last?.content.countLine, "3 of 10")
        LiveActivityKeepAwake.setHeld(.wirelessDownload, true)
        XCTAssertEqual(presenter.ends.last?.dismissAt, t0, "held again: removed at once")
        KeepAwake.end(.wirelessDownload)
        LiveActivityKeepAwake.setHeld(.wirelessDownload, false)
    }
}

/// The widget extension and the shared attributes are outside the app folder that
/// OfflineSourceScanTests reads, so the same promise is checked here: no network code at all.
final class LiveActivityOfflineScanTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func files(in folder: String, extension ext: String) throws -> [URL] {
        let directory = root.appendingPathComponent(folder, isDirectory: true)
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil))
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == ext }
    }

    func testExtensionAndSharedCodeHaveNoNetworkCode() throws {
        let forbidden = [
            "http://", "https://", "URLSession", "URLRequest", "NWConnection", "NWListener", "NWBrowser",
            "import Network", "import WebKit", "import CloudKit", "CFStream", "socket(", "pushToken",
            "pushType: .token", "pushTokenUpdates", "Data(contentsOf: URL(string", "openURL", "Link(",
            "widgetURL(URL(string: \"http"
        ]
        var problems: [String] = []
        var count = 0
        for folder in ["CameraTransferLiveActivity", "LiveActivityShared"] {
            for url in try files(in: folder, extension: "swift") {
                count += 1
                let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
                for (index, line) in lines.enumerated() {
                    for token in forbidden where line.contains(token) {
                        problems.append("\(url.lastPathComponent):\(index + 1): \(token)")
                    }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(count, 3, "the extension sources must be readable from the test")
        XCTAssertEqual(problems, [])
    }

    func testControllerRequestsNoPushToken() throws {
        let url = root.appendingPathComponent("CameraTransfer/Core/Shell/LiveActivityController.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("pushType: nil"))
        XCTAssertFalse(text.contains("pushType: .token"))
        XCTAssertFalse(text.contains("pushTokenUpdates"))
    }

    func testExtensionInfoPlistIsAWidgetWithoutNetworkExceptions() throws {
        let url = root.appendingPathComponent("CameraTransferLiveActivity/Info.plist")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let ext = try XCTUnwrap(plist["NSExtension"] as? [String: Any])
        XCTAssertEqual(ext["NSExtensionPointIdentifier"] as? String, "com.apple.widgetkit-extension")
        XCTAssertNil(plist["NSAppTransportSecurity"])
    }
}
