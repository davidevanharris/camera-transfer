import XCTest
@testable import WeatherFrog

/// Same words everywhere: the iPhone uses the web app's names for the Forecast cards.
final class IdeaSameWordsEverywhereTests: XCTestCase {
    /// The names in Settings match the web app's list (CARD_NAMES in web/js/forecast.js).
    func testCardNamesMatchTheWeb() {
        XCTAssertEqual(ForecastCards.title("animals"), "Meet today's animals")
        XCTAssertEqual(ForecastCards.title("activities"), "Your activities")
        XCTAssertEqual(ForecastCards.title("wear"), "What to wear")
        XCTAssertEqual(ForecastCards.title("rain"), "Next 2 hours")
        XCTAssertEqual(ForecastCards.title("hourly"), "Hourly")
        XCTAssertEqual(ForecastCards.title("daily"), "14 days")
        XCTAssertEqual(ForecastCards.title("details"), "Details")
    }

    func testOldNamesAreGone() {
        let names = ForecastCards.defaultOrder.map(ForecastCards.title)
        XCTAssertFalse(names.contains("Next good times"))
        XCTAssertFalse(names.contains("14-day forecast"))
    }

    /// The days card says how many days it really shows.
    func testDailyTitleUsesTheRealDayCount() {
        XCTAssertEqual(ForecastCards.dailyTitle(days: 14), "14 days")
        XCTAssertEqual(ForecastCards.dailyTitle(days: 14), ForecastCards.title("daily"))
        XCTAssertEqual(ForecastCards.dailyTitle(days: 7), "7 days")
        XCTAssertEqual(ForecastCards.dailyTitle(days: 1), "1 day")
        XCTAssertEqual(ForecastCards.dailyTitle(days: 0), "14 days")
    }
}
