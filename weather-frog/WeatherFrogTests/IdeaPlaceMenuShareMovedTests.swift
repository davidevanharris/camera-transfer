import XCTest
@testable import WeatherFrog

/// One-tap place switch (the menu under the place name on Forecast) and Share moved to Settings.
/// iPhone only: the web app has neither.
final class IdeaPlaceMenuShareMovedTests: XCTestCase {
    private let here = Place(id: Place.currentLocationID, name: "Portland", region: "Oregon, United States",
                             latitude: 45.5, longitude: -122.7, isCurrentLocation: true)
    private let maine = Place(id: "p-maine", name: "Portland", region: "Maine, United States", latitude: 43.7, longitude: -70.3)
    private let lima = Place(id: "p-lima", name: "Lima", region: "Peru", latitude: -12.0, longitude: -77.0)
    private let nowhere = Place(id: "p-none", name: "Springfield", region: "", latitude: 0, longitude: 0)

    func testRowsKeepTheSavedOrderAndCheckTheChosenPlace() {
        let rows = PlaceMenu.rows(places: [lima, maine], selectedID: "p-maine")
        XCTAssertEqual(rows.map(\.id), ["p-lima", "p-maine"])
        XCTAssertEqual(rows.map(\.title), ["Lima", "Portland"])
        XCTAssertEqual(rows.map(\.isSelected), [false, true])
    }

    func testExactlyOneCheckMarkWhenThereArePlaces() {
        for chosen in [nil, "p-lima", "p-maine", "gone"] as [String?] {
            let rows = PlaceMenu.rows(places: [lima, maine, here], selectedID: chosen)
            XCTAssertEqual(rows.filter(\.isSelected).count, 1, "chosen: \(chosen ?? "nil")")
        }
    }

    func testFirstPlaceIsCheckedWhenNothingIsChosenOrTheChoiceIsGone() {
        // The same rule as AppModel.selectedPlace.
        XCTAssertEqual(PlaceMenu.rows(places: [lima, maine], selectedID: nil).map(\.isSelected), [true, false])
        XCTAssertEqual(PlaceMenu.rows(places: [lima, maine], selectedID: "gone").map(\.isSelected), [true, false])
    }

    func testNoPlacesGivesNoRows() {
        XCTAssertTrue(PlaceMenu.rows(places: [], selectedID: nil).isEmpty)
        XCTAssertNil(PlaceMenu.choice("p-lima", places: [], selectedID: nil))
    }

    func testPlacesWithTheSameNameShowWhereTheyAre() {
        let rows = PlaceMenu.rows(places: [here, maine, lima, nowhere], selectedID: here.id)
        XCTAssertEqual(rows.map(\.title), ["Portland, my location", "Portland, Maine, United States", "Lima", "Springfield"])
        XCTAssertEqual(rows.map(\.isCurrentLocation), [true, false, false, false])
    }

    func testSameNameWithNoRegionKeepsJustTheName() {
        let twin = Place(id: "p-none-2", name: "Springfield", region: "Illinois, United States", latitude: 1, longitude: 1)
        XCTAssertEqual(PlaceMenu.rows(places: [nowhere, twin], selectedID: nil).map(\.title),
                       ["Springfield", "Springfield, Illinois, United States"])
    }

    func testChoosingAnotherPlaceGivesThatPlace() {
        XCTAssertEqual(PlaceMenu.choice("p-lima", places: [maine, lima], selectedID: "p-maine"), lima)
    }

    func testChoosingThePlaceOnScreenDoesNothing() {
        XCTAssertNil(PlaceMenu.choice("p-maine", places: [maine, lima], selectedID: "p-maine"))
        XCTAssertNil(PlaceMenu.choice("p-maine", places: [maine, lima], selectedID: nil), "the first place is on screen")
        XCTAssertNil(PlaceMenu.choice("not-a-place", places: [maine, lima], selectedID: "p-maine"))
    }

    func testVoiceOverLabel() {
        XCTAssertEqual(PlaceMenu.label(for: here), "Portland, your location")
        XCTAssertEqual(PlaceMenu.label(for: lima), "Lima")
    }

    func testMenuWords() {
        XCTAssertEqual(PlaceMenu.addOrChange, "Add or change places…")
        XCTAssertEqual(PlaceMenu.hint, "Shows your places. Pick one to see its weather.")
    }

    func testShareTextIsTheSameSentenceAsBefore() {
        XCTAssertEqual(ForecastShare.text(placeName: "Lima", temperature: "61°", condition: "Cloudy", line: "A cloudy day."),
                       "Lima: 61°, cloudy. A cloudy day. (Weather Frog)")
    }

    func testShareTextKeepsTheRealMinusSign() {
        let text = ForecastShare.text(placeName: "Nome", temperature: Fmt.temp(-4.4), condition: "Snow", line: "Snow today.")
        XCTAssertEqual(text, "Nome: \u{2212}4°, snow. Snow today. (Weather Frog)")
    }

    func testShareWordsForGrownUps() {
        XCTAssertEqual(ForecastShare.rowTitle, "Share today's forecast")
        XCTAssertEqual(ForecastShare.gateAction, "Share")
        XCTAssertTrue(ForecastShare.gateExplanation.contains("grown-up"))
        XCTAssertTrue(ForecastShare.footer.contains("grown-up"))
        XCTAssertFalse(ForecastShare.footerNoForecast.isEmpty)
    }
}
