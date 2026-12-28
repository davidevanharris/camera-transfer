import XCTest
import UserNotifications
@testable import CameraTransfer

final class LeaveAppPolicyTests: XCTestCase {

    // MARK: Which mode applies

    func testContinuedTaskOnlyFromIOS26() {
        XCTAssertFalse(LeaveAppPolicy.continuedTaskAvailable(osMajorVersion: 17))
        XCTAssertFalse(LeaveAppPolicy.continuedTaskAvailable(osMajorVersion: 25))
        XCTAssertTrue(LeaveAppPolicy.continuedTaskAvailable(osMajorVersion: 26))
        XCTAssertTrue(LeaveAppPolicy.continuedTaskAvailable(osMajorVersion: 27))
    }

    func testModes() {
        XCTAssertEqual(LeaveAppPolicy.mode(.cardImport, continuedTask: true), .keepsGoing)
        XCTAssertEqual(LeaveAppPolicy.mode(.cardImport, continuedTask: false), .pausesSoon)
        XCTAssertEqual(LeaveAppPolicy.mode(.wirelessDownload, continuedTask: true), .mayPause,
                       "the camera's Wi-Fi can go away in the background, so a download is never 'keeps going'")
        XCTAssertEqual(LeaveAppPolicy.mode(.wirelessDownload, continuedTask: false), .pausesSoon)
    }

    // MARK: Wording

    func testWordingPerPathAndMode() {
        XCTAssertEqual(LeaveAppPolicy.line(.cardImport, mode: .keepsGoing), "You can leave the app. The import keeps going.")
        XCTAssertEqual(LeaveAppPolicy.line(.cardImport, mode: .pausesSoon), "If you leave the app, the import pauses. It continues when you come back.")
        XCTAssertEqual(LeaveAppPolicy.line(.wirelessDownload, mode: .mayPause), "If you leave the app, the download may pause. Come back to continue.")
        XCTAssertEqual(LeaveAppPolicy.line(.wirelessDownload, mode: .pausesSoon), "If you leave the app, the download pauses soon. Come back to continue.")
        for path in [LeaveAppPolicy.Path.cardImport, .wirelessDownload] {
            for mode in [LeaveAppPolicy.Mode.keepsGoing, .mayPause, .pausesSoon] {
                let text = LeaveAppPolicy.line(path, mode: mode)
                XCTAssertFalse(text.contains("Keep this app open"), text)
                if path == .wirelessDownload { XCTAssertFalse(text.contains("keeps going"), text) }
            }
        }
    }

    func testThisDeviceLineMatchesItsSystem() {
        let expected: LeaveAppPolicy.Mode
        if #available(iOS 26.0, *) { expected = .mayPause } else { expected = .pausesSoon }
        XCTAssertEqual(LeaveAppPolicy.line(.wirelessDownload), LeaveAppPolicy.line(.wirelessDownload, mode: expected))
    }

