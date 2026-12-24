import XCTest
@testable import CameraTransfer

/// "How many" on a Wildlife Log entry: stored in the notes file (tolerant decoding), stepped in the entry, and
/// written by Export Sightings. Also the export's field limits, accents and wording. Synthetic data only.
final class SightingsCountTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 5, day: 2, hour: hour, minute: minute))!
    }

    private func entry(_ id: String, _ when: Date, _ kind: WildlifeKind = .bird) -> WildlifeEntry {
        WildlifeEntry(bursts: [WildlifeBurst(id: id, date: when, frames: 4, kept: 0, kind: kind, bestFrame: "P|\(id)")], kind: kind)
    }

    private func decode(_ json: String) throws -> [String: WildlifeNote] {
        try JSONDecoder().decode([String: WildlifeNote].self, from: Data(json.utf8))
    }

    // MARK: Stored count

    func testOlderNotesWithoutACountStillLoad() throws {
        let notes = try decode(#"{"a":{"kind":"bird","notAnimal":false,"notes":"by the pond","species":"Mallard"},"b":{"notAnimal":true,"notes":""}}"#)
        XCTAssertEqual(notes["a"], WildlifeNote(kind: .bird, notes: "by the pond", species: "Mallard"))
        XCTAssertNil(notes["a"]?.count)
        XCTAssertEqual(notes["b"]?.notAnimal, true)
    }

    func testAnUnreadableFieldDoesNotLoseTheOtherNotes() throws {
        let notes = try decode(#"{"a":{"kind":"dragon","count":"lots","notes":"kept"},"b":{"count":7},"c":{"count":-3},"d":{"count":5000000},"e":{}}"#)
        XCTAssertEqual(notes.count, 5)
        XCTAssertNil(notes["a"]?.kind)
        XCTAssertNil(notes["a"]?.count)
        XCTAssertEqual(notes["a"]?.notes, "kept")
        XCTAssertEqual(notes["b"]?.count, 7)
        XCTAssertNil(notes["c"]?.count)
        XCTAssertEqual(notes["d"]?.count, WildlifeCount.maximum)
        XCTAssertEqual(notes["e"], WildlifeNote())
    }

    func testCountRoundTripsThroughTheStore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WildlifeLogStore(directory: folder)
        store.set(WildlifeNote(species: "Mallard", count: 12), for: "a")
        store.set(WildlifeNote(kind: .bird), for: "b")
        XCTAssertEqual(store.all()["a"]?.count, 12)
        XCTAssertNil(store.all()["b"]?.count)
    }

    // MARK: Stepper

    func testStepsGrowWithTheCountAndComeBackTheSameWay() {
        XCTAssertEqual(WildlifeCount.increased(nil), 1)
        XCTAssertEqual(WildlifeCount.increased(19), 20)
        XCTAssertEqual(WildlifeCount.increased(20), 25)
        XCTAssertEqual(WildlifeCount.increased(95), 100)
        XCTAssertEqual(WildlifeCount.increased(100), 110)
        XCTAssertEqual(WildlifeCount.increased(1000), 1100)
        XCTAssertEqual(WildlifeCount.increased(WildlifeCount.maximum), WildlifeCount.maximum)
        for value in [1, 5, 19, 20, 25, 95, 100, 110, 990, 1000, 1100] {
            XCTAssertEqual(WildlifeCount.decreased(WildlifeCount.increased(value)), value, "from \(value)")
        }
        XCTAssertNil(WildlifeCount.decreased(1))
        XCTAssertNil(WildlifeCount.decreased(nil))
    }

    func testLabels() {
        XCTAssertEqual(WildlifeCount.label(nil), "Not counted")
        XCTAssertEqual(WildlifeCount.label(0), "Not counted")
        XCTAssertEqual(WildlifeCount.label(3), "3")
    }

    // MARK: Export

    func testTheEntrysOwnCountGoesIntoBothFiles() {
        let entries = [entry("a", date(7, 0)), entry("b", date(9, 0)), entry("c", date(10, 0))]
        let notes = ["a": WildlifeNote(species: "Mallard (Anas platyrhynchos)", count: 6),
                     "b": WildlifeNote(species: "Mallard (Anas platyrhynchos)", count: 9),
                     "c": WildlifeNote(species: "Common coot (Fulica atra)")]
        let rows = SightingsExport.rows(entries, notes: notes, format: .eBird, includeLocation: false, calendar: calendar)
        XCTAssertEqual(rows.map(\.count), [9, nil])
        let eBird = SightingsExport.csv(rows, options: .init(format: .eBird), calendar: calendar).components(separatedBy: "\r\n")
        XCTAssertTrue(eBird[0].hasPrefix("Mallard,Anas,platyrhynchos,9,"))
        XCTAssertTrue(eBird[1].hasPrefix("Common coot,Fulica,atra,X,"))
        let iNat = SightingsExport.csv(rows, options: .init(format: .iNaturalist), calendar: calendar).components(separatedBy: "\r\n")
        XCTAssertEqual(iNat[1], "Anas platyrhynchos,2026-05-02 07:00,Mallard. Photographed 07:00 to 09:00 (120 min). Count: 9.,,,,,")
    }

    func testAGivenCountOverridesTheEntrysOwn() {
        let rows = SightingsExport.rows([entry("a", date(7, 0))], notes: ["a": WildlifeNote(species: "Mallard", count: 6)],
                                        format: .eBird, includeLocation: false, counts: ["a": 2], calendar: calendar)
        XCTAssertEqual(rows.first?.count, 2)
    }

    func testEBirdFieldLimitsAreKept() {
        let long = String(repeating: "a", count: 300)
        let rows = SightingsExport.rows([entry("a", date(7, 0))], notes: ["a": WildlifeNote(notes: String(repeating: "n", count: 5000), species: "Mallard")],
                                        format: .eBird, includeLocation: false, calendar: calendar)
        let cells = SightingsExport.eBirdCells(rows[0], locationName: long, includeLocation: false, calendar: calendar)
        XCTAssertEqual(cells.count, SightingsExport.eBirdColumns.count)
        XCTAssertEqual(cells[4].count, 4000)
        XCTAssertEqual(cells[5].count, 254)
    }

    func testDecomposedAccentsBecomeOneLatin1Letter() {
        XCTAssertEqual(SightingsExport.data("Re\u{0301}union", format: .iNaturalist), Data([0x52, 0xE9, 0x75, 0x6E, 0x69, 0x6F, 0x6E]))
        XCTAssertEqual(SightingsExport.data("Re\u{0301}", format: .eBird), Data("R\u{00E9}".utf8))
    }

    func testTheSheetSaysWhenNamesHaveNoScientificPart() {
        let tally = SightingsExport.Tally(rows: 3, otherKinds: 0, unnamed: 0, located: 0, ownWords: 2)
        XCTAssertEqual(SightingsExportWording.summary(tally, format: .iNaturalist),
                       "3 rows in the file. 2 names have no scientific name. iNaturalist turns down the whole file if a name matches no single species there.")
        XCTAssertEqual(SightingsExportWording.summary(tally, format: .eBird), "3 rows in the file.")
        let birdsOnly = SightingsExport.Tally(rows: 1, otherKinds: 1, unnamed: 2, located: 0)
        XCTAssertEqual(SightingsExportWording.summary(birdsOnly, format: .eBird),
                       "1 row in the file. 1 entry left out: eBird takes birds only. 2 entries have no species named by you.")
    }
}
