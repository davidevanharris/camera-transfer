import XCTest
@testable import CameraTransfer

@MainActor
final class ShellActivityCenterTests: XCTestCase {
    private func item(_ kind: ActivityKind, _ source: ActivitySource, instance: String = "", at seconds: TimeInterval = 0) -> ActivityItem {
        ActivityItem(kind: kind, source: source, instance: instance, title: kind.defaultTitle, detail: nil, progress: nil,
                     status: .running, place: kind.defaultPlace, startedAt: Date(timeIntervalSince1970: seconds))
    }

    func testMostSpecificReporterWinsPerKind() {
        let merged = ActivityCenter.merge([
            item(.cardImport, .keepAwake, at: 1),
            item(.cardImport, .backgroundWork, at: 2),
            item(.cardImport, .model, at: 3),
            item(.wifiDownload, .keepAwake, at: 0)
        ])
        XCTAssertEqual(merged.map(\.kind), [.wifiDownload, .cardImport], "oldest first, one per kind")
        XCTAssertEqual(merged.last?.source, .model)
    }

    func testInstancesOfOneKindAllShow() {
        let merged = ActivityCenter.merge([
            item(.wifiDownload, .model, instance: "ricoh", at: 1),
            item(.wifiDownload, .model, instance: "olympus", at: 2),
            item(.wifiDownload, .keepAwake, at: 0)
        ])
        XCTAssertEqual(merged.map(\.instance), ["ricoh", "olympus"], "the generic keep-awake report is hidden")
    }

    func testUpdateEndAndSummary() {
        let center = ActivityCenter()
        var clock = Date(timeIntervalSince1970: 100)
        center.now = { clock }
        XCTAssertNil(ActivityCenter.summary(center.activities))
        center.update(.backup, verb: "Backing up", done: 1, total: 4)
        XCTAssertEqual(ActivityCenter.summary(center.activities), "Backing up \u{00B7} 1 of 4")
        XCTAssertEqual(center.activities.first?.progress ?? 0, 0.25, accuracy: 0.0001)
        clock += 1
        center.update(.cullAnalysis, title: "Analyzing")
        XCTAssertEqual(ActivityCenter.summary(center.activities), "2 running")
        XCTAssertEqual(ActivityCenter.summaryDetail(center.activities), "Backup \u{00B7} Cull")
        XCTAssertEqual(ActivityCenter.overallProgress(center.activities) ?? 0, 0.25, accuracy: 0.0001,
                       "only measurable ones count")
        center.end(.backup)
        center.end(.cullAnalysis)
        XCTAssertTrue(center.activities.isEmpty)
        center.end(.cullAnalysis)
    }

    func testCollapsedPillFollowsTheRealStates() {
        XCTAssertNil(StatusWording.collapsed([]))
        XCTAssertEqual(StatusWording.collapsed([.running, .preparing]), "2 running")
        XCTAssertEqual(StatusWording.collapsed([.running, .paused]), "1 running, 1 paused")
        XCTAssertEqual(StatusWording.collapsed([.paused, .paused]), "2 paused")
        XCTAssertEqual(StatusWording.collapsed([.needsYou]), "Needs You")
        XCTAssertEqual(StatusWording.collapsed([.needsYou, .couldnt]), "2 need you")
        XCTAssertEqual(StatusWording.collapsed([.running, .needsYou]), "1 needs you, 1 running")
        XCTAssertEqual(StatusWording.collapsed([.done, .partlyDone]), "Done")
        XCTAssertEqual(StatusWording.collapsed([.done, .running]), "1 running, 1 done")
        XCTAssertEqual(StatusWording.collapsed([.needsYou, .running, .paused, .done]), "1 needs you, 3 more")
        for statuses: [StatusKind] in [[.paused, .paused], [.needsYou, .done], [.done, .done], [.waiting, .paused]] {
            XCTAssertFalse(StatusWording.collapsed(statuses)!.contains("running"), "\(statuses)")
        }
    }

    func testSmallProgressStepsAreThrottled() {
        let center = ActivityCenter()
        let clock = Date(timeIntervalSince1970: 100)
        center.now = { clock }
        center.update(.cardImport, title: "Importing", progress: 0.10)
        center.update(.cardImport, title: "Importing", progress: 0.105)
        XCTAssertEqual(center.activities.first?.progress ?? 0, 0.10, accuracy: 0.0001, "a tiny step within 0.5 s waits")
        center.update(.cardImport, title: "Importing", progress: 0.2)
        XCTAssertEqual(center.activities.first?.progress ?? 0, 0.2, accuracy: 0.0001)
        center.update(.cardImport, title: "Importing 2", progress: 0.2)
        XCTAssertEqual(center.activities.first?.title, "Importing 2", "title changes always show")
    }

