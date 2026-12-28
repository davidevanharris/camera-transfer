import XCTest
@testable import CameraTransfer

/// An Import History row says its count once, with a noun: "Imported 86" over "… · 86 items" said the
/// number twice and the first time without saying 86 of what.
final class HistoryRowCountsTests: XCTestCase {
    private func entry(imported: Int, countsLine: String?, already: Int = 0, notImported: Int = 0,
                       outcome: ImportHistoryEntry.Outcome = .finished) -> ImportHistoryEntry {
        var entry = ImportHistoryEntry(id: "e", sourceName: "SAMPLE_CARD", startedAt: Date(timeIntervalSince1970: 0),
                                       endedAt: Date(timeIntervalSince1970: 60), outcome: outcome, destination: "Photos library",
                                       imported: imported, alreadyImported: already, notImported: notImported, remaining: 0,
                                       cause: nil, problems: [])
        entry.countsLine = countsLine
        return entry
    }

    func testTheCountIsSaidOnceWithItsNoun() {
        let row = entry(imported: 86, countsLine: ImportCounts.line(items: 86, files: 86, pairs: 0, videos: 0))
        XCTAssertEqual(row.headlineUnderStatus, "Imported 86 items")
        XCTAssertNil(HistoryTimeline.extraCounts(row), "the line under it does not repeat 86 items")
        XCTAssertFalse(HistoryTimeline.metaLine(row).contains("86"), HistoryTimeline.metaLine(row))
        XCTAssertEqual(HistoryTimeline.spokenSummary(row, status: "Done").components(separatedBy: "86").count - 1, 1)
    }

    func testOneItemAndGroupedNumbers() {
        XCTAssertEqual(entry(imported: 1, countsLine: nil).headlineUnderStatus, "Imported 1 item")
        XCTAssertEqual(entry(imported: 1_939, countsLine: nil).headlineUnderStatus, "Imported \(1_939.formatted()) items")
    }

    func testFilesPairsAndVideosStayWithoutTheItemCount() {
        let row = entry(imported: 22, countsLine: ImportCounts.line(items: 22, files: 26, pairs: 4, videos: 4))
        XCTAssertEqual(HistoryTimeline.extraCounts(row), "26 files: 4 RAW+JPEG pairs, 4 videos")
        XCTAssertTrue(HistoryTimeline.metaLine(row).hasSuffix("26 files: 4 RAW+JPEG pairs, 4 videos"))
    }

    func testWithoutACountsLineOnlyWhatTheHeadlineDoesNotSay() {
        XCTAssertEqual(HistoryTimeline.extraCounts(entry(imported: 5, countsLine: nil, already: 3)), "3 already imported")
        XCTAssertNil(HistoryTimeline.extraCounts(entry(imported: 5, countsLine: nil)))
        let problems = entry(imported: 9, countsLine: nil, notImported: 1, outcome: .finishedWithProblems)
        XCTAssertEqual(problems.headline, "Imported 9 items, 1 didn't import")
        XCTAssertNil(HistoryTimeline.extraCounts(problems), "the headline and the detail line already say it")
    }
}