    func testRunningCardImportShowsTheLineOnlyWhenGiven() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .running
        input.total = 10
        input.copied = 3
        XCTAssertEqual(try XCTUnwrap(ImportStatusWording.block(input)).sentences, [])
        input.leaveAppLine = LeaveAppPolicy.line(.cardImport, mode: .keepsGoing)
        XCTAssertEqual(try XCTUnwrap(ImportStatusWording.block(input)).sentences, ["You can leave the app. The import keeps going."])
        input.rawCheckPending = 1
        let sentences = try XCTUnwrap(ImportStatusWording.block(input)).sentences
        XCTAssertEqual(sentences.count, 2)
        XCTAssertEqual(sentences.last, "You can leave the app. The import keeps going.")
    }

    // MARK: Pausing instead of failing

    func testLostWiFiInTheBackgroundPausesInsteadOfFailing() {
        XCTAssertTrue(LeaveAppPolicy.pausesInsteadOfFailing(connectionLost: true, appInBackground: true))
        XCTAssertFalse(LeaveAppPolicy.pausesInsteadOfFailing(connectionLost: true, appInBackground: false),
                       "in front, a lost camera is a real error the screen reports")
        XCTAssertFalse(LeaveAppPolicy.pausesInsteadOfFailing(connectionLost: false, appInBackground: true),
                       "a file the camera cannot send is still a failure")
        XCTAssertTrue(WirelessTransfer.isConnectionLoss(URLError(.networkConnectionLost)))
        XCTAssertTrue(WirelessTransfer.isConnectionLoss(URLError(.notConnectedToInternet)))
        XCTAssertFalse(WirelessTransfer.isConnectionLoss(URLError(.badServerResponse)))
    }

    func testGraceEndPausesOnlyWithoutAContinuedTask() {
        XCTAssertTrue(LeaveAppPolicy.pauseWhenGraceEnds(continuedTaskActive: false))
        XCTAssertFalse(LeaveAppPolicy.pauseWhenGraceEnds(continuedTaskActive: true))
    }

    @MainActor
    func testWirelessBackgroundPausesOnGraceEndWithoutTask() {
        let helper = WirelessDownloadBackground(work: nil)
        var paused = 0
        helper.onPause = { paused += 1 }
        helper.graceEnded()
        XCTAssertEqual(paused, 1)
    }

    @MainActor
    func testWirelessBackgroundWithContinuedTask() throws {
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .wirelessCatchUp, scheduler: scheduler, isAppActive: { false }, heartbeatInterval: 3_600)
        let helper = WirelessDownloadBackground(work: work)
        XCTAssertNil(work.activityCenter, "the view model owns the pill; nothing shows twice")
        XCTAssertNil(work.liveActivity, "the view model owns the Live Activity; nothing shows twice")
        var paused = 0
        helper.onPause = { paused += 1 }
        helper.begin(name: "test", title: "Downloading from GR IV", subtitle: "436 items")
        let submission = try XCTUnwrap(scheduler.submissions.first)
        XCTAssertTrue(submission.identifier.contains(".work.wirelessCatchUp-"), submission.identifier)
        let handle = FakeTaskHandle()
        submission.launched(handle)
        XCTAssertTrue(helper.continuedTaskActive)

        // The grace period ends while the continued task runs: no pause.
        helper.graceEnded()
        XCTAssertEqual(paused, 0)

        // Real progress: 2 of 4 done plus half of the third file.
        helper.report(done: 2, total: 4, fileFraction: 0.5, subtitle: nil)
        XCTAssertEqual(handle.progress.last?.0, 6_250)

        // The system ends the task while the app is in the background: pause cleanly. It says paused,
        // never done (the bar is not filled) and never failed (completed with success: false would
        // make iOS show "Task failed").
        submission.expired(handle)
        XCTAssertEqual(paused, 1)
        XCTAssertFalse(helper.continuedTaskActive)
        XCTAssertEqual(handle.titles.last?.0, "Download paused")
        XCTAssertEqual(handle.titles.last?.1, "iOS stopped it \u{00B7} Open to continue \u{00B7} 2 of 4")
        XCTAssertEqual(handle.completions.first, true)
        XCTAssertFalse(handle.progress.contains { $0.0 >= BackgroundWorkMachine.totalUnits })
        helper.graceEnded()
        XCTAssertEqual(paused, 2, "without the task, the grace end pauses again (pausing twice is harmless)")
        helper.finish(.paused)
        XCTAssertFalse(handle.progress.contains { $0.0 >= BackgroundWorkMachine.totalUnits })
        LiveActivityKeepAwake.setHeld(.wirelessDownload, false)
    }

    @MainActor
    func testWirelessBackgroundCompletesSuccessOnlyWhenAsked() throws {
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .wirelessCatchUp, scheduler: scheduler, isAppActive: { true }, heartbeatInterval: 3_600)
        let helper = WirelessDownloadBackground(work: work)
        helper.begin(name: "test", title: "Downloading", subtitle: "2 items")
        let handle = FakeTaskHandle()
        try XCTUnwrap(scheduler.submissions.first).launched(handle)
        helper.report(done: 2, total: 2, fileFraction: 0, subtitle: nil)
        XCTAssertLessThan(handle.progress.last?.0 ?? 0, BackgroundWorkMachine.totalUnits, "never 100 % before finish")
        helper.finish(.failure)
        XCTAssertEqual(handle.completions, [false])
    }

    // MARK: Notifications

    func testNotifiesOnlyWithPermissionAlreadyGiven() {
        XCTAssertTrue(LeaveAppPolicy.mayNotify(.authorized))
        XCTAssertTrue(LeaveAppPolicy.mayNotify(.provisional))
        XCTAssertFalse(LeaveAppPolicy.mayNotify(.notDetermined), "never asks")
        XCTAssertFalse(LeaveAppPolicy.mayNotify(.denied))
    }

    func testWirelessNotificationWording() {
        func note(background: Bool = true, paused: Bool = false, cancelled: Bool = false,
                  requested: Int = 436, copied: Int, failed: Int = 0, waiting: Int = 0) -> ImportNotificationContent? {
            LeaveAppPolicy.wirelessNotification(camera: "GR IV", appInBackground: background, paused: paused,
                                                cancelledByPerson: cancelled, requested: requested, copied: copied,
                                                failed: failed, waiting: waiting)
        }
        XCTAssertNil(note(background: false, copied: 436), "in front the screen says it")
        XCTAssertNil(note(cancelled: true, copied: 10), "the person's own Stop needs no notification")
        XCTAssertNil(note(requested: 0, copied: 0))
        XCTAssertEqual(note(copied: 436), ImportNotificationContent(title: "GR IV: Done", body: "436 items copied."))
        XCTAssertEqual(note(paused: true, copied: 120),
                       ImportNotificationContent(title: "GR IV: Paused",
                                                 body: "The download paused at 120 of 436 when iOS stopped it in the background. Open the app to continue."))
        XCTAssertEqual(note(copied: 435, failed: 1)?.title, "GR IV: Needs You", "never Done with a failure")
        XCTAssertEqual(note(copied: 436, waiting: 1)?.title, "GR IV: Needs You", "never Done with photos still waiting for Photos")
        XCTAssertEqual(note(copied: 500)?.title, "GR IV: Done", "counts are clamped")
    }
}
