import XCTest
@testable import CameraTransfer

/// "All bursts reviewed": shown only when Next has nowhere to go, with the counts and words it says.
final class CullBurstsEndTests: XCTestCase {

    private func summary(bursts: Int = 23, notReviewed: Int = 0, kept: Int = 31, setAside: Int = 290) -> CullBurstsEnd.Summary {
        CullBurstsEnd.Summary(bursts: bursts, notReviewed: notReviewed, kept: kept, setAside: setAside)
    }

    // MARK: When it shows

    func testShowsOnlyWhenThereIsNoNextBurst() {
        XCTAssertTrue(CullBurstsEnd.shows(nextBurst: nil))
        XCTAssertFalse(CullBurstsEnd.shows(nextBurst: CullContentID(rawValue: "burst-2")))
    }

    // MARK: Words

    func testTheSummaryLine() {
        XCTAssertEqual(CullBurstsEnd.headline(summary()), "All 23 bursts reviewed")
        XCTAssertEqual(CullBurstsEnd.countsLine(summary()), "31 kept \u{00B7} 290 set aside")
        XCTAssertEqual(CullBurstsEnd.summaryLine(summary()), "All 23 bursts reviewed \u{00B7} 31 kept \u{00B7} 290 set aside")
    }

    func testOneBurst() {
        XCTAssertEqual(CullBurstsEnd.headline(summary(bursts: 1)), "1 burst reviewed")
    }

    func testLargeCountsAreGrouped() {
        let line = CullBurstsEnd.countsLine(summary(kept: 1_200, setAside: 0))
        XCTAssertEqual(line, "\(1_200.formatted()) kept \u{00B7} 0 set aside")
    }

    func testSkippedBurstsAreNotCalledReviewed() {
        let one = summary(notReviewed: 1)
        XCTAssertEqual(CullBurstsEnd.headline(one), "End of the bursts")
        XCTAssertEqual(CullBurstsEnd.detail(one), "1 burst still needs review.")
        XCTAssertEqual(CullBurstsEnd.reviewRemainingTitle(one), "Review 1 More Burst")

        let three = summary(notReviewed: 3)
        XCTAssertEqual(CullBurstsEnd.detail(three), "3 bursts still need review.")
        XCTAssertEqual(CullBurstsEnd.reviewRemainingTitle(three), "Review 3 More Bursts")
    }

    func testNothingExtraWhenEverythingIsReviewed() {
        XCTAssertNil(CullBurstsEnd.detail(summary()))
        XCTAssertNil(CullBurstsEnd.reviewRemainingTitle(summary()))
    }

    func testNoBursts() {
        XCTAssertEqual(CullBurstsEnd.headline(summary(bursts: 0)), "End of the bursts")
    }

    func testTheFooterSaysNothingHasHappenedYet() {
        XCTAssertEqual(CullBurstsEnd.footer(summary()), "Nothing is moved or deleted until you finish.")
        XCTAssertEqual(CullBurstsEnd.footer(summary(kept: 0, setAside: 0)), "You haven't marked any photos Keep or Reject yet.")
    }

    // MARK: Buttons

    func testButtonTitles() {
        XCTAssertEqual(CullBurstsEnd.finishTitle, CullFinishWording.buttonTitle)
        XCTAssertEqual(CullBurstsEnd.setAsideTitle, "Look at Set-Aside Photos")
    }

    func testSetAsideButtonOnlyWithSetAsidePhotos() {
        XCTAssertTrue(CullBurstsEnd.showsSetAside(summary()))
        XCTAssertFalse(CullBurstsEnd.showsSetAside(summary(setAside: 0)))
    }

    func testFinishFollowsTheFinishButtonsRule() {
        XCTAssertTrue(CullBurstsEnd.finishEnabled(summary()))
        XCTAssertTrue(CullBurstsEnd.finishEnabled(summary(kept: 0)))
        XCTAssertFalse(CullBurstsEnd.finishEnabled(summary(kept: 0, setAside: 0)))
        // Files set aside on the card earlier can still be moved back from Finish.
        XCTAssertTrue(CullBurstsEnd.finishEnabled(summary(kept: 0, setAside: 0), setAsideOnCard: 4))
        XCTAssertTrue(CullBurstsEnd.finishEnabled(summary(kept: 0, setAside: 0), pendingFavorites: 1))
    }

    // MARK: Closing

    func testAnUndoClosesTheScreen() {
        XCTAssertTrue(CullBurstsEnd.closesOnHistoryChange(baseline: 7, now: 6, sheetOpen: false))
        XCTAssertTrue(CullBurstsEnd.closesOnHistoryChange(baseline: 1, now: nil, sheetOpen: false))
    }

    func testNoChangeKeepsItOpen() {
        XCTAssertFalse(CullBurstsEnd.closesOnHistoryChange(baseline: 7, now: 7, sheetOpen: false))
        XCTAssertFalse(CullBurstsEnd.closesOnHistoryChange(baseline: nil, now: nil, sheetOpen: false))
    }

    func testChangesInASheetOverTheScreenKeepItOpen() {
        XCTAssertFalse(CullBurstsEnd.closesOnHistoryChange(baseline: 7, now: 8, sheetOpen: true))
    }
}
