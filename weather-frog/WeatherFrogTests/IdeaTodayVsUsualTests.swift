import XCTest
@testable import WeatherFrog

/// Today versus the usual: today's high beside the average of the last ten years for this week.
/// The same words and sums as the web app (web/js/today-vs-usual.js).
final class IdeaTodayVsUsualTests: XCTestCase {
    private func story(_ today: Double?, _ usualC: Double?, _ units: Units) -> TodayVsUsual.Story? {
        TodayVsUsual.story(todayHigh: today, usualHighC: usualC, units: units)
    }

    /// One answer as Open-Meteo sends it: `days` days, all with the same high and low.
    private func answer(high: Double, low: Double, days: Int = 15) -> Data {
        let highs = Array(repeating: String(high), count: days).joined(separator: ",")
        let lows = Array(repeating: String(low), count: days).joined(separator: ",")
        return Data("{\"daily\":{\"temperature_2m_max\":[\(highs)],\"temperature_2m_min\":[\(lows)]}}".utf8)
    }

    func testWarmerCoolerAndAboutTheSame() {
        let warm = story(14, 9, .metric)
        XCTAssertEqual(warm?.kind, .warmer)
        XCTAssertEqual(warm?.lines ?? [], ["Today's high is 14°.", "The usual for this week is about 9°.", "Warmer than usual."])
        XCTAssertEqual(warm?.text, "Today's high is 14°. The usual for this week is about 9°. Warmer than usual.")
        XCTAssertEqual(warm?.barLabel, "Today 14°. Usual about 9°.")
        XCTAssertEqual(story(4, 9, .metric)?.lines.last, "Cooler than usual.")
        XCTAssertEqual(story(11, 9, .metric)?.lines ?? [],
                       ["Today's high is 11°.", "The usual for this week is about 9°.", "About the same as usual."])
        XCTAssertEqual(TodayVsUsual.note, "Usual means the average of the last 10 years.")
        XCTAssertEqual(TodayVsUsual.source, "Past weather: Open-Meteo.")
    }

    func testAboutThreeDegreesCelsiusOrFiveFahrenheit() {
        XCTAssertEqual(TodayVsUsual.threshold(.metric), 3)
        XCTAssertEqual(TodayVsUsual.threshold(.imperial), 5)
        for high in [7.0, 9.0, 11.0] { XCTAssertEqual(story(high, 9, .metric)?.kind, .same, "\(high)") }
        XCTAssertEqual(story(12, 9, .metric)?.kind, .warmer)
        XCTAssertEqual(story(6, 9, .metric)?.kind, .cooler)
        // 9 °C is 48 °F.
        let warm = story(61, 9, .imperial)
        XCTAssertEqual(warm?.usual, 48)
        XCTAssertEqual(warm?.text, "Today's high is 61°. The usual for this week is about 48°. Warmer than usual.")
        for high in [44.0, 52.0] { XCTAssertEqual(story(high, 9, .imperial)?.kind, .same, "\(high)") }
        XCTAssertEqual(story(53, 9, .imperial)?.kind, .warmer)
        XCTAssertEqual(story(43, 9, .imperial)?.kind, .cooler)
    }

    /// The whole numbers on screen decide, so the words always agree with them.
    func testTheNumbersShownDecide() {
        XCTAssertEqual(story(11.6, 9.4, .metric)?.kind, .warmer)   // shown as 12 and 9
        XCTAssertEqual(story(11.4, 8.6, .metric)?.kind, .same)     // shown as 11 and 9
        XCTAssertEqual([2.5, -2.5, -0.4, 3.49, -3.6].map(TodayVsUsual.whole), [3, -2, 0, 3, -4])
        XCTAssertEqual(story(-8, -2, .metric)?.text,
                       "Today's high is \u{2212}8°. The usual for this week is about \u{2212}2°. Cooler than usual.")
    }

    func testNothingToSayWithoutBothNumbers() {
        XCTAssertNil(story(nil, 9, .metric))
        XCTAssertNil(story(14, nil, .metric))
        XCTAssertNil(story(Double.nan, 9, .metric))
        XCTAssertNil(story(14, Double.infinity, .metric))
    }

    /// Always "about", short sentences, and never a word about the climate, records or health.
    func testCalmWordsOnly() {
        let stories = [story(14, 9, .metric), story(4, 9, .metric), story(10, 9, .metric), story(90, 20, .imperial)].compactMap { $0 }
        XCTAssertEqual(stories.count, 4)
        for told in stories {
            XCTAssertTrue(told.text.lowercased().contains("about"))
            for line in told.lines + [TodayVsUsual.note, TodayVsUsual.source] {
                XCTAssertTrue((10...60).contains(line.count), line)
                XCTAssertTrue(line.hasSuffix("."), line)
                for word in ["climate", "warming", "record", "danger", "safe", "health", "normal"] {
                    XCTAssertFalse(line.lowercased().contains(word), line)
                }
            }
        }
    }

