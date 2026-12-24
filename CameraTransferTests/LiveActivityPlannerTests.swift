import XCTest
@testable import CameraTransfer

/// One Live Activity per kind of work, results never beside newer work, nothing left without work.
final class LiveActivityPlannerTests: XCTestCase {
    typealias P = LiveActivityPlanner
    typealias E = LiveActivityPlanner.Existing

    private func e(_ id: String, _ kind: ImportActivityAttributes.Kind, _ phase: P.Phase, _ owner: P.Owner) -> E {
        E(id: id, kind: kind, phase: phase, owner: owner)
    }

    // MARK: Start

    func testFirstStartRequests() {
        XCTAssertEqual(P.start(kind: .analysis, owner: "a", existing: []), P.Plan(endImmediately: [], reuse: nil, request: true))
    }

    /// The reported case: a stopped analysis still showing its result when a new analysis starts.
    func testNewAnalysisRemovesTheStoppedOneFirst() {
        let existing = [e("old", .analysis, .ended, .finishedHere)]
        let plan = P.start(kind: .analysis, owner: "new", existing: existing)
        XCTAssertEqual(plan.endImmediately, ["old"])
        XCTAssertTrue(plan.request)
        XCTAssertNil(plan.reuse)
    }

    func testFinishedResultRemovedWhenNewerWorkOfItsKindStarts() {
        let existing = [e("done", .importing, .ended, .finishedHere)]
        let plan = P.start(kind: .importing, owner: "x", existing: existing)
        XCTAssertEqual(plan.endImmediately, ["done"])
        XCTAssertTrue(plan.request)
    }

    func testResultOfAnotherKindStays() {
        let existing = [e("importDone", .importing, .ended, .finishedHere)]
        let plan = P.start(kind: .analysis, owner: "x", existing: existing)
        XCTAssertEqual(plan.endImmediately, [], "an import's result is not replaced by an analysis")
        XCTAssertTrue(plan.request)
    }

    /// Resuming a paused analysis continues in the same activity.
    func testResumeReusesTheOwnersPausedActivity() {
        for phase in [P.Phase.active, .stale] {
            let existing = [e("mine", .analysis, phase, .work("a"))]
            let plan = P.start(kind: .analysis, owner: "a", existing: existing)
            XCTAssertEqual(plan, P.Plan(endImmediately: [], reuse: "mine", request: false), "\(phase)")
        }
    }

    func testOwnersEndedActivityIsNotReusedButReplaced() {
        let existing = [e("mine", .analysis, .ended, .work("a"))]
        let plan = P.start(kind: .analysis, owner: "a", existing: existing)
        XCTAssertEqual(plan.endImmediately, ["mine"])
        XCTAssertTrue(plan.request)
    }

    func testOrphanOfTheSameKindIsAdopted() {
        let existing = [e("left", .analysis, .stale, .none)]
        let plan = P.start(kind: .analysis, owner: "a", existing: existing)
        XCTAssertEqual(plan.reuse, "left")
        XCTAssertFalse(plan.request)
        XCTAssertEqual(plan.endImmediately, [])
    }

    func testOwnActivityPreferredOverOrphanAndTheOrphanGoes() {
        let existing = [e("left", .analysis, .active, .none), e("mine", .analysis, .active, .work("a"))]
        let plan = P.start(kind: .analysis, owner: "a", existing: existing)
        XCTAssertEqual(plan.reuse, "mine")
        XCTAssertEqual(plan.endImmediately, ["left"])
        XCTAssertFalse(plan.request)
    }

    func testNewerJobTakesOverFromAnotherLiveJobOfTheSameKind() {
        let existing = [e("other", .analysis, .active, .work("b"))]
        let plan = P.start(kind: .analysis, owner: "a", existing: existing)
        XCTAssertNil(plan.reuse, "never drives another job's activity")
        XCTAssertEqual(plan.endImmediately, ["other"])
        XCTAssertTrue(plan.request)
    }

    func testLiveJobOfAnotherKindStays() {
        let existing = [e("import", .importing, .active, .work("b"))]
        let plan = P.start(kind: .analysis, owner: "a", existing: existing)
        XCTAssertEqual(plan.endImmediately, [])
        XCTAssertTrue(plan.request)
    }

    func testOrphansOfAnyKindGoAtAStart() {
        let existing = [e("oldImport", .importing, .stale, .none), e("oldDownload", .wireless, .ended, .none)]
        let plan = P.start(kind: .analysis, owner: "a", existing: existing)
        XCTAssertEqual(plan.endImmediately, ["oldImport", "oldDownload"])
        XCTAssertTrue(plan.request)
    }

    func testDismissedActivitiesAreIgnored() {
        let existing = [e("gone", .analysis, .dismissed, .finishedHere), e("gone2", .analysis, .dismissed, .work("a"))]
        let plan = P.start(kind: .analysis, owner: "a", existing: existing)
        XCTAssertEqual(plan, P.Plan(endImmediately: [], reuse: nil, request: true))
    }

    func testDuplicatesOfTheKindAllGoExceptTheReusedOne() {
        let existing = [
            e("s1", .analysis, .ended, .finishedHere),
            e("mine", .analysis, .stale, .work("a")),
            e("dup", .analysis, .active, .work("a")),
            e("b", .analysis, .active, .work("b")),
            e("imp", .importing, .active, .work("c")),
        ]
        let plan = P.start(kind: .analysis, owner: "a", existing: existing)
        XCTAssertEqual(plan.reuse, "mine")
        XCTAssertEqual(plan.endImmediately, ["s1", "dup", "b"])
        XCTAssertFalse(plan.request)
    }

