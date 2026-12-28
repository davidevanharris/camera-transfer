import XCTest
import UIKit
@testable import CameraTransfer

/// Pass 4 ("Unhelpful text, sloppy interface"): counts kept with their nouns in headlines, done states
/// that say what happened once and what to do, and Lock Screen lines that fit and say what to do.
final class PolishPassTests: XCTestCase {
    // MARK: Headlines keep a count with its noun

    func testAHeadlineNeverBreaksACountFromItsNoun() {
        let nbsp = "\u{00A0}"
        XCTAssertEqual(HeadlineText.keepingCounts("544 photos and 1 video added"),
                       "544\(nbsp)photos and 1\(nbsp)video added")
        XCTAssertEqual(HeadlineText.keepingCounts("1,089 files"), "1,089\(nbsp)files", "grouped numbers too")
        XCTAssertEqual(HeadlineText.keepingCounts("Kept 12 of 40"), "Kept 12\(nbsp)of 40")
        XCTAssertEqual(HeadlineText.keepingCounts("Nothing to do"), "Nothing to do", "no number: unchanged")
        XCTAssertEqual(HeadlineText.keepingCounts("Added 3"), "Added 3", "a number at the end: unchanged")
        XCTAssertEqual(HeadlineText.keepingCounts("2025 · 4 photos"), "2025 · 4\(nbsp)photos", "only before a word")
        XCTAssertEqual(HeadlineText.keepingCounts(""), "")
    }

    // MARK: Delete from Card

    func testDeleteFromCardSaysWhatHappenedInOneSentence() {
        XCTAssertEqual(DeleteFromCardWording.result(deleted: 1_089, failed: 0), "Deleted 1,089 files from the card.")
        XCTAssertEqual(DeleteFromCardWording.result(deleted: 1, failed: 0), "Deleted 1 file from the card.")
        XCTAssertEqual(DeleteFromCardWording.result(deleted: 1_086, failed: 3),
                       "Deleted 1,086 files from the card. 3 files are still on it.")
        XCTAssertEqual(DeleteFromCardWording.result(deleted: 4, failed: 1), "Deleted 4 files from the card. 1 file is still on it.")
        XCTAssertEqual(DeleteFromCardWording.result(deleted: 0, failed: 5), "Nothing was deleted. 5 files are still on the card.",
                       "never \u{201C}Deleted 0 files\u{201D}")
        XCTAssertEqual(DeleteFromCardWording.result(deleted: 0, failed: 0), "Nothing was deleted from the card.")
    }

    // MARK: Wi-Fi download

    func testAPausedDownloadSaysThePauseOnce() {
        var session = WirelessSession(camera: .olympus, origin: .autoTransfer)
        session.results = [WirelessUnitResult(name: "P1.JPG", isVideo: false, isPair: false, localFiles: [], outcome: .cancelled)]
        session.pausedForBackground = true
        XCTAssertTrue(session.line.hasPrefix("Paused"), "a line starts with a capital: \(session.line)")
        XCTAssertEqual(session.summaryLine(includingStop: false), "", "the screen's own pause sentence says it")
    }

    // MARK: Lock Screen, Dynamic Island and Watch