    func testTheTenWindows() {
        let portland = TimeZone(secondsFromGMT: -28_800)!
        /// Local midnight in Portland on 15 December 2026.
        let today = Date(timeIntervalSince1970: 1_797_321_600)
        let windows = TodayVsUsual.windows(for: today, in: portland)
        XCTAssertEqual(windows.map(\.year), Array((2016...2025).reversed()))
        XCTAssertEqual(windows.first, TodayVsUsual.Window(year: 2025, start: "2025-12-08", end: "2025-12-22"))
        XCTAssertEqual(windows.last, TodayVsUsual.Window(year: 2016, start: "2016-12-08", end: "2016-12-22"))
        // Late evening in Portland is already the next day in UTC: the window still follows the place's date.
        XCTAssertEqual(TodayVsUsual.windows(for: today.addingTimeInterval(23 * 3600), in: portland).first?.start, "2025-12-08")
        // New Year: the window crosses into the next year.
        let utc = TimeZone(secondsFromGMT: 0)!
        let secondOfJanuary = Date(timeIntervalSince1970: 1_798_848_000)   // 2 January 2027, 00:00 UTC
        XCTAssertEqual(TodayVsUsual.windows(for: secondOfJanuary, in: utc).first,
                       TodayVsUsual.Window(year: 2026, start: "2025-12-26", end: "2026-01-09"))
        // 29 February: the years without one use 1 March.
        let leapDay = Date(timeIntervalSince1970: 1_835_395_200)           // 29 February 2028, 00:00 UTC
        XCTAssertEqual(Array(TodayVsUsual.windows(for: leapDay, in: utc).prefix(2)),
                       [TodayVsUsual.Window(year: 2027, start: "2027-02-22", end: "2027-03-08"),
                        TodayVsUsual.Window(year: 2026, start: "2026-02-22", end: "2026-03-08")])
    }

    func testTheAverageNeedsAllTenYears() {
        let ten = (0..<10).map { answer(high: 5 + Double($0), low: Double($0)) }
        XCTAssertEqual(TodayVsUsual.usual(from: ten), TodayVsUsual.Usual(high: 9.5, low: 4.5))
        XCTAssertNil(TodayVsUsual.usual(from: Array(ten.dropFirst())))
        XCTAssertNil(TodayVsUsual.usual(from: []))
        // A year with only 7 days of numbers does not count, so there is no usual.
        var short = ten
        short[0] = answer(high: 5, low: 0, days: 7)
        XCTAssertNil(TodayVsUsual.usual(from: short))
        // An answer that is not what was asked for.
        var broken = ten
        broken[3] = Data("{\"error\":true}".utf8)
        XCTAssertNil(TodayVsUsual.usual(from: broken))
        // 8 days of highs are enough, with gaps; the lows may be missing.
        var holes = ten
        holes[0] = Data("{\"daily\":{\"temperature_2m_max\":[1,null,1,1,null,1,1,1,1,1],\"temperature_2m_min\":[null]}}".utf8)
        XCTAssertEqual(TodayVsUsual.usual(from: holes), TodayVsUsual.Usual(high: 9.1, low: nil))
    }

    func testTheBars() {
        XCTAssertEqual(TodayVsUsual.bar(today: 9, usual: 9, units: .metric), TodayVsUsual.Bar(today: 0.5, usual: 0.5))
        XCTAssertEqual(TodayVsUsual.bar(today: 14, usual: 9, units: .metric), TodayVsUsual.Bar(today: 0.625, usual: 0.375))
        XCTAssertEqual(TodayVsUsual.bar(today: 59, usual: 50, units: .imperial), TodayVsUsual.Bar(today: 0.625, usual: 0.375))
        // Never off the track, never too short to see.
        XCTAssertEqual(TodayVsUsual.bar(today: 40, usual: -20, units: .metric), TodayVsUsual.Bar(today: 1, usual: 0.08))
    }

    func testASavedUsualIsUsedForSevenDays() {
        let now = Date(timeIntervalSince1970: 1_797_373_200)
        func saved(_ age: TimeInterval) -> TodayVsUsual.Saved {
            TodayVsUsual.Saved(at: now.addingTimeInterval(-age), usual: TodayVsUsual.Usual(high: 9, low: 3))
        }
        XCTAssertEqual(TodayVsUsual.timeToLive, 7 * 86_400)
        XCTAssertTrue(TodayVsUsual.isFresh(saved(0), now: now))
        XCTAssertTrue(TodayVsUsual.isFresh(saved(7 * 86_400 - 1), now: now))
        XCTAssertFalse(TodayVsUsual.isFresh(saved(7 * 86_400), now: now))
        XCTAssertFalse(TodayVsUsual.isFresh(saved(-60), now: now))   // from the future: the clock was changed
        XCTAssertFalse(TodayVsUsual.isFresh(nil, now: now))
    }

    /// The saved copy is named from where the place is, so "my location" in a new town never shows the old town's usual.
    func testTheSavedCopyBelongsToTheSpot() {
        let here = Place(id: Place.currentLocationID, name: "My location", region: "", latitude: 45.5152, longitude: -122.6784, isCurrentLocation: true)
        var moved = here
        moved.latitude = 38.7167
        moved.longitude = -9.1333
        XCTAssertEqual(TodayVsUsual.spot(here), "45.52_-122.68")
        XCTAssertNotEqual(TodayVsUsual.spot(here), TodayVsUsual.spot(moved))
    }
}
