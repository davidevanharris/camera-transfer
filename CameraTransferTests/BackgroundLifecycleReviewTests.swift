import XCTest
@testable import CameraTransfer

/// Review 1228, background and lifecycle findings.
final class ImportLogTrimTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString).txt")
    }

    /// background-lifecycle-10: a trim cut inside "·" left a file the strict decoder read as empty.
    func testTrimStartsOnAWholeLine() throws {
        let line = "2026-12-28T10:00:00Z  Imported 1 \u{00B7} 2 \u{2026}\n"
        let data = Data(String(repeating: line, count: 200).utf8)
        for keep in stride(from: 1_000, to: 1_100, by: 1) {
            let cut = ImportLog.trimmed(data, keeping: keep)
            let text = try XCTUnwrap(String(data: cut, encoding: .utf8), "keep \(keep)")
            XCTAssertTrue(text.hasPrefix("2026-12-28"), "keep \(keep)")
        }
        XCTAssertEqual(ImportLog.trimmed(Data("short\n".utf8), keeping: 100), Data("short\n".utf8))
    }

    func testADamagedFirstByteDoesNotHideTheLog() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        var data = Data([0x80, 0xB7])
        data.append(Data(" broken start\nsecond line\nthird line\n".utf8))
        try data.write(to: url)
        let lines = ImportLog(fileURL: url).lines()
        XCTAssertEqual(lines.suffix(2), ["second line", "third line"])
    }
}

@MainActor
final class BackgroundLifecycleReviewTests: XCTestCase {
    // MARK: 02: an import's Pause is a pause on the Lock Screen

    func testImportPauseIsNotAStop() {
        var summary = ImportRunSummary()
        summary.cancelled = true
        summary.stopReason = .userStopped
        let header = ImportSessionState.Header(sessionID: "s1", sourceID: "card", sourceName: "Sample Card", options: ImportOptions(),
                                               units: [["a"], ["b"]], unitNames: ["A.JPG", "B.JPG"], startedAt: Date())
        let state = ImportSessionState(header: header)
        let paused = ImportBackgroundActivity.ending(summary: summary, state: state, pausedByPerson: true)
        XCTAssertEqual(paused.outcome, .paused)
        XCTAssertEqual(paused.cause, .you)
        let stopped = ImportBackgroundActivity.ending(summary: summary, state: state, pausedByPerson: false)
        XCTAssertEqual(stopped.outcome, .cancelled)
        XCTAssertNil(stopped.cause)
    }

    // MARK: 03 and 09: Library Analysis

    func testLibraryAnalysisPauseByYouIsAPause() {
        let ending = LibraryAnalysisModel.backgroundEnding(for: .user)
        XCTAssertEqual(ending.outcome, .paused, "was .cancelled: \"Library stopped\" beside a Resume button")
        XCTAssertEqual(ending.cause, .you)
        XCTAssertEqual(LibraryAnalysisModel.backgroundEnding(for: .expired).cause, .systemEnded)
    }

    func testAPausedLibraryRunKeepsItsDriver() {
        XCTAssertTrue(LibraryAnalysisModel.keepsDriver(after: .paused(.user)))
        XCTAssertTrue(LibraryAnalysisModel.keepsDriver(after: .paused(.expired)))
        XCTAssertFalse(LibraryAnalysisModel.keepsDriver(after: .finished))
    }

    /// night-library-07: a run iOS started as a processing task (no driver on the screen) is not stopped by
    /// the screen's grace time when the app leaves the screen.
    func testGraceTimeOnlyForARunTheScreenDrives() {
        XCTAssertFalse(LibraryAnalysisModel.beginsGraceTime(isRunning: true, surface: nil), "a processing task's run")
        XCTAssertTrue(LibraryAnalysisModel.beginsGraceTime(isRunning: true, surface: .liveActivity))
        XCTAssertFalse(LibraryAnalysisModel.beginsGraceTime(isRunning: true, surface: .system))
        XCTAssertFalse(LibraryAnalysisModel.beginsGraceTime(isRunning: false, surface: .liveActivity))
    }

    // MARK: 04: Best Photos videos pause for iOS, not stop

    func testBestPhotosVideosPauseForTheBackgroundAndWaitForTheApp() {
        let model = BestOfDayModel()
        model.pauseVideosForBackground()
        XCTAssertTrue(model.videosPausedForBackground, "waits for the app to be active again")
        XCTAssertFalse(model.stoppedByUser, "not the person's Stop")
        model.stopVideos()
        XCTAssertFalse(model.videosPausedForBackground)
    }

    // MARK: 05 and 06: the activity pill

    private func item(_ kind: ActivityKind, _ source: ActivitySource, _ instance: String = "") -> ActivityItem {
        ActivityItem(kind: kind, source: source, instance: instance, title: "x", detail: nil, progress: nil, status: .running,
                     place: .importList, startedAt: Date(timeIntervalSince1970: 0))
    }

    func testImportStepTwoIsOneJobOnThePill() {
        let merged = ActivityCenter.merge([item(.addingToPhotos, .model), item(.cardImport, .backgroundWork, "job"),
                                           item(.cardImport, .keepAwake)])
        XCTAssertEqual(merged.map(\.kind), [.addingToPhotos], "one job, so Pause and End Import stay")
        XCTAssertEqual(ActivityControls.controls(forPill: merged), [.pause, .endImport])
        var state = HomeDashboardState()
        state.activityKinds = [.addingToPhotos]
        XCTAssertTrue(HomeDashboardRule.runningKinds(state).isEmpty, "the import has its own card")
    }