    /// Every job's words: a title that fits (22 characters), lines that fit (32 per line), and a paused or
    /// failed job that says what to do. The table is printed for the report.
    func testEveryJobStateFitsAndSaysWhatToDo() {
        var jobs: [(String, JobWords)] = BackgroundWorkKind.allCases.compactMap { kind in
            JobWords.forKind(kind).map { (kind.rawValue, $0) }
        }
        jobs.append(("storyTranscribe", .storyTranscribe))
        jobs.append(("storySave", .storySave))
        for job in [LibraryToolsModel.Job.index, .duplicates, .health, .subjects, .album] {
            jobs.append(("libraryTools.\(job.rawValue)", job.words))
        }
        let snapshots: [(String, JobSnapshot)] = [
            ("running", JobSnapshot(state: .running, done: 557, total: 1_939, detail: "Latest 2,000 photos")),
            ("paused", JobSnapshot(state: .paused, done: 557, total: 1_939)),
            ("paused (you)", JobSnapshot(state: .paused, pauseCause: .you, done: 557, total: 1_939)),
            ("paused (left app)", JobSnapshot(state: .paused, pauseCause: .appNotOnScreen, done: 557, total: 1_939)),
            ("paused (warm)", JobSnapshot(state: .paused, pauseCause: .hot, done: 557, total: 1_939)),
            ("stopped", JobSnapshot(state: .stopped, done: 557, total: 1_939)),
            ("finished", JobSnapshot(state: .finished, done: 1_939, total: 1_939)),
            ("failed", JobSnapshot(state: .failed, done: 557, total: 1_939)),
        ]
        var table = ["| Job | State | Title | System line | Live Activity line |", "|---|---|---|---|---|"]
        for (name, words) in jobs {
            for (stateName, job) in snapshots {
                let title = JobStatusRules.title(words, job.state)
                let system = JobStatusRules.systemSubtitle(words, job)
                let live = JobStatusRules.liveActivityDetail(words, job)
                XCTAssertLessThanOrEqual(title.count, 22, "\(name) \(stateName): \(title)")
                XCTAssertFalse(title.isEmpty, "\(name) \(stateName)")
                for line in live.split(separator: "\n") {
                    XCTAssertLessThanOrEqual(line.count, JobStatusRules.lockScreenLineLimit, "\(name) \(stateName): \(line)")
                }
                if job.state == .failed || (job.state == .paused && job.pauseCause != nil) {
                    XCTAssertLessThanOrEqual(system.count, JobStatusRules.lockScreenLineLimit + 14, "\(name) \(stateName): \(system)")
                }
                if job.state == .paused || job.state == .failed {
                    let instruction = live.split(separator: "\n").last.map(String.init) ?? ""
                    XCTAssertTrue(instruction.hasPrefix("Open") || instruction.hasPrefix("Tap"),
                                  "\(name) \(stateName) says what to do: \(live)")
                }
                XCTAssertNotEqual(title, "Finished", "\(name): a finished job says what finished")
                table.append("| \(name) | \(stateName) | \(title) | \(system) | \(live.replacingOccurrences(of: "\n", with: " / ")) |")
            }
        }
        print("JOB-TABLE-BEGIN\n" + table.joined(separator: "\n") + "\nJOB-TABLE-END")
    }

    func testTheFailedLineFitsOneLockScreenLine() {
        XCTAssertLessThanOrEqual(JobStatusRules.openForDetails.count, JobStatusRules.lockScreenLineLimit)
        XCTAssertLessThanOrEqual(JobStatusRules.openToContinue.count, JobStatusRules.lockScreenLineLimit)
        XCTAssertLessThanOrEqual(JobStatusRules.resumeInApp.count, JobStatusRules.lockScreenLineLimit)
    }

    // MARK: The shell's row never covers a screen's own bottom bar

    func testTheStackReservesExactlyWhatTheRowCovers() {
        // A 844-point stack whose safe area already holds the tab bar (83): the row's top at 700 needs 144.
        XCTAssertEqual(ShellStackInsetRule.additionalBottom(rowTop: 700, stackBottom: 844, stackSafeBottom: 83, currentAdditional: 0), 61)
        // Already applied: the same answer, not a growing one.
        XCTAssertEqual(ShellStackInsetRule.additionalBottom(rowTop: 700, stackBottom: 844, stackSafeBottom: 144, currentAdditional: 61), 61)
        // Nothing shown: nothing reserved.
        XCTAssertEqual(ShellStackInsetRule.additionalBottom(rowTop: nil, stackBottom: 844, stackSafeBottom: 144, currentAdditional: 61), 0)
        // If iOS ever passes the SwiftUI inset through itself, nothing is added twice.
        XCTAssertEqual(ShellStackInsetRule.additionalBottom(rowTop: 700, stackBottom: 844, stackSafeBottom: 150, currentAdditional: 0), 0)
        XCTAssertEqual(ShellStackInsetRule.additionalBottom(rowTop: .nan, stackBottom: 844, stackSafeBottom: 83, currentAdditional: 0), 0)
    }

    @MainActor
    func testAScreenPushedInATabsStackLaysOutAboveTheRow() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let tab = UIViewController()
        window.rootViewController = tab
        window.isHidden = false
        let screen = UIViewController()
        let stack = UINavigationController(rootViewController: screen)
        tab.addChild(stack)
        stack.view.frame = tab.view.bounds
        tab.view.addSubview(stack.view)
        stack.didMove(toParent: tab)
        let bridge = ShellStackInset.Controller()
        tab.addChild(bridge)
        tab.view.addSubview(bridge.view)
        bridge.didMove(toParent: tab)
        window.layoutIfNeeded()

        let pushed = UIViewController()
        stack.pushViewController(pushed, animated: false)
        window.layoutIfNeeded()
        let before = pushed.view.safeAreaInsets.bottom

        // The Undo message's top, 120 points above the stack's bottom edge.
        bridge.reserves = true
        bridge.rowTopOverride = 844 - 120
        bridge.apply()
        window.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(pushed.view.safeAreaInsets.bottom, 120 - 0.5,
                                    "a pushed screen's bottom bar sits above the row (was \(before))")
        // The stack's first screen (under the pushed one, out of the window now) gets it through the stack.
        XCTAssertGreaterThanOrEqual(stack.additionalSafeAreaInsets.bottom, 120 - 0.5, "the whole stack reserves it")