    /// Whatever the starting point, a start leaves at most one activity of its kind.
    func testAtMostOnePerKindAfterAnyStart() {
        let kinds: [ImportActivityAttributes.Kind] = [.analysis, .importing]
        let phases: [P.Phase] = [.active, .stale, .ended, .dismissed]
        let owners: [P.Owner] = [.work("a"), .work("b"), .finishedHere, .none]
        var all: [E] = []
        var n = 0
        for kind in kinds { for phase in phases { for owner in owners {
            n += 1
            all.append(e("id\(n)", kind, phase, owner))
        } } }
        // Every prefix and every rotation of the list, as a cheap spread of mixes.
        for start in 0..<all.count {
            let rotated = Array(all[start...] + all[..<start])
            for length in [1, 3, 7, rotated.count] {
                let existing = Array(rotated.prefix(length))
                let plan = P.start(kind: .analysis, owner: "a", existing: existing)
                let remaining = existing.filter {
                    $0.kind == .analysis && $0.phase != .dismissed && !plan.endImmediately.contains($0.id)
                }
                let shown = remaining.count + (plan.request ? 1 : 0)
                XCTAssertEqual(shown, 1, "exactly one analysis activity after a start: \(existing)")
                if let reuse = plan.reuse {
                    XCTAssertEqual(remaining.map(\.id), [reuse])
                    XCTAssertFalse(plan.request)
                }
                XCTAssertFalse(plan.endImmediately.contains { id in plan.reuse == id })
                XCTAssertEqual(Set(plan.endImmediately).count, plan.endImmediately.count, "each ended once")
            }
        }
    }

    // MARK: Reconcile

    func testLaunchRemovesEverythingFromAnEarlierRun() {
        let existing = [
            e("pausedAnalysis", .analysis, .stale, .none),
            e("stoppedAnalysis", .analysis, .ended, .none),
            e("import", .importing, .active, .none),
            e("gone", .importing, .dismissed, .none),
        ]
        let plan = P.reconcile(existing: existing, liveOwners: [])
        XCTAssertEqual(plan.endImmediately, ["pausedAnalysis", "stoppedAnalysis", "import"])
        XCTAssertFalse(plan.request)
        XCTAssertNil(plan.reuse)
    }

    func testForegroundKeepsLiveWorkAndItsPausedActivity() {
        let existing = [e("paused", .analysis, .stale, .work("a")), e("import", .importing, .active, .work("b"))]
        XCTAssertEqual(P.reconcile(existing: existing, liveOwners: ["a", "b"]).endImmediately, [])
    }

    func testForegroundRemovesActivitiesOfWorkThatWentAway() {
        let existing = [e("x", .analysis, .active, .work("gone"))]
        XCTAssertEqual(P.reconcile(existing: existing, liveOwners: []).endImmediately, ["x"])
    }

    func testForegroundKeepsOneLiveActivityPerKind() {
        let existing = [e("a1", .analysis, .active, .work("a")), e("b1", .analysis, .active, .work("b"))]
        XCTAssertEqual(P.reconcile(existing: existing, liveOwners: ["a", "b"]).endImmediately, ["b1"])
    }

    func testForegroundKeepsARecentResultUnlessNewerWorkOfItsKindRuns() {
        let alone = [e("done", .importing, .ended, .finishedHere)]
        XCTAssertEqual(P.reconcile(existing: alone, liveOwners: []).endImmediately, [], "a result may stay a few minutes")

        let beside = [e("stopped", .analysis, .ended, .finishedHere), e("new", .analysis, .active, .work("a"))]
        XCTAssertEqual(P.reconcile(existing: beside, liveOwners: ["a"]).endImmediately, ["stopped"],
                       "never a result beside newer work of its kind")

        let otherKind = [e("importDone", .importing, .ended, .finishedHere), e("new", .analysis, .active, .work("a"))]
        XCTAssertEqual(P.reconcile(existing: otherKind, liveOwners: ["a"]).endImmediately, [])
    }

    func testForegroundRemovesLiveWorksEndedActivity() {
        let existing = [e("x", .analysis, .ended, .work("a"))]
        XCTAssertEqual(P.reconcile(existing: existing, liveOwners: ["a"]).endImmediately, ["x"])
    }

    func testReconcileLeavesAtMostOnePerKindAndNoOrphans() {
        let existing = [
            e("1", .analysis, .ended, .finishedHere), e("2", .analysis, .stale, .work("a")),
            e("3", .analysis, .active, .none), e("4", .analysis, .active, .work("b")),
            e("5", .importing, .ended, .finishedHere), e("6", .importing, .stale, .none),
        ]
        let plan = P.reconcile(existing: existing, liveOwners: ["a", "b"])
        let remaining = existing.filter { !plan.endImmediately.contains($0.id) }
        XCTAssertEqual(remaining.map(\.id), ["2", "5"])
    }

    // MARK: Dismissal

    func testStoppedGoesAtOnceAResultLingers() {
        XCTAssertEqual(P.dismissDelay(for: .stopped, linger: 300), 0)
        XCTAssertEqual(P.dismissDelay(for: .done, linger: 300), 300)
        XCTAssertEqual(P.dismissDelay(for: .needsYou, linger: 300), 300)
        XCTAssertEqual(P.dismissDelay(for: .done, linger: -5), 0)
    }
}
