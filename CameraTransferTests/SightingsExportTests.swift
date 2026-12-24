import XCTest
@testable import CameraTransfer

/// Export Sightings: confirmed species from the Wildlife Log as eBird Record Format or iNaturalist CSV, compared
/// as exact text. Synthetic data only.
final class SightingsExportTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    private func burst(_ id: String, _ date: Date, _ kind: WildlifeKind) -> WildlifeBurst {
        WildlifeBurst(id: id, date: date, frames: 8, kept: 1, kind: kind, bestFrame: "P|\(id)")
    }

    private func entry(_ kind: WildlifeKind, _ bursts: [(String, Date)]) -> WildlifeEntry {
        WildlifeEntry(bursts: bursts.map { burst($0.0, $0.1, kind) }, kind: kind)
    }

    /// A day and a half of the log: two heron entries (merged), a gull to genus only, a fox, an unnamed bird,
    /// a vulture with a non-ASCII name, a mallard named in the person's own words, and one marked not an animal.
    private func sample() -> (entries: [WildlifeEntry], notes: [String: WildlifeNote]) {
        let entries = [
            entry(.bird, [("e1a", date(14, 7, 42)), ("e1b", date(14, 8, 15))]),
            entry(.bird, [("e2", date(14, 9, 5))]),
            entry(.bird, [("e3", date(14, 10, 30))]),
            entry(.mammal, [("e4", date(14, 11, 0))]),
            entry(.bird, [("e5", date(14, 12, 0))]),
            entry(.bird, [("e6", date(15, 6, 5))]),
            entry(.bird, [("e7", date(15, 6, 30))]),
            entry(.bird, [("e8", date(15, 7, 0))])
        ]
        let notes: [String: WildlifeNote] = [
            "e1a": WildlifeNote(kind: .bird, notes: "Fishing, then flew \"north\"", species: "Great blue heron (Ardea herodias)"),
            "e2": WildlifeNote(species: "Great blue heron (Ardea herodias)"),
            "e3": WildlifeNote(species: "Gull (genus Larus)"),
            "e4": WildlifeNote(species: "Red fox (Vulpes vulpes)"),
            "e5": WildlifeNote(kind: .bird),
            "e6": WildlifeNote(notes: "\u{00DC}ber dem Tal", species: "R\u{00FC}ppell's vulture (Gyps rueppelli)"),
            "e7": WildlifeNote(species: "Mallard"),
            "e8": WildlifeNote(notAnimal: true, species: "Mallard")
        ]
        return (entries, notes)
    }

    private func export(_ format: SightingsFormat, includeLocation: Bool = false,
                        coordinates: [String: SightingCoordinate] = [:], locationName: String = "") -> String {
        let (entries, notes) = sample()
        let rows = SightingsExport.rows(entries, notes: notes, format: format, includeLocation: includeLocation,
                                        counts: ["e7": 4], coordinates: coordinates, calendar: calendar)
        return SightingsExport.csv(rows, options: .init(format: format, includeLocation: includeLocation, locationName: locationName),
                                   calendar: calendar)
    }

    // MARK: eBird

    func testEBirdRecordFormatIsExactWithNoHeaderRowBirdsOnlyAndXForMissingCounts() {
        let comment = "From photos in the Wildlife Log. Times are photo capture times."
        let expected = [
            "Great blue heron,Ardea,herodias,X,Fishing; then flew 'north',Wildlife Log,,,03/14/2026,07:42,,,Incidental,,83,N,,,\(comment)",
            ",Larus,sp.,X,,Wildlife Log,,,03/14/2026,10:30,,,Incidental,,1,N,,,\(comment)",
            "R\u{00FC}ppell's vulture,Gyps,rueppelli,X,\u{00DC}ber dem Tal,Wildlife Log,,,03/15/2026,06:05,,,Incidental,,1,N,,,\(comment)",
            "Mallard,,,4,,Wildlife Log,,,03/15/2026,06:30,,,Incidental,,1,N,,,\(comment)"
        ].joined(separator: "\r\n") + "\r\n"
        XCTAssertEqual(export(.eBird), expected)
    }

    func testEBirdRowsHaveTheTemplatesNineteenColumnsAndNoQuotationMarks() {
        let text = export(.eBird, locationName: "North \"marsh\", east side")
        XCTAssertFalse(text.contains("\""))
        for line in text.split(separator: "\r\n") {
            XCTAssertEqual(line.split(separator: ",", omittingEmptySubsequences: false).count, SightingsExport.eBirdColumns.count)
            XCTAssertTrue(line.contains(",North 'marsh'; east side,"))
        }
        XCTAssertEqual(SightingsExport.eBirdColumns.count, 19)
    }

    func testEBirdWithLocationAddsTheFirstPhotoLocationOnly() {
        let coordinates = ["e1b": SightingCoordinate(latitude: 51.50123456, longitude: -0.1234)!]
        let lines = export(.eBird, includeLocation: true, coordinates: coordinates).components(separatedBy: "\r\n")
        XCTAssertTrue(lines[0].hasPrefix("Great blue heron,Ardea,herodias,X,Fishing; then flew 'north',Wildlife Log,51.50123,-0.12340,03/14/2026,07:42,"))
        XCTAssertTrue(lines[1].hasPrefix(",Larus,sp.,X,,Wildlife Log,,,03/14/2026,"))
    }

    func testLocationIsLeftOutUnlessTheSwitchIsOn() {
        let coordinates = ["e1a": SightingCoordinate(latitude: 10.5, longitude: 20.25)!]
        XCTAssertEqual(export(.eBird, includeLocation: false, coordinates: coordinates), export(.eBird))
        XCTAssertFalse(export(.iNaturalist, includeLocation: false, coordinates: coordinates).contains("10.5"))
    }

    // MARK: iNaturalist

    func testINaturalistCSVIsExactWithHeaderRowQuotedCommasAndAllKinds() {
        let expected = [
            "Taxon name,Date observed,Description,Place name,Latitude / y coord / northing,Longitude / x coord / easting,Tags,Geoprivacy",
            "Ardea herodias,2026-03-14 07:42,\"Great blue heron. Photographed 07:42 to 09:05 (83 min). Fishing, then flew 'north'\",,,,,",
            "Larus,2026-03-14 10:30,Gull. Photographed at 10:30.,,,,,",
            "Vulpes vulpes,2026-03-14 11:00,Red fox. Photographed at 11:00.,,,,,",
            "Gyps rueppelli,2026-03-15 06:05,R\u{00FC}ppell's vulture. Photographed at 06:05. \u{00DC}ber dem Tal,,,,,",
            "Mallard,2026-03-15 06:30,Photographed at 06:30. Count: 4.,,,,,"
        ].joined(separator: "\r\n") + "\r\n"
        XCTAssertEqual(export(.iNaturalist), expected)
    }

    func testINaturalistWithLocation() {
        let coordinates = ["e4": SightingCoordinate(latitude: -33.86785, longitude: 151.20732)!]
        let lines = export(.iNaturalist, includeLocation: true, coordinates: coordinates).components(separatedBy: "\r\n")
        XCTAssertEqual(lines[3], "Vulpes vulpes,2026-03-14 11:00,Red fox. Photographed at 11:00.,,-33.86785,151.20732,,")
    }

    func testINaturalistFileIsLatin1AndEBirdIsUTF8() {
        let text = export(.iNaturalist)
        let latin = SightingsExport.data(text, format: .iNaturalist)
        XCTAssertTrue(latin.contains(0xFC))
        XCTAssertTrue(latin.contains(0xDC))
        XCTAssertFalse(latin.contains(0xC3))
        XCTAssertEqual(String(data: latin, encoding: .isoLatin1), text)
        XCTAssertEqual(SightingsExport.data(text, format: .eBird), Data(text.utf8))
        // Letters outside Latin-1 become plain letters.
        XCTAssertEqual(SightingsExport.data("Bal\u{0151}", format: .iNaturalist), Data("Balo".utf8))
    }

    // MARK: Cells, names, rows

    func testCellsNeverStartAsAFormulaAndNumbersStay() {
        XCTAssertEqual(SightingsExport.cell("=SUM(A1)", for: .eBird), "'=SUM(A1)")
        XCTAssertEqual(SightingsExport.cell("-0.12340", for: .iNaturalist), "-0.12340")
        XCTAssertEqual(SightingsExport.cell("two\nlines", for: .iNaturalist), "two lines")
        XCTAssertEqual(SightingsExport.cell("a, \"b\"", for: .iNaturalist), "\"a, 'b'\"")
        XCTAssertEqual(SightingsExport.cell("a, \"b\"", for: .eBird), "a; 'b'")
    }

    func testNamesAreSplitIntoCommonGenusAndEpithet() {
        let heron = SightingName.parse(" Great blue heron (Ardea herodias) ")
        XCTAssertEqual(heron, SightingName(common: "Great blue heron", genus: "Ardea", epithet: "herodias"))
        XCTAssertEqual(SightingName.parse("Gull (genus Larus)"), SightingName(common: "Gull", genus: "Larus", epithet: nil))
        XCTAssertEqual(SightingName.parse("Genus Larus"), SightingName(common: "", genus: "Larus", epithet: nil))
        XCTAssertEqual(SightingName.parse("Larus sp."), SightingName(common: "", genus: "Larus", epithet: nil))
        XCTAssertEqual(SightingName.parse("Heron (Ardea herodias wardi)").scientific, "Ardea herodias wardi")
        // Own words, including brackets that are not a scientific name, are kept whole.
        XCTAssertEqual(SightingName.parse("Heron (the big one)"), SightingName(common: "Heron (the big one)", genus: nil, epithet: nil))
        XCTAssertEqual(SightingName.parse("Mallard").common, "Mallard")
        XCTAssertTrue(SightingName.parse("Gull (genus Larus)").isGenusOnly)
        XCTAssertFalse(heron.isGenusOnly)
    }

    func testOnlyConfirmedSpeciesAreExportedAndTheTallySaysWhatWasLeftOut() {
        let (entries, notes) = sample()
        let eBird = SightingsExport.rows(entries, notes: notes, format: .eBird, includeLocation: false, calendar: calendar)
        XCTAssertEqual(eBird.map(\.name.key), ["ardea herodias", "larus", "gyps rueppelli", "mallard"])
        let tally = SightingsExport.tally(entries, notes: notes, rows: eBird, format: .eBird)
        // e1a and e2 make one row; the fox is not a bird; e5 has no species named; e8 is not an animal.
        // "Mallard" has no scientific part.
        XCTAssertEqual(tally, SightingsExport.Tally(rows: 4, otherKinds: 1, unnamed: 1, located: 0, ownWords: 1))
        let iNat = SightingsExport.rows(entries, notes: notes, format: .iNaturalist, includeLocation: false, calendar: calendar)
        XCTAssertEqual(SightingsExport.tally(entries, notes: notes, rows: iNat, format: .iNaturalist).otherKinds, 0)
    }

    func testTheLargestCountOfADayWinsAndCountsAreNotAdded() {
        let entries = [entry(.bird, [("a", date(14, 7, 0))]), entry(.bird, [("b", date(14, 9, 0))])]
        let notes = ["a": WildlifeNote(species: "Mallard"), "b": WildlifeNote(species: "mallard")]
        let rows = SightingsExport.rows(entries, notes: notes, format: .eBird, includeLocation: false,
                                        counts: ["a": 3, "b": 5], calendar: calendar)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].count, 5)
        XCTAssertEqual(rows[0].durationMinutes, 120)
    }

    func testFileNamesAndBrokenLocations() {
        let (entries, notes) = sample()
        let rows = SightingsExport.rows(entries, notes: notes, format: .eBird, includeLocation: false, calendar: calendar)
        XCTAssertEqual(SightingsExport.fileName(rows, format: .eBird, calendar: calendar), "Sightings-eBird-2026-03-14-to-2026-03-15.csv")
        XCTAssertEqual(SightingsExport.fileName(Array(rows.prefix(1)), format: .iNaturalist, calendar: calendar),
                       "Sightings-iNaturalist-2026-03-14.csv")
        XCTAssertNil(SightingCoordinate(latitude: 0, longitude: 0))
        XCTAssertNil(SightingCoordinate(latitude: 95, longitude: 10))
        XCTAssertEqual(SightingsExport.csv([], options: .init(format: .eBird), calendar: calendar), "")
    }
}
