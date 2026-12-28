import XCTest
@testable import CameraTransfer

/// A deferred RAW check finishes the History entry of its import (synthetic data only).
final class HistoryRAWResolutionTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("rawres-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// First run: 10 items, of which 3 pairs (6 files) wait for their RAW check; 1 video.
    private func firstRun(id: String = "s1") -> ImportHistoryEntry {
        var entry = ImportHistoryEntry(id: id, sourceName: "Sample Card", startedAt: Date(timeIntervalSince1970: 1_765_000_000),
                                       endedAt: Date(timeIntervalSince1970: 1_765_000_100), outcome: .finished,
                                       destination: "Photos library", imported: 10, alreadyImported: 2, notImported: 0,
                                       remaining: 0, cause: nil, problems: [])
        entry.rawCheckPendingPairs = 3
        entry.rawCheckPendingFiles = 6
        entry.countedFiles = 13
        entry.countedPairs = 4
        entry.countedVideos = 1
        entry.countsLine = ImportCounts.line(items: 10, files: 13, pairs: 4, videos: 1)
        return entry
    }

    /// A later run that confirmed `confirmed` pairs and has `stillPending` left.
    private func laterRun(confirmed: Int, stillPending: Int, id: String = "s1") -> ImportHistoryEntry {
        var entry = ImportHistoryEntry(id: id, sourceName: "Sample Card", startedAt: Date(timeIntervalSince1970: 1_765_000_000),
                                       endedAt: Date(timeIntervalSince1970: 1_765_000_900), outcome: .finished,
                                       destination: "Photos library", imported: confirmed + stillPending, alreadyImported: 0,
                                       notImported: 0, remaining: 0, cause: nil, problems: [])
        if stillPending > 0 {
            entry.rawCheckPendingPairs = stillPending
            entry.rawCheckPendingFiles = stillPending * 2
        }
        entry.countedFiles = (confirmed + stillPending) * 2
        entry.countedPairs = confirmed + stillPending
        entry.countedVideos = 0
        return entry
    }

    func testAllPendingPairsConfirmedMakeTheEntryFinal() {
        let merged = firstRun().resolvingRAWChecks(with: laterRun(confirmed: 3, stillPending: 0), alreadyImported: 2, notImported: 0)
        XCTAssertEqual(merged.imported, 10)
        XCTAssertFalse(merged.hasPendingRAWChecks)
        XCTAssertEqual(merged.outcome, .finished)
        XCTAssertEqual(merged.headline, "Imported 10 items")
        XCTAssertEqual(merged.countsLine, ImportCounts.line(items: 10, files: 13, pairs: 4, videos: 1))
        XCTAssertEqual(merged.alreadyImported, 2)
        XCTAssertEqual(merged.endedAt, Date(timeIntervalSince1970: 1_765_000_900))
    }

    func testPairsFoundMissingAreNoLongerCountedAsAdded() {
        var later = laterRun(confirmed: 2, stillPending: 0)
        later.notImported = 1
        later.outcome = .finishedWithProblems
        later.problems = [.init(name: "SAMPLE0003", reason: "Not found in Photos")]
        let merged = firstRun().resolvingRAWChecks(with: later, alreadyImported: 2, notImported: 1)
        XCTAssertEqual(merged.imported, 9)
        XCTAssertEqual(merged.notImported, 1)
        XCTAssertEqual(merged.outcome, .finishedWithProblems)
        XCTAssertEqual(merged.headline, "Imported 9 items, 1 didn't import")
        XCTAssertEqual(merged.problems.map(\.name), ["SAMPLE0003"])
        XCTAssertEqual(merged.countsLine, ImportCounts.line(items: 9, files: 11, pairs: 3, videos: 1))
    }

    func testPairsStillPendingStayCountedAsPending() {
        let merged = firstRun().resolvingRAWChecks(with: laterRun(confirmed: 1, stillPending: 2), alreadyImported: 2, notImported: 0)
        XCTAssertEqual(merged.imported, 10)
        XCTAssertEqual(merged.rawCheckPendingPairs, 2)
        XCTAssertEqual(merged.rawCheckPendingFiles, 4)
        XCTAssertEqual(merged.countsLine, ImportCounts.line(items: 10, files: 13, pairs: 4, videos: 1))
    }

    func testAnEntryWithoutPendingPairsIsReplacedAsBefore() {
        var plain = firstRun()
        plain.rawCheckPendingPairs = nil
        let later = laterRun(confirmed: 0, stillPending: 0)
        XCTAssertEqual(plain.resolvingRAWChecks(with: later, alreadyImported: 0, notImported: 0), later)
    }

    func testAStoppedImportStaysStoppedWhileItemsAreLeft() {
        var first = firstRun()
        first.outcome = .stopped
        first.stopReason = .userStopped
        first.remaining = 5
        var later = laterRun(confirmed: 3, stillPending: 0)
        later.remaining = 5
        let merged = first.resolvingRAWChecks(with: later, alreadyImported: 2, notImported: 0)
        XCTAssertEqual(merged.outcome, .stopped)
        XCTAssertEqual(merged.stopReason, .userStopped)
        XCTAssertEqual(merged.remaining, 5)
    }

    func testTheStoreFinishesTheEntryAndKeepsUnreadableOnes() throws {
        let url = directory.appendingPathComponent("import-history.json")
        let store = ImportHistoryStore(fileURL: url)
        store.record(firstRun())
        var other = firstRun(id: "other")
        other.rawCheckPendingPairs = nil
        other.endedAt = Date(timeIntervalSince1970: 1_764_000_000)
        store.record(other)
        // Damage one element the way a newer build might have written it.
        var objects = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]] ?? []
        objects.append(["outcome": "someOutcomeOfANewerBuild", "id": "future"])
        try JSONSerialization.data(withJSONObject: objects).write(to: url)

        let recorded = store.recordResolvingRAWChecks(laterRun(confirmed: 3, stillPending: 0), alreadyImported: 2, notImported: 0)
        XCTAssertFalse(recorded.hasPendingRAWChecks)
        let entries = store.entries()
        XCTAssertEqual(entries.map(\.id), ["s1", "other"], "one entry per import")
        XCTAssertFalse(try XCTUnwrap(entries.first).hasPendingRAWChecks)
        XCTAssertEqual(entries.first?.imported, 10)
        XCTAssertEqual(store.unreadableCount(), 1)
    }

    func testEntriesFromOlderBuildsStillDecode() throws {
        let json = """
        {"id":"old","sourceName":"Sample Card","startedAt":"2026-01-01T10:00:00Z","endedAt":"2026-01-01T10:05:00Z",
         "outcome":"finished","destination":"Photos library","imported":4,"alreadyImported":0,"notImported":0,
         "remaining":0,"problems":[]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(ImportHistoryEntry.self, from: Data(json.utf8))
        XCTAssertFalse(entry.hasPendingRAWChecks)
        XCTAssertNil(entry.countedFiles)
    }
}
