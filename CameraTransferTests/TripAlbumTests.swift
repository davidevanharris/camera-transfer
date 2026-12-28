import XCTest
@testable import CameraTransfer

/// Trip albums after an import: grouping by capture-time gaps, names across month and year ends, photos
/// without dates, several cameras in one album, and the additive write with Undo. Dates are built in UTC
/// (the app reads camera-clock times as UTC), so nothing depends on the test machine's time zone or language.
final class TripAlbumTests: XCTestCase {
    /// Month names follow the phone's language in the app; the tests fix one so they pass anywhere.
    private let en = Locale(identifier: "en_US_POSIX")

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        RawPairing.utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func photo(_ id: String, _ date: Date?, camera: String? = "Camera A") -> AlbumCandidate {
        AlbumCandidate(id: id, captureDate: date, cameraName: camera)
    }

    // MARK: Names

    func testNamesForOneDayAndWithinAMonth() {
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 12, 12), end: date(2026, 12, 12, 23), locale: en), "12 Dec 2026")
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 12, 12), end: date(2026, 12, 19), locale: en), "12\u{2013}19 Dec 2026")
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 12, 12), end: date(2026, 12, 19), omittingYear: 2026, locale: en), "12\u{2013}19 Dec")
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 12, 12), end: date(2026, 12, 19), omittingYear: 2025, locale: en), "12\u{2013}19 Dec 2026")
    }

    func testNamesAcrossMonthAndYearEnds() {
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 11, 28), end: date(2026, 12, 3), locale: en), "28 Nov \u{2013} 3 Dec 2026")
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 12, 28), end: date(2027, 1, 3), locale: en), "28 Dec 2026 \u{2013} 3 Jan 2027")
        // The year stays when the trip runs into another year, even with the short form asked for.
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 12, 28), end: date(2027, 1, 3), omittingYear: 2026, locale: en),
                       "28 Dec 2026 \u{2013} 3 Jan 2027")
        // Reversed ends give the same name.
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 12, 3), end: date(2026, 11, 28), locale: en), "28 Nov \u{2013} 3 Dec 2026")
    }

    func testDayIsReadInUTCNotTheLocalZone() {
        // 23:30 on the camera's clock is still that day, wherever the phone is.
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 5, 1, 0, 10), end: date(2026, 5, 1, 23, 30), locale: en), "1 May 2026")
    }

    // MARK: Gap splitting

    func testGapSplitsTrips() {
        let photos = [
            photo("a", date(2026, 12, 12, 8)), photo("b", date(2026, 12, 13, 18)),
            // A rest day (36 h without shooting) does not split the trip.
            photo("c", date(2026, 12, 15, 6)), photo("d", date(2026, 12, 19, 9)),
            // Three days later: a new trip.
            photo("e", date(2026, 12, 22, 10)),
        ]
        let plan = TripAlbumPlanner.plan(photos, mode: .trip, gap: 48 * 3600, locale: en)
        XCTAssertEqual(plan.proposals.map(\.title), ["12\u{2013}15 Dec 2026", "19 Dec 2026", "22 Dec 2026"])
        XCTAssertEqual(plan.proposals.map(\.memberIDs), [["a", "b", "c"], ["d"], ["e"]])

        let wide = TripAlbumPlanner.plan(photos, mode: .trip, gap: 5 * 24 * 3600, locale: en)
        XCTAssertEqual(wide.proposals.map(\.title), ["12\u{2013}22 Dec 2026"])
        XCTAssertEqual(wide.photoCount, 5)
    }

    func testOnePerDay() {
        let photos = [photo("a", date(2026, 12, 31, 22)), photo("b", date(2027, 1, 1, 1)), photo("c", date(2027, 1, 1, 9))]
        let plan = TripAlbumPlanner.plan(photos, mode: .day, locale: en)
        XCTAssertEqual(plan.proposals.map(\.title), ["31 Dec 2026", "1 Jan 2027"])
        XCTAssertEqual(plan.proposals.map(\.memberIDs), [["a"], ["b", "c"]])
    }

    // MARK: Cameras

    func testOneCameraAndSeveralCamerasMakeOneAlbumPerTrip() {
        let one = [photo("a", date(2026, 6, 1)), photo("b", date(2026, 6, 2))]
        XCTAssertEqual(TripAlbumPlanner.plan(one, mode: .trip, locale: en).proposals.count, 1)

        let several = [
            photo("om", date(2026, 6, 1, 9), camera: "Camera A"),
            photo("gr", date(2026, 6, 1, 10), camera: "Camera B"),
            photo("action", date(2026, 6, 2, 7), camera: nil),
        ]
        let plan = TripAlbumPlanner.plan(several, mode: .trip, locale: en)
        XCTAssertEqual(plan.proposals.count, 1, "never split by camera")
        XCTAssertEqual(plan.proposals.first?.memberIDs, ["om", "gr", "action"])
        XCTAssertEqual(plan.proposals.first?.title, "1\u{2013}2 Jun 2026")
    }

    func testALaterCardFromTheSameTripAddsToTheEarlierAlbum() {
        // The first card (one camera) made "12–16 Dec 2026"; the second camera's card covers 15–17 Dec.
        let known = [TripAlbumRecord(title: "12\u{2013}16 Dec 2026", start: date(2026, 12, 12), end: date(2026, 12, 16))]
        let secondCard = [photo("x", date(2026, 12, 15), camera: "Camera B"), photo("y", date(2026, 12, 17, 9), camera: "Camera B")]
        let plan = TripAlbumPlanner.plan(secondCard, mode: .trip, known: known, locale: en)
        XCTAssertEqual(plan.proposals.map(\.title), ["12\u{2013}16 Dec 2026"])
        XCTAssertEqual(plan.proposals.first?.extendsKnownTrip, true)
        XCTAssertEqual(TripAlbumWording.rowTitle(plan, currentYear: 2026, locale: en), "Add to the Album \u{201C}12\u{2013}16 Dec 2026\u{201D}")

        // Far from any known trip: a new album.
        let later = TripAlbumPlanner.plan([photo("z", date(2027, 2, 1))], mode: .trip, known: known, locale: en)
        XCTAssertEqual(later.proposals.first?.extendsKnownTrip, false)
        XCTAssertEqual(later.proposals.first?.title, "1 Feb 2027")

        // One per day ignores known trips (the day's own name already finds the same album).
        let days = TripAlbumPlanner.plan(secondCard, mode: .day, known: known, locale: en)
        XCTAssertEqual(days.proposals.map(\.title), ["15 Dec 2026", "17 Dec 2026"])
    }

    func testTwoTripsJoiningOneKnownAlbumBecomeOneProposal() {
        let known = [TripAlbumRecord(title: "Long Trip", start: date(2026, 3, 1), end: date(2026, 3, 30))]
        let photos = [photo("a", date(2026, 3, 2)), photo("b", date(2026, 3, 20))]
        let plan = TripAlbumPlanner.plan(photos, mode: .trip, known: known, locale: en)
        XCTAssertEqual(plan.proposals.count, 1)
        XCTAssertEqual(plan.proposals.first?.memberIDs, ["a", "b"])
    }

    func testRecordsWidenAKnownTitleAndAddNewOnes() {
        let records = [TripAlbumRecord(title: "12\u{2013}16 Dec 2026", start: date(2026, 12, 12), end: date(2026, 12, 16))]
        let proposals = [
            TripAlbumProposal(title: "12\u{2013}16 Dec 2026", memberIDs: ["x"], start: date(2026, 12, 15), end: date(2026, 12, 19)),
            TripAlbumProposal(title: "1 Feb 2027", memberIDs: ["z"], start: date(2027, 2, 1), end: date(2027, 2, 1)),
        ]
        let merged = TripAlbumRecords.merged(records, adding: proposals)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].end, date(2026, 12, 19))
        XCTAssertEqual(merged[0].start, date(2026, 12, 12))
        XCTAssertEqual(merged[1].title, "1 Feb 2027")

        let defaults = UserDefaults(suiteName: "TripAlbumTests-\(UUID().uuidString)")!
        TripAlbumRecords.save(merged, defaults)
        XCTAssertEqual(TripAlbumRecords.load(defaults), merged)
    }

    // MARK: Photos without dates

    func testPhotosWithoutDatesAreLeftOutAndCounted() {
        let photos = [photo("a", date(2026, 7, 4)), photo("n1", nil), photo("n2", nil)]
        let plan = TripAlbumPlanner.plan(photos, mode: .trip, locale: en)
        XCTAssertEqual(plan.proposals.map(\.memberIDs), [["a"]])
        XCTAssertEqual(plan.undatedCount, 2)
        XCTAssertEqual(TripAlbumWording.undatedNote(2), "2 photos without a capture date are left out.")
        XCTAssertEqual(TripAlbumWording.undatedNote(1), "1 photo without a capture date is left out.")
        XCTAssertNil(TripAlbumWording.undatedNote(0))

        let none = TripAlbumPlanner.plan([photo("n", nil)], mode: .trip, locale: en)
        XCTAssertTrue(none.proposals.isEmpty, "no album (and no row) when nothing is dated")
        XCTAssertTrue(TripAlbumPlanner.plan([], mode: .day, locale: en).proposals.isEmpty)
    }

    // MARK: From an import record

    func testCandidatesComeFromDoneUnitsOnly() {
        let items: [String: ImportItem] = [
            "P1.JPG": ImportItem(id: "P1.JPG", filename: "P1.JPG", relativePath: "DCIM/P1.JPG", kind: .photo, size: 1,
                                 captureDate: date(2026, 8, 1, 10)),
            "P1.ORF": ImportItem(id: "P1.ORF", filename: "P1.ORF", relativePath: "DCIM/P1.ORF", kind: .photo, size: 1,
                                 captureDate: date(2026, 8, 1, 9)),
        ]
        let statuses: [String: ImportUnitStatus] = [
            "P1.JPG+P1.ORF": .done(assetIdentifier: "asset-1"),
            "P2.JPG": .done(assetIdentifier: "asset-2"),
            "P3.JPG": .failed("no space"),
            "P4.JPG": .done(assetIdentifier: nil),
        ]
        let candidates = TripAlbumCandidates.make(
            units: [["P1.JPG", "P1.ORF"], ["P2.JPG"], ["P3.JPG"], ["P4.JPG"]],
            unitCaptureDates: [nil, date(2026, 8, 3), date(2026, 8, 4), nil],
            status: { statuses[$0] ?? .pending }, item: { items[$0] })
        XCTAssertEqual(candidates.map(\.id), ["asset-1", "asset-2"])
        XCTAssertEqual(candidates[0].captureDate, date(2026, 8, 1, 9), "earliest file of a pair")
        XCTAssertEqual(candidates[1].captureDate, date(2026, 8, 3), "the record's date when the card is closed")
    }

    // MARK: Wording

    func testRowAndButtonWording() {
        let one = TripAlbumPlanner.plan([photo("a", date(2026, 12, 12)), photo("b", date(2026, 12, 19))], mode: .trip,
                                        gap: 8 * 24 * 3600, locale: en)
        XCTAssertEqual(TripAlbumWording.rowTitle(one, currentYear: 2026, locale: en), "Make an Album for 12\u{2013}19 Dec")
        XCTAssertEqual(TripAlbumWording.rowDetail(one), "Puts these 2 photos in a new album. You see it before it is made.")
        XCTAssertEqual(TripAlbumWording.buttonTitle(one), "Add 2 Photos to 1 Album")

        let three = TripAlbumPlanner.plan([photo("a", date(2026, 1, 1)), photo("b", date(2026, 2, 1)), photo("c", date(2026, 3, 1))],
                                          mode: .trip, locale: en)
        XCTAssertEqual(TripAlbumWording.rowTitle(three, currentYear: 2026, locale: en), "Make 3 Albums, One per Trip")
        XCTAssertEqual(TripAlbumWording.rowDetail(three), "Puts these 3 photos in 3 new albums by date. You see them before they are made.")
        XCTAssertEqual(TripAlbumWording.buttonTitle(three), "Add 3 Photos to 3 Albums")
    }

    // MARK: Writing (additive, undoable)

    private final class Writer: LTAlbumWriting, @unchecked Sendable {
        var albums: [String: [String]] = [:]
        func findAlbum(title: String, inFolder folder: String?) async -> String? { albums[title] == nil ? nil : title }
        func createAlbum(title: String, inFolder folder: String?) async throws -> String { albums[title] = []; return title }
        func members(ofAlbum albumID: String, among identifiers: [String]) async -> Set<String> {
            Set(albums[albumID] ?? []).intersection(identifiers)
        }
        func add(_ identifiers: [String], toAlbum albumID: String) async throws -> [String] {
            albums[albumID, default: []].append(contentsOf: identifiers)
            return identifiers
        }
        func remove(_ identifiers: [String], fromAlbum albumID: String) async throws {
            albums[albumID]?.removeAll { identifiers.contains($0) }
        }
        func removeAlbumIfEmpty(_ albumID: String) async throws -> Bool {
            guard albums[albumID]?.isEmpty == true else { return false }
            albums[albumID] = nil
            return true
        }
    }

    func testRunAddsOnlyAndUndoTakesOutExactlyThat() async throws {
        let writer = Writer()
        writer.albums["12\u{2013}16 Dec 2026"] = ["earlier", "x"]
        let proposals = [
            TripAlbumProposal(title: "12\u{2013}16 Dec 2026", memberIDs: ["x", "y"], start: date(2026, 12, 15), end: date(2026, 12, 16),
                              extendsKnownTrip: true),
            TripAlbumProposal(title: "1 Feb 2027", memberIDs: ["z"], start: date(2027, 2, 1), end: date(2027, 2, 1)),
        ]
        var lastProgress: (Int, Int)?
        let results = try await TripAlbumRunner.run(proposals, writer: writer, ledger: LTAlbumAddLedger(),
                                                    progress: { lastProgress = ($0, $1) })
        XCTAssertEqual(writer.albums["12\u{2013}16 Dec 2026"], ["earlier", "x", "y"], "nothing removed, nothing twice")
        XCTAssertEqual(writer.albums["1 Feb 2027"], ["z"])
        XCTAssertEqual(results.map(\.added), [1, 1])
        XCTAssertEqual(results.map(\.createdAlbum), [false, true])
        XCTAssertEqual(lastProgress?.0, 3)
        XCTAssertEqual(lastProgress?.1, 3)
        XCTAssertEqual(TripAlbumWording.done(results), "2 photos added to 2 albums.")

        let removed = try await LTAlbumAdder.undo(results, writer: writer)
        XCTAssertEqual(removed, 2)
        XCTAssertEqual(writer.albums["12\u{2013}16 Dec 2026"], ["earlier", "x"], "the earlier album keeps what it had")
        XCTAssertNil(writer.albums["1 Feb 2027"], "the album this run made is removed once empty")
        XCTAssertEqual(TripAlbumWording.undone(2), "Took 2 photos out of the albums again.")
    }

    // MARK: Review additions

    func testMonthNamesFollowTheLanguage() {
        let german = Locale(identifier: "de_DE")
        let name = TripAlbumNaming.name(start: date(2026, 12, 12), end: date(2026, 12, 19), locale: german)
        XCTAssertEqual(name, "12\u{2013}19 \(TripAlbumNaming.monthSymbols(for: german)[11]) 2026")
        XCTAssertEqual(TripAlbumNaming.monthSymbols(for: en), ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                                               "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])
        XCTAssertEqual(TripAlbumNaming.monthSymbols(for: german).count, 12)
    }

    func testALaterLanguageStillFindsTheEarlierTripByItsTitle() {
        // Made in English; the phone is now in German. The second card still adds to the same album.
        let known = [TripAlbumRecord(title: "12\u{2013}16 Dec 2026", start: date(2026, 12, 12), end: date(2026, 12, 16))]
        let plan = TripAlbumPlanner.plan([photo("x", date(2026, 12, 16, 20))], mode: .trip, known: known,
                                         locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(plan.proposals.map(\.title), ["12\u{2013}16 Dec 2026"])
        XCTAssertEqual(plan.proposals.first?.extendsKnownTrip, true)
    }

    func testDayBoundaryMatchesLearnAndBestPhotos() {
        // A late-evening shoot and the next early morning, on the camera's clock.
        let late = date(2026, 12, 20, 23, 50), early = date(2026, 12, 21, 0, 20)
        XCTAssertEqual(TripAlbumNaming.dayKey(late).text, "2026-12-20")
        XCTAssertEqual(TripAlbumNaming.dayKey(late).text, LearnTimeline.dayKey(late))
        XCTAssertEqual(TripAlbumNaming.dayKey(early).text, LearnTimeline.dayKey(early))
        XCTAssertEqual(TripAlbumNaming.dayKey(late), BestDayKey(late, calendar: RawPairing.utcCalendar))

        // One per Day splits exactly at the camera's midnight, the same place those days split.
        let plan = TripAlbumPlanner.plan([photo("a", late), photo("b", early)], mode: .day, locale: en)
        XCTAssertEqual(plan.proposals.map(\.title), ["20 Dec 2026", "21 Dec 2026"])
        XCTAssertEqual(plan.proposals.map { TripAlbumNaming.dayKey($0.start).text },
                       [LearnTimeline.dayKey(late), LearnTimeline.dayKey(early)])
        // One per Trip keeps the evening and the morning together.
        let trip = TripAlbumPlanner.plan([photo("a", late), photo("b", early)], mode: .trip, locale: en)
        XCTAssertEqual(trip.proposals.map(\.title), ["20\u{2013}21 Dec 2026"])
    }

    func testDayNamesDoNotDependOnTheMachineTimeZone() {
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        NSTimeZone.default = TimeZone(identifier: "Pacific/Kiritimati")!   // UTC+14
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 5, 1, 23, 30), end: date(2026, 5, 1, 23, 30), locale: en), "1 May 2026")
        NSTimeZone.default = TimeZone(identifier: "Pacific/Pago_Pago")!    // UTC-11
        XCTAssertEqual(TripAlbumNaming.name(start: date(2026, 5, 1, 0, 30), end: date(2026, 5, 1, 0, 30), locale: en), "1 May 2026")
    }

    func testUnitsInPhotosWithTheirRAWCheckOpenAreCandidates() {
        let statuses: [String: ImportUnitStatus] = [
            "A.ORF+A.JPG": .rawCheckPending(assetIdentifier: "asset-a"),
            "B.ORF+B.JPG": .inPhotosRAWUnconfirmed(assetIdentifier: "asset-b"),
            "C.JPG": .delivering(assetIdentifier: "asset-c"),
            "D.JPG": .alreadyImported,
            "E.JPG": .done(assetIdentifier: "asset-a"),
        ]
        let candidates = TripAlbumCandidates.make(
            units: [["A.ORF", "A.JPG"], ["B.ORF", "B.JPG"], ["C.JPG"], ["D.JPG"], ["E.JPG"]],
            unitCaptureDates: [date(2026, 9, 1), date(2026, 9, 1), date(2026, 9, 1), date(2026, 9, 1)],
            status: { statuses[$0] ?? .pending }, item: { _ in nil })
        XCTAssertEqual(candidates.map(\.id), ["asset-a", "asset-b"], "in Photos only, each asset once")
        XCTAssertNil(candidates.last?.cameraName)
        XCTAssertTrue(TripAlbumCandidates.make(units: [], unitCaptureDates: nil, status: { _ in .pending }, item: { _ in nil }).isEmpty)
    }

    func testAStopPartWayKeepsWhatWasAddedForUndo() async throws {
        let writer = Writer()
        let proposals = [
            TripAlbumProposal(title: "1 Mar 2026", memberIDs: ["a"], start: date(2026, 3, 1), end: date(2026, 3, 1)),
            TripAlbumProposal(title: "9 Mar 2026", memberIDs: ["b"], start: date(2026, 3, 9), end: date(2026, 3, 9)),
        ]
        let ledger = LTAlbumAddLedger()
        var calls = 0
        do {
            _ = try await TripAlbumRunner.run(proposals, writer: writer, ledger: ledger,
                                              isCancelled: { calls += 1; return calls > 1 })
            XCTFail("expected a stop")
        } catch is CancellationError {}
        XCTAssertEqual(ledger.results.map(\.added), [1, 0])
        XCTAssertEqual(LTUndoWording.stopped(ledger.results, total: 2), "Stopped. 1 of 2 photos added to 1 Mar 2026.")
        let removed = try await LTAlbumAdder.undo(ledger.results, writer: writer)
        XCTAssertEqual(removed, 1)
        XCTAssertTrue(writer.albums.isEmpty, "both albums this run made are gone again")
    }

    func testEmptyPlanWritesNothing() async throws {
        let writer = Writer()
        let results = try await TripAlbumRunner.run([], writer: writer, ledger: LTAlbumAddLedger())
        XCTAssertTrue(results.isEmpty)
        XCTAssertTrue(writer.albums.isEmpty)
        XCTAssertEqual(TripAlbumWording.buttonTitle(TripAlbumPlan()), "Add 0 Photos to 0 Albums")
    }
}
