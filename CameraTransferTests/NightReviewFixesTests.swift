import XCTest
@testable import CameraTransfer

/// Fixes from the overnight review: keys behind a covering screen, Library Check dismissals per finding,
/// Daily Practice's day. (The fixes provable with the app's earlier API are in NightReviewRegressionTests.)
final class NightReviewFixesTests: XCTestCase {
    private func appSource(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("CameraTransfer").appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Keys behind the photo editor and Photos Near This One

    func testPresenterKeysAreOffUnderAnythingItPresented() {
        XCTAssertTrue(ShortcutCover.presenterKeysOn(covers: [false, false, false]))
        XCTAssertFalse(ShortcutCover.presenterKeysOn(covers: [false, true, false]), "photo editor open")
        XCTAssertFalse(ShortcutCover.presenterKeysOn(covers: [false, false, true]), "Photos Near This One open")
    }

    func testBurstReviewAndBestPhotosTurnTheirKeysOffUnderTheEditorAndNearby() throws {
        let review = try appSource("UI/Culling/BurstReviewView.swift")
        XCTAssertTrue(review.contains("ShortcutCover.presenterKeysOn(covers: [showFullScreen, editing != nil, nearby != nil])"))
        let best = try appSource("UI/Culling/BestOfDayResultsView.swift")
        XCTAssertTrue(best.contains("ShortcutCover.presenterKeysOn(covers: [editing != nil, nearby != nil])"))
    }

    // MARK: Library Check

    func testNotADateErrorHidesThePhotoOnlyFromDateErrors() {
        let saved: Set<String> = [LTHealthDismissals.key("raw-1", .badDates)]
        XCTAssertTrue(LTHealthDismissals.isDismissed("raw-1", in: .badDates, saved: saved))
        XCTAssertFalse(LTHealthDismissals.isDismissed("raw-1", in: .rawWithoutJPEG, saved: saved))
        XCTAssertFalse(LTHealthDismissals.isDismissed("raw-1", in: .videosWithoutLocation, saved: saved))
        // Saved by an earlier version as a bare id: that was always a Date Errors choice.
        XCTAssertTrue(LTHealthDismissals.isDismissed("old", in: .badDates, saved: ["old"]))
        XCTAssertFalse(LTHealthDismissals.isDismissed("old", in: .rawWithoutJPEG, saved: ["old"]))
    }

    // MARK: Daily Practice

    func testDailyPracticeKeepsItsQuestionsForTheWholeLocalDay() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let afternoon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15)))
        let evening = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 17)))
        let nextMorning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 7)))
        XCTAssertEqual(LearnPractice.seed(for: afternoon, timeZone: zone), LearnPractice.seed(for: evening, timeZone: zone))
        XCTAssertNotEqual(LearnPractice.seed(for: evening, timeZone: zone), LearnPractice.seed(for: nextMorning, timeZone: zone))
    }
}
