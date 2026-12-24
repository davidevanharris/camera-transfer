import XCTest
@testable import CameraTransfer

/// The Today card on Import home: the counts, the next-step rule, the words and the read-only loader.
/// All data is synthetic.
final class TodaySummaryTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private let locale = Locale(identifier: "en_US")
    /// Noon UTC on a day in December 2026.
    private let now = Date(timeIntervalSince1970: 1_798_200_000)
    private let day: TimeInterval = 86_400

    private func entry(_ id: String, endedAt: Date, imported: Int) -> ImportHistoryEntry {
        ImportHistoryEntry(id: id, sourceName: "Card A", startedAt: endedAt.addingTimeInterval(-60), endedAt: endedAt,
                           outcome: .finished, destination: "Photos library", imported: imported, alreadyImported: 0,
                           notImported: 0, remaining: 0, cause: nil, problems: [])
    }

    private func cull(_ id: String, opened: Date, lastPhoto: Date? = nil, toReview: Int?, complete: Bool = true,
                      overnight: Bool = false) -> CullSessionRecord {
        CullSessionRecord(id: id, kind: .library, title: "T-\(id)", firstDate: lastPhoto, lastDate: lastPhoto,
                          photoCount: 50, burstsToReview: toReview, analysisComplete: complete,
                          analysisVersion: FrameAnalysis.currentVersion, lastOpened: opened, addedOvernight: overnight)
    }

    // MARK: - Counts

    func testImportedCountsOnlyImportsThatEndedToday() {
        let history = [entry("a", endedAt: now, imported: 400), entry("b", endedAt: now.addingTimeInterval(-3_600), imported: 12),
                       entry("c", endedAt: now.addingTimeInterval(-day), imported: 900)]
        let summary = TodaySummaryRule.summary(history: history, culls: [], now: now, calendar: utc)
        XCTAssertEqual(summary.imported, 412)
        XCTAssertEqual(summary.burstsToReview, 0)
    }

    func testBurstsCountTodaysCullsOnly() {
        let culls = [cull("opened-today", opened: now, toReview: 10),
                     cull("photos-today", opened: now.addingTimeInterval(-2 * day), lastPhoto: now, toReview: 4),
                     cull("old", opened: now.addingTimeInterval(-2 * day), lastPhoto: now.addingTimeInterval(-3 * day), toReview: 30),
                     cull("unknown", opened: now, toReview: nil)]
        let summary = TodaySummaryRule.summary(history: [], culls: culls, now: now, calendar: utc)
        XCTAssertEqual(summary.burstsToReview, 14)
        XCTAssertEqual(summary.readyToFinish, 0)
    }

    func testReadyToFinishNeedsCompleteAnalysisAndNothingLeft() {
        let culls = [cull("done", opened: now, toReview: 0),
                     cull("not-analysed", opened: now, toReview: 0, complete: false),
                     cull("overnight", opened: now, toReview: 0, overnight: true),
                     cull("left", opened: now, toReview: 2)]
        let summary = TodaySummaryRule.summary(history: [], culls: culls, now: now, calendar: utc)
        XCTAssertEqual(summary.readyToFinish, 1)
        XCTAssertEqual(summary.burstsToReview, 2)
    }

    func testDayBoundaryUsesTheCalendar() {
        let startOfDay = utc.startOfDay(for: now)
        let history = [entry("just-before", endedAt: startOfDay.addingTimeInterval(-1), imported: 50),
                       entry("just-after", endedAt: startOfDay, imported: 3)]
        let culls = [cull("yesterday", opened: startOfDay.addingTimeInterval(-1), toReview: 9)]
        let summary = TodaySummaryRule.summary(history: history, culls: culls, now: now, calendar: utc)
        XCTAssertEqual(summary.imported, 3)
        XCTAssertEqual(summary.burstsToReview, 0)
    }

    func testUnknownBurstCountIsNeverReadyToFinish() {
        let summary = TodaySummaryRule.summary(history: [], culls: [cull("overnight-unopened", opened: now, toReview: nil)],
                                               now: now, calendar: utc)
        XCTAssertTrue(summary.isEmpty)
        XCTAssertNil(summary.nextStep)
    }

    func testNegativeNumbersNeverCount() {
        let summary = TodaySummaryRule.summary(history: [entry("a", endedAt: now, imported: -5)],
                                               culls: [cull("x", opened: now, toReview: -3)], now: now, calendar: utc)
        XCTAssertTrue(summary.isEmpty)
    }

    // MARK: - Next step

    func testNextStepReviewsBurstsFirstThenFinish() {
        XCTAssertEqual(TodaySummary(imported: 5, burstsToReview: 3, readyToFinish: 2).nextStep, .reviewBursts)
        XCTAssertEqual(TodaySummary(imported: 5, burstsToReview: 0, readyToFinish: 2).nextStep, .finish)
        XCTAssertNil(TodaySummary(imported: 5, burstsToReview: 0, readyToFinish: 0).nextStep)
        XCTAssertNil(TodaySummary.empty.nextStep)
    }

    func testStepsOpenTheExistingShellActions() {
        XCTAssertEqual(TodayNextStep.reviewBursts.action, .cullLatest)
        XCTAssertEqual(TodayNextStep.finish.action, .continueReviewing)
    }

    func testCardIsHiddenWithNothingToSay() {
        XCTAssertTrue(TodaySummary.empty.isEmpty)
        XCTAssertFalse(TodaySummary(imported: 1, burstsToReview: 0, readyToFinish: 0).isEmpty)
        XCTAssertFalse(TodaySummary(imported: 0, burstsToReview: 0, readyToFinish: 1).isEmpty)
    }

    // MARK: - Words

    func testLineSaysOnlyWhatApplies() {
        XCTAssertEqual(TodayWording.line(TodaySummary(imported: 412, burstsToReview: 14, readyToFinish: 0), locale: locale),
                       "412 imported \u{00B7} 14 bursts to review")
        XCTAssertEqual(TodayWording.line(TodaySummary(imported: 1_200, burstsToReview: 1, readyToFinish: 1), locale: locale),
                       "1,200 imported \u{00B7} 1 burst to review \u{00B7} 1 cull ready to finish")
        XCTAssertEqual(TodayWording.line(TodaySummary(imported: 0, burstsToReview: 0, readyToFinish: 2), locale: locale),
                       "2 culls ready to finish")
    }

    func testAccessibilityReadsAsASentence() {
        XCTAssertEqual(TodayWording.accessibility(TodaySummary(imported: 412, burstsToReview: 14, readyToFinish: 0), locale: locale),
                       "Today: 412 imported, 14 bursts to review")
        XCTAssertFalse(TodayWording.hint(.reviewBursts).isEmpty)
        XCTAssertFalse(TodayWording.hint(.finish).isEmpty)
    }

    // MARK: - Loader

    func testLoaderReadsStoresWithoutChangingThem() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TodaySummaryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = ImportHistoryStore(fileURL: folder.appendingPathComponent("history.json"))
        history.record(entry("a", endedAt: now, imported: 7))
        let culls = CullSessionIndexStore(directory: folder)
        culls.upsert(cull("c", opened: now, toReview: 3))
        let historyBytes = try Data(contentsOf: history.fileURL)
        let cullBytes = try Data(contentsOf: culls.fileURL)

        let summary = await TodaySummaryLoader.load(history: history, culls: culls, now: now)
        XCTAssertEqual(summary.imported, 7)
        XCTAssertEqual(summary.burstsToReview, 3)
        XCTAssertEqual(try Data(contentsOf: history.fileURL), historyBytes)
        XCTAssertEqual(try Data(contentsOf: culls.fileURL), cullBytes)
    }

    func testLoaderWithEmptyStoresIsEmpty() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TodaySummaryTests-\(UUID().uuidString)")
        let summary = await TodaySummaryLoader.load(history: ImportHistoryStore(fileURL: folder.appendingPathComponent("none.json")),
                                                    culls: CullSessionIndexStore(directory: folder))
        XCTAssertTrue(summary.isEmpty)
    }

    // MARK: - Card model (reads once per key)

    private actor ReadCounter {
        private(set) var count = 0
        func next() -> Int {
            count += 1
            return count
        }
    }

    @MainActor
    func testModelReadsOncePerKey() async {
        let counter = ReadCounter()
        let model = TodayCardModel(read: {
            let n = await counter.next()
            return TodaySummary(imported: n, burstsToReview: 0, readyToFinish: 0)
        })
        await model.load(.init(text: "a", active: true))
        await model.load(.init(text: "a", active: true))
        var reads = await counter.count
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(model.summary.imported, 1)

        await model.load(.init(text: "b", active: true))
        reads = await counter.count
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(model.summary.imported, 2)
    }

    @MainActor
    func testModelReadsAgainAfterBackgroundOrLeaving() async {
        let counter = ReadCounter()
        let model = TodayCardModel(read: {
            let n = await counter.next()
            return TodaySummary(imported: n, burstsToReview: 0, readyToFinish: 0)
        })
        await model.load(.init(text: "a", active: true))
        await model.load(.init(text: "a", active: false))
        var reads = await counter.count
        XCTAssertEqual(reads, 1, "nothing is read in the background")
        await model.load(.init(text: "a", active: true))
        reads = await counter.count
        XCTAssertEqual(reads, 2)

        model.forget()
        await model.load(.init(text: "a", active: true))
        reads = await counter.count
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(model.summary.imported, 3)
    }
}
