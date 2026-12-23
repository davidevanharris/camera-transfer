import XCTest
@testable import CameraTransfer

/// Overnight analysis: what to analyse and in what order, when to ask iOS, when to stop, how a task ends (with a
/// fake scheduler and a fake task), the reminder's words and permission rule, and the setting's words.
final class NightAnalysisTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private let locale = Locale(identifier: "en_US")

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func session(_ id: String, kind: CullSessionRecord.Kind = .photos, opened: Double,
                         version: Int = FrameAnalysis.currentVersion) -> CullSessionRecord {
        CullSessionRecord(id: id, kind: kind, photosScope: kind == .photos ? .recent(count: 5) : nil, title: id, photoCount: 5,
                          analysisVersion: version, lastOpened: Date(timeIntervalSince1970: opened))
    }

    // MARK: Planning

    func testSessionsFirstOldestAnalysisThenMostRecentNoCardsThenRecentDaysNewestFirst() {
        let now = date(22, 3)
        var counts: [String: Int] = [:]
        for day in 16...22 { counts[String(format: "2026-12-%02d", day)] = 10 }
        counts["2026-12-21"] = 0
        let input = NightPlanInput(sessions: [session("old", opened: 1), session("card", kind: .folder, opened: 9),
                                              session("new", opened: 5), session("lib", kind: .library, opened: 3),
                                              session("before-update", opened: 0, version: FrameAnalysis.currentVersion - 1)],
                                   doneDays: ["2026-12-20": 10, "2026-12-19": 4], dayCounts: counts, now: now, calendar: utc)
        let plan = NightPlanner.plan(input)
        XCTAssertEqual(plan, [.session("before-update"), .session("new"), .session("lib"), .session("old"),
                              .day(date(22)), .day(date(19)), .day(date(18)), .day(date(17)), .day(date(16))])
        // 21st: no photos; 20th: done with the same count; 19th: photos added since.
    }

    func testDaysAreBoundedAndUncountedDaysArePlanned() {
        let plan = NightPlanner.plan(NightPlanInput(sessions: [], now: date(22, 1), calendar: utc, recentDays: 3))
        XCTAssertEqual(plan, [.day(date(22)), .day(date(21)), .day(date(20))])
        XCTAssertEqual(NightPlanner.plan(NightPlanInput(sessions: [], now: date(22), calendar: utc)).count, NightPlanner.recentDays)
    }

    func testLearnIsTheLastUnitOnlyWhenAsked() {
        let input = NightPlanInput(sessions: [session("a", opened: 1)], now: date(22, 1), calendar: utc, recentDays: 2,
                                   includeLearn: true)
        XCTAssertEqual(NightPlanner.plan(input), [.session("a"), .day(date(22)), .day(date(21)), .learn])
        var without = input
        without.includeLearn = false
        XCTAssertFalse(NightPlanner.plan(without).contains(.learn))
        // Even with nothing else to do, Learn still runs (it reads photos the profile has not seen yet).
        var counts: [String: Int] = [:]
        for day in 21...22 { counts[String(format: "2026-12-%02d", day)] = 0 }
        XCTAssertEqual(NightPlanner.plan(NightPlanInput(sessions: [], dayCounts: counts, now: date(22, 1), calendar: utc,
                                                        recentDays: 2, includeLearn: true)), [.learn])
    }

    func testNextMidnight() {
        XCTAssertEqual(NightPlanner.nextMidnight(after: date(22, 23, 30), calendar: utc), date(23))
        XCTAssertEqual(NightPlanner.nextMidnight(after: date(22, 0, 0), calendar: utc), date(23))
        XCTAssertEqual(NightPlanner.nextMidnight(after: date(31, 12), calendar: utc),
                       utc.date(from: DateComponents(year: 2027, month: 1, day: 1))!)
    }

    func testBestPhotosDaysToRun() {
        func key(_ day: Int) -> BestDayKey { BestDayKey(date(day), calendar: utc) }
        func record(_ day: Int, count: Int, version: Int = FrameAnalysis.currentVersion) -> BestDayRecord {
            BestDayRecord(day: key(day), ranAt: date(day, 23), analysisVersion: version, photoCount: count, picks: [])
        }
        var counts: [BestDayKey: Int] = [:]
        for day in 16...22 { counts[key(day)] = 10 }
        counts[key(16)] = 0
        let records = [key(22): record(22, count: 10),                                   // done, up to date
                       key(21): record(21, count: 8),                                    // photos added
                       key(20): record(20, count: 10, version: FrameAnalysis.currentVersion - 1)] // analysis changed
        var queue = BestDayQueue()
        queue.add([key(19), key(18)])
        queue.begin(key(18))                                                             // running now
        let days = NightPlanner.bestDays(now: date(22, 2), calendar: utc, counts: counts, records: records, queue: queue)
        XCTAssertEqual(days, [key(17), key(19), key(20), key(21)])
    }

    func testIncrementalOnlyWhatHasNoResult() {
        let a = CullTestSupport.item("A", time: 1)
        let b = CullTestSupport.item("B", time: 2)
        let c = CullTestSupport.item("C", time: 3)
        let legacy = CullItem(id: .photosAsset("L"), analysisKey: "P2|L", name: "L", captureDate: nil, legacyAnalysisKeys: ["P|L|1"])
        let todo = CullIncremental.needsAnalysis([a, b, c, legacy], analysed: [a.analysisKey, "P|L|1"], failed: [b.analysisKey])
        XCTAssertEqual(todo.map(\.id), [c.id])
        XCTAssertEqual(CullIncremental.batches(count: 35, size: 16), [0..<16, 16..<32, 32..<35])
        XCTAssertEqual(CullIncremental.batches(count: 0, size: 16), [])
    }

    // MARK: Stopping

    func testStopReasonsInOrder() {
        XCTAssertEqual(NightConditions.stopReason(expired: true, lowPower: true, thermal: .critical, analysedTonight: 0, enabled: false), .expired)
        XCTAssertEqual(NightConditions.stopReason(expired: false, lowPower: true, thermal: .nominal, analysedTonight: 0, enabled: false), .turnedOff)
        XCTAssertEqual(NightConditions.stopReason(expired: false, lowPower: true, thermal: .nominal, analysedTonight: 0, enabled: true), .lowPower)
        XCTAssertEqual(NightConditions.stopReason(expired: false, lowPower: false, thermal: .serious, analysedTonight: 0, enabled: true), .hot)
        XCTAssertNil(NightConditions.stopReason(expired: false, lowPower: false, thermal: .fair, analysedTonight: 10, enabled: true))
        XCTAssertEqual(NightConditions.stopReason(expired: false, lowPower: false, thermal: .nominal,
                                                  analysedTonight: NightPlanner.photoBudget, enabled: true), .budget)
    }

    func testStateForgetsDaysAfterAnAnalysisChangeAndKeepsOnlyRecentDays() {
        var state = NightAnalysisState()
        state.markDone("2026-12-01", count: 3, keep: 2)
        state.markDone("2026-12-02", count: 3, keep: 2)
        state.markDone("2026-12-03", count: 3, keep: 2)
        XCTAssertEqual(Set(state.doneDays.keys), ["2026-12-02", "2026-12-03"])
        state.analysisVersion = FrameAnalysis.currentVersion - 1
        state.forgetIfAnalysisChanged()
        XCTAssertEqual(state.doneDays, [:])
        XCTAssertEqual(state.analysisVersion, FrameAnalysis.currentVersion)
    }

    func testStateStoreRoundTrip() {
        let directory = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NightAnalysisStateStore(directory: directory)
        store.update {
            $0.markDone("2026-12-20", count: 9)
            $0.lastRun = NightRunSummary(finishedAt: Date(timeIntervalSince1970: 5), analysed: 4)
        }
        let state = NightAnalysisStateStore(directory: directory).load()
        XCTAssertEqual(state.doneDays["2026-12-20"], 9)
        XCTAssertEqual(state.lastRun?.analysed, 4)
    }

    // MARK: Reminder

    func testReminderOnlyWithPermissionGivenEarlierAndSomethingNew() {
        let summary = NightRunSummary(finishedAt: Date(), analysed: 412, days: 3, photosToReview: 412)
        XCTAssertEqual(NightReminder.action(for: summary, permission: .notDetermined, wanted: true), .none, "never asks by itself")
        XCTAssertEqual(NightReminder.action(for: summary, permission: .denied, wanted: true), .none)
        XCTAssertEqual(NightReminder.action(for: summary, permission: .allowed, wanted: false), .none)
        XCTAssertEqual(NightReminder.action(for: NightRunSummary(finishedAt: Date()), permission: .allowed, wanted: true), .none)
        XCTAssertEqual(NightReminder.action(for: summary, permission: .allowed, wanted: true, locale: locale),
                       .post(title: "Ready to review", body: "Cull is ready: 3 days, 412 photos to review."))
    }

    func testReminderWording() {
        XCTAssertEqual(NightReminder.body(NightRunSummary(finishedAt: Date(), analysed: 40, sessions: 2, photosToReview: 40), locale: locale),
                       "Cull is ready: 2 unfinished culls, 40 photos to review.")
        XCTAssertEqual(NightReminder.body(NightRunSummary(finishedAt: Date(), analysed: 5, sessions: 1, days: 1, photosToReview: 5, bestDays: 1),
                                          locale: locale),
                       "Cull is ready: 1 unfinished cull and 1 day, 5 photos to review. Best Photos is ready for 1 day.")
        XCTAssertEqual(NightReminder.body(NightRunSummary(finishedAt: Date(), bestDays: 3), locale: locale),
                       "Best Photos is ready for 3 days.")
        XCTAssertEqual(NightReminder.body(NightRunSummary(finishedAt: Date(), analysed: 1_200, days: 2, photosToReview: 1_200, bestDays: 2),
                                          locale: locale),
                       "Cull is ready: 2 days, 1,200 photos to review. Best Photos is ready for 2 days.")
    }

    func testReminderSwitchRules() {
        XCTAssertTrue(NightReminder.shouldAskOnTurningOn(.notDetermined))
        XCTAssertFalse(NightReminder.shouldAskOnTurningOn(.denied))
        XCTAssertFalse(NightReminder.shouldAskOnTurningOn(.allowed))
        XCTAssertTrue(NightReminder.switchIsOn(permission: .allowed, wanted: true))
        XCTAssertFalse(NightReminder.switchIsOn(permission: .notDetermined, wanted: true))
        XCTAssertFalse(NightReminder.switchIsOn(permission: .allowed, wanted: false))
        XCTAssertNotNil(NightReminder.switchNote(.denied))
        XCTAssertNil(NightReminder.switchNote(.allowed))
    }

    // MARK: Setting

    func testSettingIsOnByDefaultAndRemembered() {
        let defaults = UserDefaults(suiteName: "night-\(UUID().uuidString)")!
        XCTAssertTrue(NightAnalysisSettings.isEnabled(defaults: defaults))
        NightAnalysisSettings.setEnabled(false, defaults: defaults)
        XCTAssertFalse(NightAnalysisSettings.isEnabled(defaults: defaults))
        XCTAssertTrue(NightAnalysisSettings.wantsReminder(defaults: defaults))
    }

    func testSettingWords() {
        let now = date(22, 9)
        XCTAssertEqual(NightAnalysisWording.lastRun(nil, now: now), "Has not run yet.")
        XCTAssertEqual(NightAnalysisWording.lastRun(NightRunSummary(finishedAt: date(22, 2), analysed: 412), now: now, calendar: utc, locale: locale),
                       "Last night: analyzed 412 photos.")
        XCTAssertEqual(NightAnalysisWording.lastRun(NightRunSummary(finishedAt: date(22, 2), analysed: 0, bestDays: 2), now: now,
                                                    calendar: utc, locale: locale),
                       "Last night: nothing new to analyze. Best Photos: 2 days ready.")
        XCTAssertEqual(NightAnalysisWording.lastRun(NightRunSummary(finishedAt: date(22, 2), analysed: 30, stopReason: .expired), now: now,
                                                    calendar: utc, locale: locale),
                       "Last night: analyzed 30 photos. iOS ended it early; it continues next time.")
        XCTAssertEqual(NightAnalysisWording.lastRun(NightRunSummary(finishedAt: date(19, 2), analysed: 1), now: now, calendar: utc, locale: locale),
                       "On Dec 19, 2026: analyzed 1 photo.")
        XCTAssertEqual(NightAnalysisWording.lastRun(NightRunSummary(finishedAt: date(22, 2), stopReason: .noPhotosAccess), now: now,
                                                    calendar: utc, locale: locale),
                       "Last night: could not see your photos.")
        XCTAssertNil(NightAnalysisWording.access(.full))
        XCTAssertNotNil(NightAnalysisWording.access(.limited))
        XCTAssertTrue(NightAnalysisWording.access(.denied)?.contains("only add photos") == true)
        XCTAssertTrue(NightAnalysisWording.explanation(device: "iPad").contains("iOS picks the time"))
        XCTAssertTrue(NightAnalysisWording.explanation(device: "iPad").contains("never uses the network"))
    }

    // MARK: Running a task

    private final class FakeScheduler: NightTaskScheduling, @unchecked Sendable {
        let lock = NSLock()
        var submitted: [Date] = []
        var cancelled = 0
        var fails = false
        func submit(identifier: String, earliestBegin: Date) throws {
            if fails { throw NSError(domain: "test", code: 1) }
            lock.withLock { submitted.append(earliestBegin) }
        }
        func cancel(identifier: String) { lock.withLock { cancelled += 1 } }
    }

    private final class FakeTask: NightTaskHandle, @unchecked Sendable {
        let lock = NSLock()
        var expirationHandler: (() -> Void)?
        var completions: [Bool] = []
        func setTaskCompleted(success: Bool) { lock.withLock { completions.append(success) } }
    }

    private struct FakeWork: NightWorking {
        /// Loops until told to stop (like a long night), or returns at once.
        let waitsForStop: Bool
        let seen: Box
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var reason: NightStopReason?
            var started = false
        }
        func run(shouldStop: @escaping @Sendable () -> NightStopReason?) async -> NightRunSummary {
            seen.lock.withLock { seen.started = true }
            var summary = NightRunSummary(finishedAt: Date(), analysed: 3, days: 1, photosToReview: 3)
            if waitsForStop {
                while shouldStop() == nil { try? await Task.sleep(nanoseconds: 5_000_000) }
                summary.stopReason = shouldStop()
                seen.lock.withLock { seen.reason = summary.stopReason }
            }
            return summary
        }
    }

    private final class Finished: @unchecked Sendable {
        let lock = NSLock()
        var summaries: [NightRunSummary] = []
    }

    func testScheduleAsksForTheNextMidnightOnlyWhenOn() {
        let scheduler = FakeScheduler()
        let off = Finished()
        let now = date(22, 21)
        let controller = NightRunController(identifier: "x", scheduler: scheduler, work: FakeWork(waitsForStop: false, seen: .init()),
                                            isEnabled: { off.lock.withLock { off.summaries.isEmpty } }, now: { now }, calendar: utc)
        controller.scheduleNext()
        XCTAssertEqual(scheduler.submitted, [date(23)])
        off.lock.withLock { off.summaries.append(NightRunSummary(finishedAt: now)) }
        controller.scheduleNext()
        XCTAssertEqual(scheduler.cancelled, 1)
        XCTAssertEqual(scheduler.submitted.count, 1)
        scheduler.fails = true
        off.lock.withLock { off.summaries.removeAll() }
        controller.scheduleNext() // refused: logged, no crash
        XCTAssertEqual(scheduler.submitted.count, 1)
    }

    func testFinishedRunCompletesOnceWithSuccessAndAsksAgain() async {
        let scheduler = FakeScheduler()
        let finished = Finished()
        let controller = NightRunController(identifier: "x", scheduler: scheduler, work: FakeWork(waitsForStop: false, seen: .init()),
                                            isEnabled: { true }, now: { [now2 = self.date(22, 2)] in now2 }, calendar: utc,
                                            finished: { summary in finished.lock.withLock { finished.summaries.append(summary) } })
        let task = FakeTask()
        await controller.handle(task).value
        XCTAssertNotNil(task.expirationHandler, "set before the work starts")
        XCTAssertEqual(task.completions, [true])
        XCTAssertEqual(finished.summaries.count, 1)
        XCTAssertEqual(scheduler.submitted, [date(23)])
    }

    func testExpirationStopsTheWorkCompletesOnceWithFailureAndAsksAgain() async {
        let scheduler = FakeScheduler()
        let seen = FakeWork.Box()
        let controller = NightRunController(identifier: "x", scheduler: scheduler, work: FakeWork(waitsForStop: true, seen: seen),
                                            isEnabled: { true }, now: { [now2 = self.date(22, 2)] in now2 }, calendar: utc)
        let task = FakeTask()
        let job = controller.handle(task)
        while !seen.lock.withLock({ seen.started }) { try? await Task.sleep(nanoseconds: 2_000_000) }
        task.expirationHandler?()
        await job.value
        XCTAssertEqual(task.completions, [false], "completed exactly once, as not successful")
        XCTAssertEqual(seen.reason, .expired, "the work saw the expiration and stopped")
        XCTAssertGreaterThanOrEqual(scheduler.submitted.count, 1, "the next night is asked for")
    }

    func testTurningTheSwitchOffStopsARunningNight() async {
        let seen = FakeWork.Box()
        let on = Finished()
        let controller = NightRunController(identifier: "x", scheduler: FakeScheduler(), work: FakeWork(waitsForStop: true, seen: seen),
                                            isEnabled: { on.lock.withLock { on.summaries.isEmpty } }, now: { Date() }, calendar: utc)
        let task = FakeTask()
        let job = controller.handle(task)
        while !seen.lock.withLock({ seen.started }) { try? await Task.sleep(nanoseconds: 2_000_000) }
        on.lock.withLock { on.summaries.append(NightRunSummary(finishedAt: Date())) }
        await job.value
        XCTAssertEqual(seen.reason, .turnedOff)
        XCTAssertEqual(task.completions, [true], "ended by itself, not by iOS")
    }
}
