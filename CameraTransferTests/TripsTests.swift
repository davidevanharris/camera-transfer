import XCTest
@testable import CameraTransfer

/// Trips: grouping capture days by the trip-album gap, the owner's edits (rename, join, split) and their
/// storage, the facts per day from the app's records, and the words. All data is synthetic.
final class TripsTests: XCTestCase {
    private let locale = Locale(identifier: "en_GB")

    private func key(_ text: String) -> BestDayKey { BestDayKey(text: text)! }

    private func day(_ text: String, imported: Int = 10, bursts: Int = 0, culled: Bool = false, best: Int = 0,
                     photos: Int = 0) -> TripDayFacts {
        var facts = TripDayFacts(day: key(text))
        facts.imported = imported
        facts.burstsToReview = bursts
        facts.culled = culled
        facts.bestPicks = best
        facts.photos = photos
        return facts
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func utcDate(_ text: String, hour: Int = 12) -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour))!
    }

    // MARK: - Grouping

    func testRuleMatchesTripAlbumGap() {
        XCTAssertEqual(TripGrouping.maxDayStep, 2)
    }

    func testOneRestDayKeepsTripTwoSplitIt() {
        let days = [day("2026-12-10"), day("2026-12-12"), day("2026-12-15")]
        let trips = TripGrouping.group(days)
        XCTAssertEqual(trips.count, 2)
        // Newest first.
        XCTAssertEqual(trips[0].days.map(\.day.text), ["2026-12-15"])
        XCTAssertEqual(trips[1].days.map(\.day.text), ["2026-12-10", "2026-12-12"])
    }

    func testUnsortedInputAndEmptyDaysLeftOut() {
        var nothing = TripDayFacts(day: key("2026-12-11"))
        nothing.thumbnails = ["x"]
        let trips = TripGrouping.group([day("2026-12-12"), nothing, day("2026-12-10")])
        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].days.map(\.day.text), ["2026-12-10", "2026-12-12"])
    }

    func testNoDaysNoTrips() {
        XCTAssertTrue(TripGrouping.group([]).isEmpty)
        XCTAssertTrue(TripGrouping.group([TripDayFacts(day: key("2026-12-10"))]).isEmpty)
    }

    func testGroupingAcrossMonthAndYear() {
        let trips = TripGrouping.group([day("2026-12-31"), day("2027-01-01"), day("2027-01-02")])
        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].title(currentYear: 2027, locale: locale), "31 Dec 2026 \u{2013} 2 Jan 2027")
    }

    func testTitleFromDatesAndYear() {
        let trip = TripGrouping.group([day("2026-12-12"), day("2026-12-14")])[0]
        XCTAssertEqual(trip.title(currentYear: 2026, locale: locale), "12\u{2013}14 Dec")
        XCTAssertEqual(trip.title(currentYear: 2027, locale: locale), "12\u{2013}14 Dec 2026")
    }

    // MARK: - Edits

    func testRenameAndClearName() {
        var edits = TripEdits()
        let trip = TripGrouping.group([day("2026-12-12")])[0]
        edits.rename(trip, to: "  Coast\nweek  ")
        XCTAssertEqual(edits.names["2026-12-12"], "Coast week")
        XCTAssertEqual(TripGrouping.group([day("2026-12-12")], edits: edits)[0].title(currentYear: 2026), "Coast week")
        edits.rename(trip, to: "   ")
        XCTAssertTrue(edits.names.isEmpty)
    }

    func testSplitAtDayBoundaryThenJoinAgain() {
        let days = [day("2026-12-10"), day("2026-12-11"), day("2026-12-12")]
        var edits = TripEdits()
        let trip = TripGrouping.group(days)[0]
        edits.rename(trip, to: "Long weekend")
        edits.split(trip, before: key("2026-12-11"))
        var trips = TripGrouping.group(days, edits: edits)
        XCTAssertEqual(trips.map { $0.days.map(\.day.text) }, [["2026-12-11", "2026-12-12"], ["2026-12-10"]])
        XCTAssertEqual(trips[1].name, "Long weekend")
        XCTAssertNil(trips[0].name)

        edits.merge(trips[0], intoPrevious: trips[1])
        trips = TripGrouping.group(days, edits: edits)
        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].name, "Long weekend")
        XCTAssertTrue(edits.splitBefore.isEmpty)
        XCTAssertTrue(edits.joinBefore.isEmpty)
    }

    func testSplitOnFirstDayDoesNothing() {
        let days = [day("2026-12-10"), day("2026-12-11")]
        var edits = TripEdits()
        edits.split(TripGrouping.group(days)[0], before: key("2026-12-10"))
        XCTAssertTrue(edits.isEmpty)
    }

    func testJoinFarApartTripsKeepsEarlierNameOrCarriesLater() {
        let days = [day("2026-11-01"), day("2026-12-10")]
        var edits = TripEdits()
        var trips = TripGrouping.group(days)
        edits.rename(trips[0], to: "Later trip")
        edits.merge(trips[0], intoPrevious: trips[1])
        trips = TripGrouping.group(days, edits: edits)
        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].name, "Later trip")
        XCTAssertEqual(edits.joinBefore, ["2026-12-10"])

        // Splitting the joined day again only removes the join.
        edits.split(trips[0], before: key("2026-12-10"))
        XCTAssertTrue(edits.joinBefore.isEmpty)
        XCTAssertTrue(edits.splitBefore.isEmpty)
        XCTAssertEqual(TripGrouping.group(days, edits: edits).count, 2)
    }

    func testPreviousTrip() {
        let trips = TripGrouping.group([day("2026-11-01"), day("2026-12-10")])
        XCTAssertEqual(TripGrouping.previous(of: trips[0], in: trips)?.id, "2026-11-01")
        XCTAssertNil(TripGrouping.previous(of: trips[1], in: trips))
    }

    func testEditsPersistInStore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TripsTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TripEditsStore(directory: folder)
        XCTAssertEqual(store.load(), TripEdits())
        var edits = TripEdits()
        edits.names["2026-12-10"] = "Islands"
        edits.splitBefore = ["2026-12-12"]
        edits.joinBefore = ["2026-12-20"]
        XCTAssertTrue(store.save(edits))
        XCTAssertEqual(TripEditsStore(directory: folder).load(), edits)
    }

    func testUnreadableOrNewerStoreReadsAsNoEdits() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TripsTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TripEditsStore(directory: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.fileURL)
        XCTAssertEqual(store.load(), TripEdits())
        try Data(#"{"version":99,"names":{},"splitBefore":[],"joinBefore":[]}"#.utf8).write(to: store.fileURL)
        XCTAssertEqual(store.load(), TripEdits())
    }

    // MARK: - Facts from records

    func testFactsFromHistoryCullsBestAndLibrary() {
        var entry = ImportHistoryEntry(id: "a", sourceName: "Card A", startedAt: Date(), endedAt: Date(), outcome: .finished,
                                       destination: "Photos library", imported: 30, alreadyImported: 0, notImported: 0,
                                       remaining: 0, cause: nil, problems: [])
        entry.captureDays = ["2026-12-10": 20, "2026-12-11": 10]
        let cullDay = CullSessionRecord(id: "c1", kind: .photos, photosScope: .day(utcDate("2026-12-10")), title: "10 Dec",
                                        photoCount: 20, burstsToReview: 4, analysisComplete: true,
                                        analysisVersion: FrameAnalysis.currentVersion, lastOpened: Date())
        let cullDone = CullSessionRecord(id: "c2", kind: .folder, title: "CARD", firstDate: utcDate("2026-12-11", hour: 8),
                                         lastDate: utcDate("2026-12-11", hour: 18), photoCount: 10, burstsToReview: 0,
                                         analysisComplete: true, analysisVersion: FrameAnalysis.currentVersion, lastOpened: Date())
        let best = BestDayRecord(day: key("2026-12-11"), ranAt: Date(), analysisVersion: FrameAnalysis.currentVersion,
                                 photoCount: 10, picks: [CullContentID(rawValue: "P|asset-1"), CullContentID(rawValue: "V|asset-2")])
        let library = [key("2026-12-12"): TripLibraryDay(count: 7, sample: ["asset-9"])]
        let facts = TripFactsBuilder.build(history: [entry], culls: [cullDay, cullDone], bestDays: [best], library: library,
                                           calendar: utc)
        XCTAssertEqual(facts.map(\.day.text), ["2026-12-10", "2026-12-11", "2026-12-12"])
        XCTAssertEqual(facts[0].imported, 20)
        XCTAssertEqual(facts[0].burstsToReview, 4)
        XCTAssertEqual(facts[1].imported, 10)
        XCTAssertTrue(facts[1].culled)
        XCTAssertEqual(facts[1].bestPicks, 2)
        XCTAssertEqual(facts[1].thumbnails, ["asset-1"])
        XCTAssertEqual(facts[2].photos, 7)
        XCTAssertEqual(facts[2].thumbnails, ["asset-9"])
    }

    func testCardCullReadsCameraClockInUTC() {
        // 23:30 on the camera's clock stays on the 10th, whatever the phone's time zone.
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let record = CullSessionRecord(id: "c", kind: .folder, title: "CARD", firstDate: utcDate("2026-12-10", hour: 23),
                                       lastDate: utcDate("2026-12-10", hour: 23), photoCount: 5, burstsToReview: 2,
                                       analysisComplete: true, analysisVersion: FrameAnalysis.currentVersion, lastOpened: Date())
        XCTAssertEqual(TripFactsBuilder.cullDays(record, calendar: tokyo).map(\.text), ["2026-12-10"])
    }

    func testLongerCullMarksDaysWithoutSplittingCount() {
        let record = CullSessionRecord(id: "c", kind: .folder, title: "CARD", firstDate: utcDate("2026-12-10"),
                                       lastDate: utcDate("2026-12-12"), photoCount: 50, burstsToReview: 9,
                                       analysisComplete: true, analysisVersion: FrameAnalysis.currentVersion, lastOpened: Date())
        let facts = TripFactsBuilder.build(history: [], culls: [record], bestDays: [], library: [:], calendar: utc)
        XCTAssertEqual(facts.count, 3)
        XCTAssertTrue(facts.allSatisfy { $0.inLongerCullToReview && $0.burstsToReview == 0 })
    }

    func testVeryLongCullAndUndatedCullLeftOut() {
        let long = CullSessionRecord(id: "c", kind: .folder, title: "ALL", firstDate: utcDate("2026-01-01"),
                                     lastDate: utcDate("2026-12-12"), photoCount: 5000, burstsToReview: 9,
                                     analysisComplete: true, analysisVersion: FrameAnalysis.currentVersion, lastOpened: Date())
        let undated = CullSessionRecord(id: "d", kind: .library, title: "Library", photoCount: 5, burstsToReview: 1,
                                        analysisComplete: true, analysisVersion: FrameAnalysis.currentVersion, lastOpened: Date())
        XCTAssertTrue(TripFactsBuilder.build(history: [], culls: [long, undated], bestDays: [], library: [:], calendar: utc).isEmpty)
    }

    func testCaptureDaysFromJournalCountOnlyItemsInPhotos() {
        let header = ImportSessionState.Header(sessionID: "s", sourceID: "card", sourceName: "CARD", options: ImportOptions(),
                                               units: [["a"], ["b"], ["c"], ["d"]], unitNames: ["a", "b", "c", "d"],
                                               startedAt: Date())
        var state = ImportSessionState(header: header)
        XCTAssertNil(ImportCaptureDays.counts(state))
        state.header.unitCaptureDates = [utcDate("2026-12-10", hour: 23), utcDate("2026-12-11", hour: 1), nil, utcDate("2026-12-11")]
        state.apply(.init(unitID: "a", status: .done(assetIdentifier: "x")))
        state.apply(.init(unitID: "b", status: .done(assetIdentifier: "y")))
        state.apply(.init(unitID: "c", status: .done(assetIdentifier: "z")))
        state.apply(.init(unitID: "d", status: .failed("no")))
        XCTAssertEqual(ImportCaptureDays.counts(state), ["2026-12-10": 1, "2026-12-11": 1])
    }

    // MARK: - Words

    func testDayLineWords() {
        XCTAssertEqual(TripWording.dayLine(day("2026-12-10", imported: 212, bursts: 14), locale: locale),
                       "Imported 212 \u{00B7} 14 bursts to review \u{00B7} Best not picked")
        XCTAssertEqual(TripWording.dayLine(day("2026-12-10", imported: 1, culled: true, best: 9), locale: locale),
                       "Imported 1 \u{00B7} Culled \u{00B7} Best picked")
        XCTAssertEqual(TripWording.dayLine(day("2026-12-10", imported: 0, photos: 1), locale: locale),
                       "1 photo \u{00B7} Not culled \u{00B7} Best not picked")
        var longer = day("2026-12-10", imported: 1_204)
        longer.inLongerCullToReview = true
        XCTAssertEqual(TripWording.dayLine(longer, locale: locale), "Imported 1,204 \u{00B7} Bursts to review \u{00B7} Best not picked")
        var overnight = TripDayFacts(day: key("2026-12-10"))
        overnight.analyzedNotOpened = true
        XCTAssertEqual(TripWording.dayLine(overnight, locale: locale), "Analyzed, not reviewed")
        XCTAssertEqual(TripWording.dayLine(TripDayFacts(day: key("2026-12-10")), locale: locale), "")
    }

    func testTripLineWords() {
        let trip = TripGrouping.group([day("2026-12-10", imported: 1_000, bursts: 2), day("2026-12-11", imported: 212)])[0]
        XCTAssertEqual(TripWording.tripLine(trip, locale: locale), "2 days \u{00B7} 1,212 photos \u{00B7} 1 day to review")
        let single = TripGrouping.group([day("2026-12-10", imported: 1)])[0]
        XCTAssertEqual(TripWording.tripLine(single, locale: locale), "1 day \u{00B7} 1 photo")
    }

    func testDayTitle() {
        XCTAssertEqual(TripWording.dayTitle(key("2026-12-12"), currentYear: 2026, locale: locale), "Sat 12 Dec")
        XCTAssertTrue(TripWording.dayTitle(key("2025-12-12"), currentYear: 2026, locale: locale).contains("2025"))
    }
}
