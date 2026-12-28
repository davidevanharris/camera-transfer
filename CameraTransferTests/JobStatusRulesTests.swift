import XCTest
@testable import CameraTransfer

/// What a long job says on the Lock Screen (the system's indicator and the app's Live Activity).
final class JobStatusRulesTests: XCTestCase {
    private let allWords: [JobWords] = [.analysis, .videoAnalysis, .importing, .download, .pairing, .backup, .export, .libraryAnalysis,
                                        .generic(running: "Finding duplicates")]
    private let allStates: [JobState] = [.running, .paused, .stopped, .finished, .failed]

    // MARK: The owner's lock screen: "Analyzed 556 of 1939 / Task failed" beside "Paused · 557 of 1939"

    func testExpiredInTheBackgroundIsPausedNeverFailedNeverDone() {
        let job = JobSnapshot(state: .paused, done: 557, total: 1939, detail: "Latest 2000 photos")
        let title = JobStatusRules.title(.analysis, .paused)
        let subtitle = JobStatusRules.systemSubtitle(.analysis, job)
        XCTAssertEqual(title, "Analysis paused")
        XCTAssertEqual(subtitle, "Open the app to go on \u{00B7} 557 of 1,939")
        XCTAssertTrue(JobStatusRules.completesTaskSuccessfully(.paused), "false would make iOS show \"Task failed\"")
        XCTAssertFalse(JobStatusRules.showsFullProgress(.paused))
        for words in allWords {
            let line = (JobStatusRules.title(words, .paused) + " " + JobStatusRules.systemSubtitle(words, job)).lowercased()
            XCTAssertFalse(line.contains("fail"), line)
            XCTAssertFalse(line.contains("done"), line)
            XCTAssertFalse(line.contains("finished"), line)
            XCTAssertFalse(line.contains("ready"), line)
        }
    }

