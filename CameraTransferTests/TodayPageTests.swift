import XCTest
@testable import CameraTransfer

/// The Today page on Import home: which sections show and in what order, the Needs You rows and their
/// words, and today's kept and rejected counts. All data is synthetic.
final class TodayPageTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private let locale = Locale(identifier: "en_US")
    /// Noon UTC on a day in December 2026.
    private let now = Date(timeIntervalSince1970: 1_798_200_000)
    private let day: TimeInterval = 86_400

    private func cull(_ id: String, opened: Date, toReview: Int?, complete: Bool = true, overnight: Bool = false,
                      analysedOvernight: Int = 0) -> CullSessionRecord {
        CullSessionRecord(id: id, kind: .library, title: "T-\(id)", photoCount: 50, burstsToReview: toReview,
                          analysisComplete: complete, analysisVersion: FrameAnalysis.currentVersion, lastOpened: opened,
                          analysedOvernight: analysedOvernight, addedOvernight: overnight)
    }

    // MARK: - Sections

    func testEmptyPageShowsOnlyCamerasAndCards() {
        XCTAssertEqual(TodayPageRule.sections(unfinishedImports: 0, needs: TodayNeeds(), numbers: TodayNumbers(),
                                              hasTip: false, hasTrips: false),
                       [.camerasAndCards])
    }

    func testFullPageOrder() {
        let sections = TodayPageRule.sections(unfinishedImports: 0, needs: TodayNeeds(burstsToReview: 3, cullsToReview: 1),
                                              numbers: TodayNumbers(imported: 5), hasTip: true, hasTrips: true)
        XCTAssertEqual(sections, [.needsYou, .camerasAndCards, .numbers, .learnTip, .trips])
    }

    func testUnfinishedImportAloneNeedsYou() {
        XCTAssertEqual(TodayPageRule.sections(unfinishedImports: 1, needs: TodayNeeds(), numbers: TodayNumbers(),
                                              hasTip: false, hasTrips: true),
                       [.needsYou, .camerasAndCards, .trips])
    }

    func testFavoritesAloneShowNumbers() {
        XCTAssertFalse(TodayNumbers(favorites: 2).isEmpty)
        XCTAssertTrue(TodayNumbers(favorites: 0).isEmpty)
        XCTAssertTrue(TodayNumbers(favorites: nil).isEmpty)
    }

    // MARK: - Needs

    func testNeedsFromCulls() {
        let culls = [
            cull("a", opened: now.addingTimeInterval(-day), toReview: 10),
            cull("b", opened: now.addingTimeInterval(-2 * day), toReview: 4),
            cull("old", opened: now.addingTimeInterval(-30 * day), toReview: 99),
            cull("night", opened: now.addingTimeInterval(-0.3 * day), toReview: nil, overnight: true),
            cull("seen", opened: now.addingTimeInterval(-3 * day), toReview: 0, analysedOvernight: 40),
            cull("done", opened: now.addingTimeInterval(-60), toReview: 0),
        ]
        let needs = TodayPageRule.needs(culls: culls, now: now, calendar: utc)
        XCTAssertEqual(needs, TodayNeeds(burstsToReview: 14, cullsToReview: 2, overnightReady: 2, readyToFinish: 1))
    }

    func testNoCullsNoNeeds() {
        XCTAssertEqual(TodayPageRule.needs(culls: [], now: now, calendar: utc), TodayNeeds())
        XCTAssertTrue(TodayPageRule.rows(TodayNeeds()).isEmpty)
    }

    func testRowsWordsAndActions() {
        let rows = TodayPageRule.rows(TodayNeeds(burstsToReview: 14, cullsToReview: 3, overnightReady: 1, readyToFinish: 2),
                                      locale: locale)
        XCTAssertEqual(rows.map(\.kind), [.bursts, .overnight, .finish])
        XCTAssertEqual(rows[0].title, "14 bursts to review")
        XCTAssertEqual(rows[0].detail, "In 3 culls")
        XCTAssertEqual(rows[0].button, "Review")
        XCTAssertEqual(rows[1].title, "Last night\u{2019}s analysis is ready")
        XCTAssertEqual(rows[1].detail, "1 cull analyzed overnight")
        XCTAssertEqual(rows[2].title, "2 culls ready to finish")
        XCTAssertTrue(rows.allSatisfy { $0.action == .continueReviewing })
    }

    func testOneBurstSingular() {
        let rows = TodayPageRule.rows(TodayNeeds(burstsToReview: 1, cullsToReview: 1), locale: locale)
        XCTAssertEqual(rows.first?.title, "1 burst to review")
        XCTAssertEqual(rows.first?.detail, "In 1 cull")
    }

    // MARK: - Kept and rejected

    func testKeptAndRejectedTodayUseLatestVerdict() {
        func record(_ name: String, _ verdict: ReviewVerdict, _ at: Date, asset: String? = nil) -> ReviewedFileRecord {
            ReviewedFileRecord(identity: ContentIdentity(filename: name, size: 100, captureDate: nil, path: nil, modified: nil),
                               verdict: verdict, at: at, assetIdentifier: asset)
        }
        let records = [
            record("A.JPG", .kept, now.addingTimeInterval(-3600)),
            record("B.JPG", .rejected, now.addingTimeInterval(-3600)),
            record("B.JPG", .kept, now.addingTimeInterval(-60)),          // changed its mind: kept
            record("C.JPG", .kept, now.addingTimeInterval(-60)),
            record("C.JPG", .cleared, now.addingTimeInterval(-30)),       // taken back
            record("D.JPG", .rejected, now.addingTimeInterval(-2 * day)), // not today
            record("E", .rejected, now.addingTimeInterval(-10), asset: "asset-1"),
        ]
        let counts = TodayPageRule.keptAndRejected(records, now: now, calendar: utc)
        XCTAssertEqual(counts.kept, 2)
        XCTAssertEqual(counts.rejected, 1)
        XCTAssertEqual(TodayPageRule.keptAndRejected([], now: now, calendar: utc).kept, 0)
    }
}