        bridge.reserves = false
        bridge.apply()
        window.layoutIfNeeded()
        XCTAssertEqual(stack.additionalSafeAreaInsets.bottom, 0, "the space goes when the message does")
        window.isHidden = true
    }

    func testOnlyWhatIsDrawnOverTheScreenReservesSpace() {
        XCTAssertTrue(ShellBottomAccessory.reserves(.undo, ringInSideMargin: false, screenHasMainButton: true))
        XCTAssertTrue(ShellBottomAccessory.reserves(.undoWithRing, ringInSideMargin: true, screenHasMainButton: false))
        XCTAssertTrue(ShellBottomAccessory.reserves(.pill, ringInSideMargin: false, screenHasMainButton: false))
        XCTAssertTrue(ShellBottomAccessory.reserves(.ring, ringInSideMargin: false, screenHasMainButton: false))
        XCTAssertFalse(ShellBottomAccessory.reserves(.ring, ringInSideMargin: true, screenHasMainButton: false), "side margin")
        XCTAssertFalse(ShellBottomAccessory.reserves(.ring, ringInSideMargin: false, screenHasMainButton: true), "not drawn")
        XCTAssertFalse(ShellBottomAccessory.reserves(.hidden, ringInSideMargin: false, screenHasMainButton: false))
    }

    // MARK: Cull Finish results

    func testCullFinishResultsAreSentencesWithNouns() {
        var result = CullKeeperImportResult()
        result.added = 6
        XCTAssertEqual(result.summary, "Added 6 photos to Photos.")
        result.added = 1_204
        result.skippedForSpace = ["a", "b"]
        result.failures = ["c"]
        XCTAssertEqual(result.summary,
                       "Added 1,204 photos to Photos. 2 photos were not imported: not enough space. 1 photo could not be imported.")
        XCTAssertEqual(CullKeeperImportResult().summary, "Nothing was imported.")
        var stopped = CullKeeperImportResult()
        stopped.cancelled = true
        XCTAssertEqual(stopped.summary, "Stopped before anything was imported.")
        stopped.copied = 1
        XCTAssertEqual(stopped.summary, "Copied 1 photo into this app. Stopped before the rest.")

        var sidecars = CullSidecarPlanner.Outcome()
        sidecars.written = 1
        XCTAssertEqual(sidecars.summary, "Wrote 1 XMP sidecar.", "never \u{201C}1 sidecars\u{201D}")
        sidecars.written = 0
        sidecars.skippedExisting = 3
        XCTAssertEqual(sidecars.summary, "No XMP sidecars were written. 3 photos already had one and were left as they were.")
    }

    // MARK: Done states

    func testCullFinishCountsBreakOnlyBetweenParts() {
        XCTAssertEqual(CullFinishWording.countsParts(kept: 6, rejected: 24, notReviewed: 3), ["6 kept", "24 rejected", "3 not reviewed"])
        XCTAssertEqual(CullFinishWording.countsLine(kept: 1_204, rejected: 0, notReviewed: 0), "1,204 kept \u{00B7} 0 rejected")
    }

    func testLibraryAnalysisSaysEachFactOnceAndWhatToDo() {
        XCTAssertEqual(LibraryAnalysisWording.failed(2), "2 photos", "beside \u{201C}Could not read\u{201D}, not \u{201C}2 could not be read\u{201D}")
        XCTAssertEqual(LibraryAnalysisWording.notOnDevice(1), "1 photo")
        XCTAssertEqual(LibraryAnalysisWording.notOnDevice(1_141), "1,141 photos")
        var state = LARunState()
        state.phase = .running
        let line = LibraryAnalysisWording.status(state: state, progress: LAProgress(), isRunning: false, access: .full)
        XCTAssertFalse(line.contains("when the app is open"), "read in the open app: \(line)")
        XCTAssertTrue(line.contains("Resume"), line)
    }

    func testTheSavedStoryVideoSaysWhereItIsThenItsDetails() {
        XCTAssertEqual(StorySavedWording.details(version: 2, duration: "0:27", resolution: "1080p", bytes: 14_600_000).first, "Version 2")
        XCTAssertEqual(JobWords.storySave.finished, "Video saved")
        XCTAssertEqual(JobStatusRules.systemSubtitle(.storySave, JobSnapshot(state: .finished)), "It is in Photos",
                       "not \u{201C}Ready in the app\u{201D}: the video is in Photos")
        XCTAssertEqual(JobWords.storyTranscribe.running, "Transcribing videos")
    }
}