    func testAnInterruptedImportIsNeverReportedAsDone() {
        XCTAssertEqual(JobStatusRules.state(for: .paused), .paused)
        let job = JobSnapshot(state: .paused, done: 120, total: 800)
        XCTAssertEqual(JobStatusRules.title(.importing, .paused), "Import paused")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.importing, job), "Open the app to go on \u{00B7} 120 of 800")
        XCTAssertEqual(JobStatusRules.liveActivityDetail(.importing, job), "Open the app to go on")
    }

    func testARealErrorSaysFailedAndWhatToDo() {
        XCTAssertEqual(JobStatusRules.state(for: .failure), .failed)
        XCTAssertFalse(JobStatusRules.completesTaskSuccessfully(.failed), "a real failure keeps the system's exclamation mark")
        XCTAssertFalse(JobStatusRules.showsFullProgress(.failed))
        XCTAssertEqual(JobStatusRules.title(.importing, .failed), "Import needs you")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.importing, JobSnapshot(state: .failed, done: 5, total: 9)),
                       "Open the app to see what went wrong")
        XCTAssertEqual(JobStatusRules.liveActivityDetail(.importing, JobSnapshot(state: .failed)), JobStatusRules.openForDetails)
    }

    func testOnlyFinishedWorkFillsTheBarAndOnlyAFailureCompletesWithFalse() {
        for state in allStates {
            XCTAssertEqual(JobStatusRules.showsFullProgress(state), state == .finished, "\(state)")
            XCTAssertEqual(JobStatusRules.completesTaskSuccessfully(state), state != .failed, "\(state)")
        }
        XCTAssertEqual(JobStatusRules.state(for: .success), .finished)
        XCTAssertEqual(JobStatusRules.state(for: .cancelled), .stopped)
    }

    // MARK: Wording per state

    func testRunningFinishedAndStoppedWording() {
        let running = JobSnapshot(state: .running, done: 557, total: 1939, detail: "Latest 2000 photos")
        XCTAssertEqual(JobStatusRules.title(.analysis, .running), "Analyzing photos")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.analysis, running), "557 of 1,939", "the count, not the source name")
        XCTAssertEqual(JobStatusRules.liveActivityDetail(.analysis, running), "Latest 2000 photos",
                       "the Live Activity shows the count beside it")

        let finished = JobSnapshot(state: .finished, done: 1939, total: 1939)
        XCTAssertEqual(JobStatusRules.title(.analysis, .finished), "Photos ready to review")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.analysis, finished), "1,939 analyzed")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.importing, finished), "1,939 in Photos")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.export, JobSnapshot(state: .finished, fraction: 1)), "Ready in the app")

        let stopped = JobSnapshot(state: .stopped, done: 40, total: 100)
        XCTAssertEqual(JobStatusRules.title(.download, .stopped), "Download stopped")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.download, stopped), "40 of 100 done")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.download, JobSnapshot(state: .stopped)), "What was done is kept")
    }

    func testRunningWithoutACountUsesTheDetailThenThePercent() {
        XCTAssertEqual(JobStatusRules.systemSubtitle(.export, JobSnapshot(state: .running, fraction: 0.426)), "42%")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.export, JobSnapshot(state: .running, fraction: 0.4, detail: "Preparing")),
                       "Preparing")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.export, JobSnapshot(state: .running)), "")
    }

    func testGenericWordsKeepTheJobsOwnRunningTitle() {
        let words = JobWords.generic(running: "Finding duplicates")
        XCTAssertEqual(JobStatusRules.title(words, .running), "Finding duplicates")
        XCTAssertEqual(JobStatusRules.title(words, .paused), "Paused")
        XCTAssertNil(JobWords.forKind(.storyEdit))
        XCTAssertEqual(JobWords.forKind(.cullingAnalysis), .analysis)
        XCTAssertEqual(JobWords.forKind(.wirelessCatchUp), .download)
    }

    /// The smallest iPhone's Lock Screen at the default text size: titles within 22 characters, the
    /// second line within 40 (a paused line may run longer only by its trailing count; the instruction
    /// comes first). Checked by length here; only a device shows the pixels.
    func testLinesFitTheSmallestLockScreen() {
        let big = 99_999
        for words in allWords {
            for state in allStates {
                let title = JobStatusRules.title(words, state)
                XCTAssertLessThanOrEqual(title.count, 22, title)
                let job = JobSnapshot(state: state, done: big - 1, total: big)
                let subtitle = JobStatusRules.systemSubtitle(words, job)
                XCTAssertTrue(subtitle.count <= 40 || subtitle.hasPrefix(JobStatusRules.openToContinue), subtitle)
                XCTAssertLessThanOrEqual(JobStatusRules.liveActivityDetail(words, job).count, 40)
            }
            for cause in allCauses {
                let job = JobSnapshot(state: .paused, pauseCause: cause, done: big - 1, total: big)
                let detail = JobStatusRules.liveActivityDetail(words, job)
                // Two lines, what happened then what to do, each within one Lock Screen line.
                let lines = detail.components(separatedBy: "\n")
                XCTAssertEqual(lines.count, 2, detail)
                for line in lines { XCTAssertLessThanOrEqual(line.count, JobStatusRules.lockScreenLineLimit, line) }
                XCTAssertTrue(JobStatusRules.systemSubtitle(words, job).hasPrefix(cause.instruction), "what to do comes before the count")
            }
        }
    }

    // MARK: The owner's lock screen: "Analysis paused / Open the app to continue" did not say why

    private let allCauses: [JobPauseCause] = [.appNotOnScreen, .systemEnded, .you, .hot, .lowPower]

    func testAPausedJobSaysWhyThenWhatToDo() {
        let job = JobSnapshot(state: .paused, pauseCause: .appNotOnScreen, done: 1159, total: 1903)
        // The owner's Lock Screen read "App not on screen · Open to continue" (jargon, and it wrapped).
        XCTAssertEqual(JobStatusRules.liveActivityDetail(.analysis, job), "Paused when you left the app\nOpen the app to go on")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.analysis, job), "Open the app to go on \u{00B7} 1,159 of 1,903")
        XCTAssertEqual(JobStatusRules.pausedLine(.systemEnded), "iOS paused it in the background\nOpen the app to go on")
        XCTAssertEqual(JobStatusRules.pausedLine(.you), "You paused it\nTap Resume in the app", "opening the app does not resume a pause you chose")
        XCTAssertEqual(JobStatusRules.pausedLine(.hot), "Paused: the device is too warm\nOpen the app once it has cooled")
        XCTAssertEqual(JobStatusRules.pausedLine(.lowPower), "Paused for Low Power Mode\nOpen the app to go on")
        for cause in allCauses {
            XCTAssertLessThanOrEqual(cause.words.count, JobStatusRules.lockScreenLineLimit, cause.words)
            XCTAssertLessThanOrEqual(cause.instruction.count, JobStatusRules.lockScreenLineLimit, cause.instruction)
        }
        XCTAssertEqual(JobStatusRules.pausedLine(nil), JobStatusRules.openToContinue, "no known cause: the instruction alone")
        XCTAssertEqual(Set(allCauses.map(\.words)).count, allCauses.count, "every cause reads differently")
    }

    func testCountsAreGroupedTheSameEverywhere() {
        XCTAssertEqual(JobStatusRules.grouped(1939), "1,939")
        XCTAssertEqual(JobStatusRules.grouped(1_234_567), "1,234,567")
        XCTAssertEqual(JobStatusRules.grouped(12), "12")
        XCTAssertEqual(JobStatusRules.grouped(-3), "0")
        XCTAssertEqual(JobStatusRules.countLine(done: 557, total: 1939), "557 of 1,939")
        XCTAssertEqual(JobStatusRules.countLine(done: 2000, total: 1939), "1,939 of 1,939", "never more done than in total")
        XCTAssertNil(JobStatusRules.countLine(done: 3, total: 0))
        // The widget draws the same count from the shared attributes.
        let state = ImportActivityAttributes.ContentState(title: "T", done: 557, total: 1939)
        XCTAssertEqual(state.countLine, JobStatusRules.countLine(done: 557, total: 1939))
        XCTAssertTrue(state.showsCountBesideDetail)
        XCTAssertFalse(ImportActivityAttributes.ContentState(title: "T", done: 1, total: 1, state: .done).showsCountBesideDetail)
    }

    // MARK: One surface

    func testOneSurfaceAtATime() {
        XCTAssertEqual(JobStatusRules.surface(continuedTaskHoldsJob: true), .system)
        XCTAssertEqual(JobStatusRules.surface(continuedTaskHoldsJob: false), .liveActivity)
    }

    @MainActor
    func testBothSurfacesReadOneCount() throws {
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: scheduler, isAppActive: { false },
                                  now: { Date(timeIntervalSince1970: 1_800_000_000) }, heartbeatInterval: 3600,
                                  bundleID: "example.app")
        work.log = { _ in }
        work.activityCenter = nil
        work.begin(title: "Analyzing Latest 2000 photos", subtitle: "1939 photos")
        let handle = FakeTaskHandle()
        scheduler.submissions[0].launched(handle)
        // Many reports inside one second: the system's text is throttled, so the last one is held back...
        for done in 550...557 { work.report(done: done, of: 1939, verb: "Analyzed", subtitle: "Latest 2000 photos") }
        XCTAssertEqual(work.liveActivityProgress.contentState(now: Date()).countLine, "557 of 1,939")
        // ...and still goes out with the pause: the system's last words carry the same count.
        scheduler.submissions[0].expired(handle)
        XCTAssertEqual(handle.titles.last?.1, "Open the app to go on \u{00B7} 557 of 1,939")
        XCTAssertEqual(handle.completions.first, true)
    }

    @MainActor
    func testAPauseInTheAppAndAStopNeverReadAsFailed() throws {
        for outcome in [BackgroundWorkOutcome.paused, .cancelled, .success] {
            let scheduler = FakeTaskScheduler()
            let work = BackgroundWork(kind: .importing, scheduler: scheduler, isAppActive: { true },
                                      now: { Date(timeIntervalSince1970: 1_800_000_000) }, heartbeatInterval: 3600,
                                      bundleID: "example.app")
            work.log = { _ in }
            work.activityCenter = nil
            work.begin(title: "Importing from Card", subtitle: "10 items")
            let handle = FakeTaskHandle()
            scheduler.submissions[0].launched(handle)
            work.report(fraction: 0.5, subtitle: "5 of 10 in Photos", done: 5, total: 10)
            work.finish(outcome)
            XCTAssertEqual(handle.completions, [true], "\(outcome)")
            XCTAssertEqual(handle.progress.last?.0 == BackgroundWorkMachine.totalUnits, outcome == .success, "\(outcome)")
        }
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .importing, scheduler: scheduler, isAppActive: { true },
                                  now: { Date(timeIntervalSince1970: 1_800_000_000) }, heartbeatInterval: 3600,
                                  bundleID: "example.app")
        work.log = { _ in }
        work.activityCenter = nil
        work.begin(title: "Importing from Card", subtitle: "10 items")
        let handle = FakeTaskHandle()
        scheduler.submissions[0].launched(handle)
        work.finish(.failure)
        XCTAssertEqual(handle.completions, [false])
        XCTAssertEqual(handle.titles.last?.0, "Import needs you")
    }

    // MARK: The owner's Lock Screen: "Analysis paused" over "1,985 of 1,985"

    func testAPauseOrStopAfterTheLastItemIsFinished() {
        let outcomes: [BackgroundWorkOutcome] = [.paused, .cancelled, .success, .failure]
        let counts: [(Int?, Int?)] = [(nil, nil), (0, 0), (0, 10), (9, 10), (10, 10), (11, 10), (1_985, 1_985), (5, nil), (nil, 5)]
        for outcome in outcomes {
            for (done, total) in counts {
                let result = JobStatusRules.outcome(outcome, done: done, total: total)
                let complete = (total ?? 0) > 0 && (done ?? -1) >= (total ?? 0)
                switch outcome {
                case .paused, .cancelled:
                    XCTAssertEqual(result, complete ? .success : outcome, "\(outcome) \(String(describing: done)) of \(String(describing: total))")
                case .success, .failure:
                    XCTAssertEqual(result, outcome, "a finished or failed job keeps its outcome")
                }
            }
        }
    }

    func testAFinishedPauseNeverTellsYouToOpenTheApp() {
        for cause in allCauses {
            let outcome = JobStatusRules.outcome(.paused, done: 1_985, total: 1_985)
            let state = JobStatusRules.state(for: outcome)
            let job = JobSnapshot(state: state, pauseCause: cause, done: 1_985, total: 1_985)
            XCTAssertEqual(JobStatusRules.title(.analysis, state), "Photos ready to review")
            XCTAssertEqual(JobStatusRules.liveActivityDetail(.analysis, job), "1,985 analyzed")
            XCTAssertFalse(JobStatusRules.systemSubtitle(.analysis, job).contains("Open"))
        }
    }

    @MainActor
    func testAPauseAfterTheLastPhotoTellsTheSystemItIsFinished() {
        let scheduler = FakeTaskScheduler()
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: scheduler, isAppActive: { false },
                                  now: { Date(timeIntervalSince1970: 1_800_000_000) }, heartbeatInterval: 3600,
                                  bundleID: "example.app")
        work.log = { _ in }
        work.activityCenter = nil
        work.begin(title: "Analyzing", subtitle: "1985 photos")
        let handle = FakeTaskHandle()
        scheduler.submissions[0].launched(handle)
        work.report(done: 1_985, of: 1_985, verb: "Analyzed", subtitle: "")
        // The app left the screen as the last photo finished.
        work.finish(.paused, pauseCause: .appNotOnScreen)
        XCTAssertEqual(handle.titles.last?.0, "Photos ready to review")
        XCTAssertEqual(handle.titles.last?.1, "1,985 analyzed")
        XCTAssertEqual(handle.completions.last, true)
    }
}