    func testLibraryToolsShowsBesideAPausedCull() {
        let work = BackgroundWork(kind: .cullingAnalysis, scheduler: nil, isAppActive: { true })
        work.log = { _ in }
        let center = ActivityCenter()
        work.activityCenter = center
        work.pillSource = .model
        center.update(.cullAnalysis, source: .model, instance: "", title: "Analysis paused", detail: nil, progress: nil,
                      status: .paused)
        work.begin(title: "Library Tools", subtitle: "")
        XCTAssertEqual(center.activities.filter { $0.kind == .cullAnalysis }.count, 2)
        work.finish(.success)
    }

    // MARK: 11: only the overnight run is "Overnight analysis"

    func testOnlyTheOvernightRunIsFlaggedOvernight() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("trail-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        let trail = AnalysisTrail(url: url)
        trail.availableMB = { 100 }
        let slot = try XCTUnwrap(trail.begin())
        trail.note(.decode, slot: slot)
        XCTAssertEqual(trail.leftovers().first?.background, false, "a Cull analysis in the background is not overnight")
        AnalysisTrail.setOvernightRunning(true)
        trail.note(.decode, slot: slot)
        AnalysisTrail.setOvernightRunning(false)
        XCTAssertEqual(trail.leftovers().first?.background, true)
        trail.end(slot)
    }

    // MARK: 12 and 14: routing

    func testEveryRouteMarksTheRun() {
        let router = ShellRouter()
        XCTAssertFalse(router.routedThisRun)
        router.request(.cullLatest)
        XCTAssertTrue(router.routedThisRun, "the root view does not put Home back over it")
        XCTAssertEqual(router.pending, .cullLatest)
    }

    func testLibraryAnalysisNotificationOpensItsScreen() {
        XCTAssertEqual(NightReminderTapHandler.route(forNotification: LibraryAnalysisReminder.identifier), .libraryAnalysis)
        XCTAssertEqual(NightReminderTapHandler.route(forNotification: NightReminder.identifier), .continueReviewing)
        XCTAssertNil(NightReminderTapHandler.route(forNotification: "other"))
        let app = AppModel(services: AppServices(makeCameras: false))
        app.perform(.libraryAnalysis)
        XCTAssertEqual(app.selectedTab, .importer)
        XCTAssertEqual(app.importRoute, .libraryAnalysis)
    }

    // MARK: 13: the breadcrumb's last sentence fits the job

    func testBreadcrumbSentenceFitsTheKind() throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let analysis = try XCTUnwrap(RunBreadcrumb(kind: "cullingAnalysis", phase: .running, scene: .background, at: at)
            .verdict(now: at.addingTimeInterval(60)))
        XCTAssertFalse(analysis.contains("card"), analysis)
        let importing = try XCTUnwrap(RunBreadcrumb(kind: "importing", phase: .running, scene: .background, at: at)
            .verdict(now: at.addingTimeInterval(60)))
        XCTAssertTrue(importing.contains("Nothing on the card was changed"))
    }

    // MARK: 08: an undo's outcome shows

    func testUndoOutcomeShowsInTheBanner() {
        let center = UndoCenter()
        center.announce = { _ in }
        center.wait = { _ in }
        center.outcomeNoteDuration = 0
        center.postReportingOutcome("Added 3 to the album") {}
        center.undoCurrent()
        XCTAssertNil(center.outcomeNote)
        center.reportUndoOutcome("Photos did not take them out of the album.")
        XCTAssertEqual(center.outcomeNote, "Photos did not take them out of the album.")
        center.post("Something else") {}
        XCTAssertNil(center.outcomeNote, "a new offer replaces it")
        center.dismiss()
        center.reportUndoOutcome("Said by the screen", shows: false)
        XCTAssertNil(center.outcomeNote)
    }
}

/// 01: the App Endings screen froze compiling one regex per name per line.
final class DiagnosticsNameRegexTests: XCTestCase {
    func testOneCompiledListServesEveryLine() {
        let albums = (0..<300).map { "Sample album \($0)" }
        let context = RedactionContext(cardNames: ["SAMPLE_CARD"], albumNames: albums)
        let before = NameRegexCache.shared.compiled
        for index in 0..<200 {
            let line = DiagnosticsRedactor.redact("Added to Sample album \(index % 300) from SAMPLE_CARD", context: context)
            XCTAssertFalse(line.contains("Sample album"), line)
            XCTAssertFalse(line.contains("SAMPLE_CARD"), line)
        }
        XCTAssertLessThanOrEqual(NameRegexCache.shared.compiled - before, 2, "one per kind of name, not one per line")
    }

    func testLongestNameWins() {
        let context = RedactionContext(cardNames: ["SD card", "SD card 2"])
        XCTAssertEqual(DiagnosticsRedactor.redact("From SD card 2 now", context: context), "From <card> now")
    }

    @MainActor
    func testAlbumTitlesAreCapped() {
        XCTAssertLessThanOrEqual(AppDiagnostics.maxAlbumNames, 500)
    }
}
