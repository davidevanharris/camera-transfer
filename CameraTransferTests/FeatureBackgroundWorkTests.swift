import XCTest
@testable import CameraTransfer

final class FakeTaskHandle: ContinuedTaskHandle {
    var progress: [(Int64, Int64)] = []
    var titles: [(String, String)] = []
    var completions: [Bool] = []
    func setProgress(completed: Int64, total: Int64) { progress.append((completed, total)) }
    func updateTitle(_ title: String, subtitle: String) { titles.append((title, subtitle)) }
    func complete(success: Bool) { completions.append(success) }
}

@MainActor
final class FakeTaskScheduler: ContinuedTaskScheduling {
    struct Submission {
        var identifier: String
        var title: String
        var subtitle: String
        var launched: @MainActor (ContinuedTaskHandle) -> Void
        var expired: @MainActor (ContinuedTaskHandle) -> Void
        var failed: @MainActor (String) -> Void
    }
    var submissions: [Submission] = []

    func submit(identifier: String, title: String, subtitle: String,
                launched: @escaping @MainActor (ContinuedTaskHandle) -> Void,
                expired: @escaping @MainActor (ContinuedTaskHandle) -> Void,
                failed: @escaping @MainActor (String) -> Void) {
        submissions.append(Submission(identifier: identifier, title: title, subtitle: subtitle,
                                      launched: launched, expired: expired, failed: failed))
    }
}

final class FeatureBackgroundWorkTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)
    private let total = BackgroundWorkMachine.totalUnits

    // MARK: Machine

    func testNormalRun() throws {
        var machine = BackgroundWorkMachine()
        XCTAssertEqual(machine.begin(title: "Importing", subtitle: "800 items"),
                       [.submit(attempt: 1, title: "Importing", subtitle: "800 items")])
        XCTAssertEqual(machine.report(fraction: 0.1, now: t0), [], "nothing is sent before launch")
        let launch = try XCTUnwrap(machine.launched(attempt: 1, now: t0))
        XCTAssertEqual(launch, [.setProgress(completed: 1000, total: total), .updateTitle(title: "Importing", subtitle: "800 items")])
        XCTAssertEqual(machine.report(fraction: 0.25, subtitle: "200 of 800", now: t0.addingTimeInterval(2)),
                       [.setProgress(completed: 2500, total: total), .updateTitle(title: "Importing", subtitle: "200 of 800")])
        // Text changes are throttled to one per second; progress is not.
        XCTAssertEqual(machine.report(fraction: 0.26, subtitle: "201 of 800", now: t0.addingTimeInterval(2.5)),
                       [.setProgress(completed: 2600, total: total)])
        XCTAssertEqual(machine.heartbeat(now: t0.addingTimeInterval(3.5)),
                       [.updateTitle(title: "Importing", subtitle: "201 of 800")], "pending text goes out with the heartbeat")
        let done = BackgroundWorkMachine.Ending(title: "Import finished", subtitle: "800 in Photos", success: true, fullProgress: true)
        XCTAssertEqual(machine.finish(done), [.updateTitle(title: "Import finished", subtitle: "800 in Photos"),
                                              .setProgress(completed: total, total: total), .complete(success: true)],
                       "the last words go out unthrottled, before the completion")
        XCTAssertFalse(machine.isActive)
        XCTAssertEqual(machine.finish(done), [], "completed once")
    }

    func testProgressNeverShowsDoneEarlyOrGoesBack() throws {
        var machine = BackgroundWorkMachine()
        _ = machine.begin(title: "T", subtitle: "S")
        _ = try XCTUnwrap(machine.launched(attempt: 1, now: t0))
        XCTAssertEqual(machine.report(fraction: 1.5, now: t0), [.setProgress(completed: total - 1, total: total)])
        XCTAssertEqual(machine.report(fraction: 0.5, now: t0), [], "never backwards")
        XCTAssertEqual(machine.shownUnits, total - 1)
        XCTAssertEqual(BackgroundWorkMachine.units(forFraction: .nan), 0)
        XCTAssertEqual(BackgroundWorkMachine.units(forFraction: -1), 0)
        XCTAssertEqual(BackgroundWorkMachine.units(forFraction: 0.00015), 1)
    }

    func testHeartbeatKeepsTaskAliveWithinCap() throws {
        var machine = BackgroundWorkMachine()
        _ = machine.begin(title: "T", subtitle: "S")
        _ = try XCTUnwrap(machine.launched(attempt: 1, now: t0))
        _ = machine.report(fraction: 0.5, now: t0)
        XCTAssertEqual(machine.heartbeat(now: t0.addingTimeInterval(5)), [], "recent progress: nothing to do")
        var time = t0
        var nudges = 0
        for _ in 0..<100 {
            time = time.addingTimeInterval(10)
            let commands = machine.heartbeat(now: time)
            XCTAssertEqual(commands.count, 1, "a progress report at least every stall interval")
            nudges += 1
        }
        XCTAssertEqual(nudges, 100)
        XCTAssertEqual(machine.shownUnits, 5000 + machine.maxNudgeUnits, "nudges stop at the cap")
        // Real progress above the nudged value takes over.
        XCTAssertEqual(machine.report(fraction: 0.6, now: time), [.setProgress(completed: 6000, total: total)])
    }

    /// Review 1228 background-lifecycle-07: past the cap the heartbeat sent the same value for good, which
    /// iOS reads as a stalled task. Over 15 minutes without real progress the value changes every nudge,
    /// the fraction never goes down or past the next real unit, and real progress still takes over.
    func testHeartbeatPastTheCapKeepsChangingWithoutGoingBackwards() throws {
        var machine = BackgroundWorkMachine()
        _ = machine.begin(title: "T", subtitle: "S")
        _ = try XCTUnwrap(machine.launched(attempt: 1, now: t0))
        _ = machine.report(fraction: 0.5, now: t0)
        var time = t0
        var last: (Int64, Int64)?
        var lastFraction = 0.5
        for _ in 0..<90 { // 15 minutes of nudges every 10 s
            time = time.addingTimeInterval(10)
            let commands = machine.heartbeat(now: time)
            guard case .setProgress(let done, let all)? = commands.last else { return XCTFail("no progress sent") }
            if let last { XCTAssertFalse(last == (done, all), "the value changes each nudge") }
            let fraction = Double(done) / Double(all)
            XCTAssertGreaterThanOrEqual(fraction, lastFraction, "never backwards")
            XCTAssertLessThan(fraction, 5051.0 / Double(total), "stays within the cap, below the next unit")
            last = (done, all)
            lastFraction = fraction
        }
        guard case .setProgress(let done, let all)? = machine.report(fraction: 0.6, now: time).last else {
            return XCTFail("real progress not sent")
        }
        XCTAssertEqual(done, 6000)
        XCTAssertEqual(all, total)
        // Hours past the cap the value still does not pass the next whole unit.
        var long = BackgroundWorkMachine()
        _ = long.begin(title: "T", subtitle: "S")
        _ = try XCTUnwrap(long.launched(attempt: 1, now: t0))
        time = t0
        var lastSent: BackgroundWorkMachine.Command?
        for _ in 0..<1_200 {
            time = time.addingTimeInterval(10)
            lastSent = long.heartbeat(now: time).last
        }
        guard case .setProgress(let d2, let a2)? = lastSent else { return XCTFail("no progress sent") }
        XCTAssertLessThan(Double(d2) / Double(a2), 51.0 / Double(total))
        XCTAssertEqual(long.report(fraction: 0.0051, now: time).last, .setProgress(completed: 51, total: total))
    }

    func testFinishBeforeLaunchCompletesWhenTheTaskArrives() throws {
        var machine = BackgroundWorkMachine()
        _ = machine.begin(title: "T", subtitle: "S")
        let done = BackgroundWorkMachine.Ending(title: "D", subtitle: "d", success: true, fullProgress: true)
        XCTAssertEqual(machine.finish(done), [])
        XCTAssertEqual(machine.phase, .finishedBeforeLaunch(done))
        XCTAssertEqual(try XCTUnwrap(machine.launched(attempt: 1, now: t0)),
                       [.updateTitle(title: "D", subtitle: "d"), .setProgress(completed: total, total: total), .complete(success: true)])
        XCTAssertNil(machine.launched(attempt: 1, now: t0), "a second launch is not wanted")

        var stopped = BackgroundWorkMachine()
        _ = stopped.begin(title: "T", subtitle: "S")
        _ = stopped.finish(.init(title: "Stopped", subtitle: "s", success: true, fullProgress: false))
        XCTAssertEqual(try XCTUnwrap(stopped.launched(attempt: 1, now: t0)),
                       [.updateTitle(title: "Stopped", subtitle: "s"), .complete(success: true)], "a stop is not a failure, and not a full bar")
    }

    func testExpirationPausesOnlyInBackground() throws {
        var background = BackgroundWorkMachine()
        _ = background.begin(title: "T", subtitle: "S")
        _ = try XCTUnwrap(background.launched(attempt: 1, now: t0))
        let commands = background.expired(attempt: 1, appIsActive: false, paused: ("P", "p"), continuing: ("C", "c"))
        XCTAssertEqual(Array(commands.prefix(2)), [.updateTitle(title: "P", subtitle: "p"), .complete(success: true)],
                       "paused words first, then a completion that does not read as failed")
        XCTAssertTrue(commands.contains(.pauseWork))
        XCTAssertEqual(background.finish(.init(title: "x", subtitle: "y", success: false, fullProgress: false)), [], "already completed")
        XCTAssertEqual(background.report(fraction: 0.9, now: t0), [])

        var foreground = BackgroundWorkMachine()
        _ = foreground.begin(title: "T", subtitle: "S")
        _ = try XCTUnwrap(foreground.launched(attempt: 1, now: t0))
        let active = foreground.expired(attempt: 1, appIsActive: true, paused: ("P", "p"), continuing: ("C", "c"))
        XCTAssertEqual(Array(active.prefix(2)), [.updateTitle(title: "C", subtitle: "c"), .complete(success: true)])
        XCTAssertFalse(active.contains(.pauseWork))

        var stale = BackgroundWorkMachine()
        _ = stale.begin(title: "A", subtitle: "S")
        _ = stale.begin(title: "B", subtitle: "S")
        XCTAssertEqual(stale.expired(attempt: 1, appIsActive: false, paused: ("P", "p"), continuing: ("C", "c")), [],
                       "an older attempt is ignored")
        XCTAssertNil(stale.launched(attempt: 1, now: t0))
    }

    func testSubmissionFailureAndReplacingAJob() throws {
        var machine = BackgroundWorkMachine()
        _ = machine.begin(title: "T", subtitle: "S")
        XCTAssertEqual(machine.submissionFailed(attempt: 1, reason: "busy").count, 1)
        XCTAssertFalse(machine.isActive)
        XCTAssertEqual(machine.report(fraction: 0.5, now: t0), [])

        _ = machine.begin(title: "T", subtitle: "S")
        _ = try XCTUnwrap(machine.launched(attempt: 2, now: t0))
        let replaced = machine.begin(title: "U", subtitle: "S")
        XCTAssertEqual(replaced.first, .complete(success: true), "the work goes on under the new task: not a failure")
        XCTAssertEqual(replaced.last, .submit(attempt: 3, title: "U", subtitle: "S"))
    }

    func testIdentifiersMatchPermittedWildcards() {
        XCTAssertEqual(BackgroundWorkKind.importing.identifier(bundleID: "example.app", unique: "U1"), "example.app.import.U1")
        XCTAssertEqual(BackgroundWorkKind.verifiedBackup.identifier(bundleID: "example.app", unique: "U1"), "example.app.work.verifiedBackup-U1")
        // Every identifier must fall under a pattern listed in Info.plist.
        let plistURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let patterns = plist["BGTaskSchedulerPermittedIdentifiers"] as? [String] else {
            return XCTFail("Info.plist not readable")
        }
        let prefixes = patterns.filter { $0.hasSuffix("*") }
            .map { $0.replacingOccurrences(of: "$(PRODUCT_BUNDLE_IDENTIFIER)", with: "example.app").dropLast() }
        for kind in BackgroundWorkKind.allCases {
            let identifier = kind.identifier(bundleID: "example.app")
            XCTAssertTrue(prefixes.contains { identifier.hasPrefix($0) }, identifier)
        }
    }

    // MARK: Driver with fakes

    @MainActor
    func testDriverRunsTheFullLifecycle() throws {
        let scheduler = FakeTaskScheduler()
        var clock = t0
        var active = true
        var paused = 0
        let work = BackgroundWork(kind: .verifiedBackup, scheduler: scheduler, isAppActive: { active },
                                  now: { clock }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        work.onPause = { paused += 1 }
        work.begin(title: "Backing up", subtitle: "Starting")
        let submission = try XCTUnwrap(scheduler.submissions.first)
        XCTAssertTrue(submission.identifier.hasPrefix("example.app.work.verifiedBackup-"))
        let handle = FakeTaskHandle()
        submission.launched(handle)
        work.report(done: 3, of: 10, verb: "Backing up")
        XCTAssertEqual(handle.progress.last?.0, 3000)
        XCTAssertEqual(handle.titles.first?.0, "Backing up")
        clock = clock.addingTimeInterval(20)
        work.heartbeat()
        XCTAssertEqual(handle.progress.last?.0, 3001)
        XCTAssertEqual(handle.titles.last?.0, "Backing up", "the title stays short; the count is the subtitle")
        XCTAssertEqual(handle.titles.last?.1, "3 of 10")

        // Expired in the background: paused words, completed with success (never "Task failed"), work paused.
        active = false
        submission.expired(handle)
        XCTAssertEqual(handle.titles.last?.0, "Backup paused")
        XCTAssertEqual(handle.titles.last?.1, "Open the app to go on \u{00B7} 3 of 10")
        XCTAssertEqual(handle.completions, [true, true], "machine completion plus the safety call; the real handle ignores the second")
        XCTAssertEqual(paused, 1)
        work.finish(.cancelled)
        XCTAssertEqual(handle.completions.count, 2)
        XCTAssertFalse(work.isActive)
    }

    @MainActor
    func testDriverCompletesLateLaunchAndRejectsStaleOnes() throws {
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .importing, scheduler: scheduler, isAppActive: { true },
                                  now: { Date() }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        work.begin(title: "Importing", subtitle: "1 item")
        work.finish(.success)
        let late = FakeTaskHandle()
        scheduler.submissions[0].launched(late)
        XCTAssertEqual(late.completions, [true], "the indicator does not stay behind after a quick import")
        XCTAssertEqual(late.progress.last?.0, BackgroundWorkMachine.totalUnits)

        work.begin(title: "Importing", subtitle: "2 items")
        work.begin(title: "Importing", subtitle: "3 items")
        let stale = FakeTaskHandle()
        scheduler.submissions[1].launched(stale)
        XCTAssertEqual(stale.completions, [true], "an unwanted task ends without a failure")
        let current = FakeTaskHandle()
        scheduler.submissions[2].launched(current)
        XCTAssertEqual(current.completions, [])
        work.finish(.failure)
        XCTAssertEqual(current.completions, [false])
    }

    @MainActor
    func testDriverWithoutSchedulerDoesNothing() {
        let work = BackgroundWork(kind: .rawPairing, scheduler: nil, isAppActive: { true })
        work.begin(title: "T", subtitle: "S")
        work.report(fraction: 0.5)
        work.finish(.success)
        XCTAssertFalse(work.isActive)
    }

    @MainActor
    func testImportActivityMapsBytesAndPauses() throws {
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .importing, scheduler: scheduler, isAppActive: { false },
                                  now: { Date() }, heartbeatInterval: 3600, bundleID: "example.app")
        work.log = { _ in }
        let activity = ImportBackgroundActivity(work: work)
        var expired = false
        activity.onExpire = { expired = true }
        activity.start(title: "Importing from Card", subtitle: "4 items", totalBytes: 400)
        let handle = FakeTaskHandle()
        scheduler.submissions[0].launched(handle)
        activity.update(bytesDone: 100, subtitle: "1 of 4")
        XCTAssertEqual(handle.progress.last?.0, 2500)
        scheduler.submissions[0].expired(handle)
        XCTAssertTrue(expired)
        activity.finish(success: false)
        XCTAssertEqual(handle.completions.first, true, "an import paused by iOS never reads as failed")
    }
}
