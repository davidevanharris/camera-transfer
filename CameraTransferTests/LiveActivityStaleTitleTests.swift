import XCTest
@testable import CameraTransfer

/// A Live Activity the app stopped updating (iOS suspended or ended the app, or it was closed) turns stale:
/// it must not keep the running title ("Importing photos") beside "Open the app to go on".
@MainActor
final class LiveActivityStaleTitleTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)

    func testStaleRunningActivityReadsAsPausedWithOneIndicator() {
        let state = ImportActivityAttributes.ContentState(title: "Importing photos", phase: "Latest 2,000 photos",
                                                          done: 557, total: 1_939, state: .running,
                                                          staleTitle: "Import paused")
        XCTAssertEqual(state.shownTitle(isStale: false), "Importing photos")
        XCTAssertEqual(state.shownDetail(isStale: false), "Latest 2,000 photos")
        XCTAssertEqual(state.shownPercent(isStale: false), "28%")
        XCTAssertTrue(state.showsProgressRing(isStale: false))

        XCTAssertTrue(state.looksPaused(isStale: true))
        XCTAssertEqual(state.shownTitle(isStale: true), "Import paused", "never the running title once stale")
        XCTAssertEqual(state.shownDetail(isStale: true), JobStatusRules.openToContinue)
        XCTAssertNil(state.shownPercent(isStale: true), "no second \"Paused\" or a frozen percent beside the title")
        XCTAssertFalse(state.showsProgressRing(isStale: true), "the minimal island shows the pause symbol, not a ring")
    }

    func testAnOlderContentWithoutAStaleTitleStillSaysPaused() {
        let state = ImportActivityAttributes.ContentState(title: "Importing photos", state: .running)
        XCTAssertEqual(state.shownTitle(isStale: true), "Paused")
    }

    func testFinalStatesKeepTheirOwnWordsWhenStale() {
        let done = ImportActivityAttributes.ContentState(title: "Import finished", phase: "1,939 in Photos", state: .done,
                                                         staleTitle: "Import paused")
        XCTAssertEqual(done.shownTitle(isStale: true), "Import finished")
        XCTAssertEqual(done.shownDetail(isStale: true), "1,939 in Photos")
        let stopped = ImportActivityAttributes.ContentState(title: "Analysis stopped", state: .stopped, staleTitle: "Analysis paused")
        XCTAssertEqual(stopped.shownTitle(isStale: true), "Analysis stopped")
    }

    /// Every update the app sends carries the job's paused title, in the job table's words.
    func testEveryJobSendsItsPausedTitleForWhenItTurnsStale() throws {
        let cases: [(BackgroundWorkKind, String)] = [
            (.importing, "Import paused"), (.wirelessCatchUp, "Download paused"), (.rawPairing, "Pairing paused"),
            (.cullingAnalysis, "Analysis paused"), (.verifiedBackup, "Backup paused"), (.videoExport, "Export paused"),
            (.libraryAnalysis, "Library paused"),
        ]
        for (kind, paused) in cases {
            let presenter = FakeLiveActivityPresenter()
            var clock = t0
            let work = BackgroundWork(kind: kind, scheduler: nil, isAppActive: { true }, now: { clock })
            work.log = { _ in }
            work.activityCenter = nil
            let activity = ImportLiveActivity(kind: ImportActivityAttributes.Kind(kind), presenter: presenter, now: { clock },
                                              throttle: LiveActivityThrottle(minInterval: 3, keepAliveInterval: 30), usesTimer: false)
            activity.log = { _ in }
            work.liveActivity = activity
            work.begin(title: "Sample job", subtitle: "300 items")
            XCTAssertEqual(presenter.requests.first?.content.staleTitle, paused, "\(kind)")
            clock = t0.addingTimeInterval(5)
            work.report(done: 30, of: 300, verb: "Done")
            XCTAssertEqual(presenter.updates.last?.content.staleTitle, paused, "\(kind)")
            let shown = try XCTUnwrap(presenter.updates.last?.content)
            XCTAssertEqual(shown.shownTitle(isStale: true), paused, "\(kind)")
        }
    }

    /// A job with words of its own (Story Edit's transcribing) uses them, not a bare "Paused".
    func testCustomWordsReachTheStaleTitle() {
        let presenter = FakeLiveActivityPresenter()
        let work = BackgroundWork(kind: .storyEdit, scheduler: nil, isAppActive: { true }, now: { self.t0 })
        work.log = { _ in }
        work.activityCenter = nil
        work.customWords = .storyTranscribe
        let activity = ImportLiveActivity(kind: .editing, presenter: presenter, now: { self.t0 }, usesTimer: false)
        activity.log = { _ in }
        work.liveActivity = activity
        work.begin(title: "Transcribing", subtitle: "")
        XCTAssertEqual(presenter.requests.first?.content.title, "Transcribing videos")
        XCTAssertEqual(presenter.requests.first?.content.staleTitle, "Transcribing paused")
    }

    /// The app's own pause (the app left the screen) uses the same title as the stale state.
    func testPauseAndStaleSayTheSame() {
        let presenter = FakeLiveActivityPresenter()
        let activity = ImportLiveActivity(kind: .analysis, presenter: presenter, now: { self.t0 }, usesTimer: false)
        activity.log = { _ in }
        activity.start(LiveActivityProgress(title: "Analyzing photos", done: 1, total: 10))
        activity.pause()
        XCTAssertEqual(presenter.updates.last?.content.title, "Analysis paused")
        XCTAssertEqual(presenter.updates.last?.content.staleTitle, "Analysis paused")
    }

    /// A Wi-Fi download without a BackgroundWork uses the job table's running title.
    func testWirelessDownloadUsesTheTableTitle() {
        XCTAssertEqual(LiveActivityKeepAwake.title(for: .wirelessDownload), "Downloading photos")
    }
}
