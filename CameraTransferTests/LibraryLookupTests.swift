import XCTest
@testable import CameraTransfer

final class LibraryLookupTests: XCTestCase {

    private func item(_ name: String, captured: Date?, modified: Date? = nil) -> ImportItem {
        var item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                              kind: ImportMediaKind.classify(name) ?? .photo, size: 100, captureDate: captured)
        item.modified = modified
        return item
    }

    // MARK: Date-bounded lookup for one card

    func testTheCardIsCheckedWithOneFetchBoundedByItsDates() {
        let first = Date(timeIntervalSince1970: 1_700_000_000)
        let last = first.addingTimeInterval(3 * 86_400)
        let items = [item("IMG_0001.JPG", captured: first), item("IMG_0002.JPG", captured: last),
                     item("IMG_0003.JPG", captured: nil, modified: first.addingTimeInterval(3600))]
        var fetches: [ClosedRange<Date>] = []
        let library = [
            LibraryAssetRecord(id: "in", filenames: ["IMG_0001.JPG"], created: Int64(first.timeIntervalSince1970), width: 0, height: 0),
            LibraryAssetRecord(id: "otherName", filenames: ["IMG_9999.JPG"], created: Int64(last.timeIntervalSince1970), width: 0, height: 0)
        ]
        let provider = CardLibraryLookup.provider(for: items) { range in
            fetches.append(range)
            return library
        }
        XCTAssertEqual(fetches.count, 1, "one fetch for the whole card")
        XCTAssertEqual(fetches.first?.lowerBound, first.addingTimeInterval(-86_400), "a day before the first capture")
        XCTAssertEqual(fetches.first?.upperBound, last.addingTimeInterval(86_400), "a day after the last")
        XCTAssertEqual(provider.importedReason(for: items[0]), .inPhotosLibrary)
        XCTAssertNil(provider.importedReason(for: items[1]))
    }

    func testAShiftedTimeZoneIsInsideTheRange() {
        let captured = Date(timeIntervalSince1970: 1_700_000_000)
        let items = [item("A.JPG", captured: captured)]
        // Photos' instant differs from the zone-less EXIF time by whole hours (up to 14).
        let shifted = captured.addingTimeInterval(-9 * 3600)
        let provider = CardLibraryLookup.provider(for: items) { range in
            XCTAssertTrue(range.contains(shifted))
            return [LibraryAssetRecord(id: "a", filenames: ["A.JPG"], created: Int64(shifted.timeIntervalSince1970), width: 0, height: 0)]
        }
        XCTAssertEqual(provider.importedReason(for: items[0]), .inPhotosLibrary)
    }

    func testNoDatesNoFetch() {
        var fetched = false
        let items = [item("A.JPG", captured: nil)]
        let provider = CardLibraryLookup.provider(for: items) { _ in fetched = true; return [] }
        XCTAssertFalse(fetched)
        XCTAssertTrue(provider.isEmpty)
        XCTAssertEqual(CardLibraryLookup.undated(items), 1, "said, not silently treated as new")
    }

    // MARK: The whole-library walk yields to imports

    func testWalkPausesBetweenPagesWhileAnImportRunsAndResumes() async throws {
        let activity = PhotosImportActivity()
        let pauses = PauseChecks(endingAfter: 3, activity: activity)
        var pages: [Range<Int>] = []
        var pausedAt: [Int] = []
        var resumes = 0
        try await LibraryIndexPaging.walk(
            total: 1_050, pageSize: 200,
            shouldPause: { activity.isBusy },
            isCancelled: { false },
            sleep: { _ in pauses.tick() },
            onPause: { paused in
                if paused { pausedAt.append(pages.count) } else { resumes += 1 }
            },
            page: { range in
                XCTAssertFalse(activity.isBusy, "no page is read while an import adds to Photos")
                pages.append(range)
                // An import starts while page 2 is read; it ends after three pause checks.
                if pages.count == 2 { activity.begin() }
            })
        XCTAssertEqual(pages.map(\.lowerBound), [0, 200, 400, 600, 800, 1_000], "every page once, in order, none skipped")
        XCTAssertEqual(pages.last?.upperBound, 1_050)
        XCTAssertEqual(pausedAt, [2], "paused between pages, never inside one")
        XCTAssertEqual(resumes, 1)
        XCTAssertEqual(pauses.count, 3)
    }

    func testWalkStopsWhenCancelledDuringAPause() async {
        var pages = 0
        do {
            try await LibraryIndexPaging.walk(total: 1_000, pageSize: 100,
                                              shouldPause: { pages >= 1 },
                                              isCancelled: { pages >= 1 && Date() > .distantPast },
                                              sleep: { _ in },
                                              page: { _ in pages += 1 })
            XCTFail("cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(pages, 1)
    }

    func testActivityCountsOverlappingImports() {
        let activity = PhotosImportActivity()
        XCTAssertFalse(activity.isBusy)
        activity.begin(); activity.begin()
        activity.end()
        XCTAssertTrue(activity.isBusy, "another import still adds to Photos")
        activity.end(); activity.end()
        XCTAssertFalse(activity.isBusy)
    }
}

/// Counts pause checks and ends the simulated import after `endingAfter` of them.
final class PauseChecks: @unchecked Sendable {
    private let lock = NSLock()
    private var ticks = 0
    private let endingAfter: Int
    private let activity: PhotosImportActivity

    init(endingAfter: Int, activity: PhotosImportActivity) {
        self.endingAfter = endingAfter
        self.activity = activity
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return ticks }

    func tick() {
        lock.lock()
        ticks += 1
        let end = ticks == endingAfter
        lock.unlock()
        if end { activity.end() }
    }
}