    func testSyncReplacesOnlyItsOwnSource() {
        let center = ActivityCenter()
        center.update(.backup, source: .backgroundWork)
        center.sync(source: .model, items: [item(.cardImport, .model)])
        XCTAssertEqual(Set(center.activities.map(\.kind)), [.backup, .cardImport])
        center.sync(source: .model, items: [])
        XCTAssertEqual(center.activities.map(\.kind), [.backup])
    }

    func testHooksMapReasonsAndWorkKinds() {
        XCTAssertEqual(ActivityKind.from(KeepAwake.Reason.wirelessDownload), .wifiDownload)
        XCTAssertEqual(ActivityKind.from(.importing, awake: [.cullImport]), .cullImport)
        XCTAssertEqual(ActivityKind.from(.importing, awake: [.cardImport, .cullImport]), .cardImport)
        XCTAssertEqual(ActivityKind.from(.cullingAnalysis, awake: []), .cullAnalysis)
        XCTAssertEqual(AppModel.tab(for: .camera(.ricoh)), .importer)
        XCTAssertEqual(AppModel.tab(for: .cull), .cull)
    }

    func testBackgroundWorkReportsIntoTheCenter() {
        let center = ActivityCenter()
        let work = BackgroundWork(kind: .verifiedBackup, scheduler: nil)
        work.activityCenter = center
        work.begin(title: "Backing up", subtitle: "80 files")
        XCTAssertEqual(center.activities.first?.kind, .backup)
        XCTAssertEqual(center.activities.first?.detail, "80 files")
        work.report(fraction: 0.5, title: "Backed up 40 of 80")
        XCTAssertEqual(center.activities.first?.title, "Backed up 40 of 80")
        work.finish(.success)
        XCTAssertEqual(center.activities.first?.status, .done, "the result stays for a few seconds")
        center.end(.backup, source: .backgroundWork, instance: work.instance)
        XCTAssertTrue(center.activities.isEmpty)
    }

    func testTimeEstimateWaitsUntilTheRateSettles() {
        var estimate = TimeEstimate()
        let start = Date(timeIntervalSince1970: 0)
        estimate.add(done: 0, total: 1000, at: start)
        XCTAssertEqual(estimate.text, "Estimating\u{2026}")
        estimate.add(done: 10, total: 1000, at: start.addingTimeInterval(1))
        XCTAssertFalse(estimate.isSettled, "too early")
        for second in 2...12 {
            estimate.add(done: Double(second * 10), total: 1000, at: start.addingTimeInterval(Double(second)))
        }
        XCTAssertTrue(estimate.isSettled)
        XCTAssertEqual(estimate.text, "About 1 min left", "880 left at 10 per second")
        XCTAssertEqual(TimeEstimate.text(seconds: 30), "Less than a minute left")
        XCTAssertEqual(TimeEstimate.text(seconds: 3 * 3600 + 20 * 60), "About 3 h 20 min left")
    }

    func testStatusWordingForHistory() {
        var entry = ImportHistoryEntry(id: "x", sourceName: "Card", startedAt: Date(), endedAt: Date(), outcome: .finished,
                                       destination: "", imported: 3, alreadyImported: 0, notImported: 0, remaining: 0,
                                       cause: nil, problems: [])
        XCTAssertEqual(StatusWording.kind(for: entry), .done)
        entry.outcome = .stopped
        entry.stopReason = .systemPaused
        entry.remaining = 5
        XCTAssertEqual(StatusWording.kind(for: entry), .paused)
        entry.stopReason = .userStopped
        XCTAssertEqual(StatusWording.kind(for: entry), .stopped)
        entry.stopReason = .storageFull
        XCTAssertEqual(StatusWording.kind(for: entry), .needsYou)
        entry.outcome = .finishedWithProblems
        entry.notImported = 2
        XCTAssertEqual(StatusWording.kind(for: entry), .partlyDone)
        XCTAssertEqual(StatusWording.detail(for: entry), "2 items couldn't be imported")
        for kind in StatusKind.allCases { XCTAssertFalse(kind.word.isEmpty); XCTAssertFalse(kind.symbol.isEmpty) }
        XCTAssertEqual(StatusKind.allCases.count, 10)
        let items = [StatusKind.paused, .running, .needsYou].map { status -> ActivityItem in
            var item = self.item(.backup, .model)
            item.status = status
            return item
        }
        XCTAssertEqual(ActivityCenter.leadingStatus(items), .needsYou)
    }
}
