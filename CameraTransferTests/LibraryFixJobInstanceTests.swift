import XCTest
@testable import CameraTransfer

/// Audit 11: two jobs of one kind (a Library Tools scan and a Cull analysis are both `.cullingAnalysis`)
/// keep their own pill and breadcrumb.
@MainActor
final class BackgroundWorkInstanceTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testOneJobEndingLeavesTheOtherOnThePill() {
        let center = ActivityCenter()
        let scan = BackgroundWork(kind: .cullingAnalysis, scheduler: nil)
        let cull = BackgroundWork(kind: .cullingAnalysis, scheduler: nil)
        scan.activityCenter = center
        cull.activityCenter = center
        XCTAssertNotEqual(scan.instance, cull.instance)
        scan.begin(title: "Checking your library", subtitle: "On this iPhone")
        cull.begin(title: "Analysing Card", subtitle: "200 photos")
        XCTAssertEqual(center.activities.count, 2)
        scan.finish(.success)
        let running = center.activities.filter { $0.status == .running }
        XCTAssertEqual(running.map(\.title), ["Analysing Card"], "the other job still shows as running")
        cull.report(fraction: 0.5, title: "Analysed 100 of 200")
        XCTAssertTrue(center.activities.contains { $0.title == "Analysed 100 of 200" && $0.status == .running })
        cull.finish(.cancelled)
    }

    func testBreadcrumbsOfTwoJobsDoNotOverwriteEachOther() {
        let defaults = UserDefaults(suiteName: "crumbs-\(UUID().uuidString)")!
        let store = RunBreadcrumbStore(defaults: defaults)
        store.write(kind: "cullingAnalysis", instance: "scan", phase: .started, scene: .foreground, now: t0)
        store.write(kind: "cullingAnalysis", instance: "cull", phase: .running, scene: .foreground, detail: "40 of 200",
                    now: t0.addingTimeInterval(1))
        // The scan finishes; the cull is still open when the app dies.
        store.write(kind: "cullingAnalysis", instance: "scan", phase: .finished, scene: .foreground, now: t0.addingTimeInterval(2))
        var lines: [String] = []
        store.reportPreviousRun(now: t0.addingTimeInterval(600)) { lines.append($0) }
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines.first?.contains("40 of 200") == true, lines.first ?? "")
        store.reportPreviousRun(now: t0.addingTimeInterval(601)) { lines.append($0) }
        XCTAssertEqual(lines.count, 1, "told once")
    }

    func testTwoOpenJobsAreBothReported() {
        let defaults = UserDefaults(suiteName: "crumbs-\(UUID().uuidString)")!
        let store = RunBreadcrumbStore(defaults: defaults)
        store.write(kind: "importing", instance: "a", phase: .running, scene: .foreground, now: t0)
        store.write(kind: "cullingAnalysis", instance: "b", phase: .running, scene: .foreground, now: t0)
        store.sceneChanged(.background, now: t0.addingTimeInterval(5))
        var lines: [String] = []
        store.reportPreviousRun(now: t0.addingTimeInterval(600)) { lines.append($0) }
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.allSatisfy { $0.contains("in the background") })
    }

    func testTheOldSingleRecordIsReadOnce() throws {
        let defaults = UserDefaults(suiteName: "crumbs-\(UUID().uuidString)")!
        let old = RunBreadcrumb(kind: "importing", phase: .running, scene: .foreground, at: t0, detail: "3 of 9")
        defaults.set(try JSONEncoder().encode(old), forKey: RunBreadcrumbStore.key)
        let store = RunBreadcrumbStore(defaults: defaults)
        var lines: [String] = []
        store.reportPreviousRun(now: t0.addingTimeInterval(600)) { lines.append($0) }
        XCTAssertEqual(lines.count, 1)
        XCTAssertNil(defaults.data(forKey: RunBreadcrumbStore.key))
        store.reportPreviousRun(now: t0.addingTimeInterval(601)) { lines.append($0) }
        XCTAssertEqual(lines.count, 1)
    }
}
