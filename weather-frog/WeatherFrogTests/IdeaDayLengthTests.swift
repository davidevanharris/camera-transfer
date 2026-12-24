import XCTest
@testable import WeatherFrog

/// Day length and seasons (the "Daylight today" card), and trying again by itself when the internet comes back.
/// The sentences are the same as the web app's (web/js/day-length.js, web/tests/test_idea_day_length.py).
final class IdeaDayLengthTests: XCTestCase {
    private let december = Date(timeIntervalSince1970: 1_797_292_800)   // midnight UTC, 15 December 2026
    private let june = Date(timeIntervalSince1970: 1_781_481_600)       // midnight UTC, 15 June 2026
    private let utc = TimeZone(secondsFromGMT: 0)!

    /// A day whose sun rises `start` hours after midnight and stays up for `minutes`.
    private func day(_ date: Date, minutes: Double, start: Double = 6) -> DayPoint {
        let rise = date.addingTimeInterval(start * 3600)
        return DayPoint(date: date, condition: Condition(code: 0, isDay: true), high: 0, low: 0,
                        sunrise: rise, sunset: rise.addingTimeInterval(minutes * 60),
                        uvMax: 0, precipSum: 0, precipProbability: 0, windMax: 0)
    }

    /// A day with no sunrise or sunset, as the feed gives near the poles.
    private func noSun(_ date: Date) -> DayPoint {
        let zero = Date(timeIntervalSince1970: 0)
        return DayPoint(date: date, condition: Condition(code: 0, isDay: true), high: 0, low: 0,
                        sunrise: zero, sunset: zero, uvMax: 0, precipSum: 0, precipProbability: 0, windMax: 0)
    }

    private var yesterday: Date { december.addingTimeInterval(-86_400) }
    private var tomorrow: Date { december.addingTimeInterval(86_400) }

    func testLengthInWords() {
        XCTAssertEqual([0, 1, 40, 60, 61, 121, 522, 720].map { DayLength.lengthText(minutes: $0) },
                       ["0 minutes", "1 minute", "40 minutes", "1 hour", "1 hour 1 minute", "2 hours 1 minute",
                        "8 hours 42 minutes", "12 hours"])
    }

    func testDaysGettingLonger() throws {
        let story = try XCTUnwrap(DayLength.story(today: day(december, minutes: 522), yesterday: day(yesterday, minutes: 521),
                                                  tomorrow: day(tomorrow, minutes: 523), latitude: 45.5))
        XCTAssertEqual(story.kind, .longer)
        XCTAssertEqual(story.minutes, 522)
        XCTAssertEqual(story.diff, 1)
        XCTAssertEqual(story.lines, ["Today has 8 hours 42 minutes of daylight.", "That is 1 minute more than yesterday.",
                                     "The days are getting longer."])
        XCTAssertEqual(story.text, "Today has 8 hours 42 minutes of daylight. That is 1 minute more than yesterday. The days are getting longer.")
        XCTAssertEqual(story.why, "Why? The Earth is tilted. Each day, the north half leans a little more toward the sun.")
    }

    func testDaysGettingShorter() throws {
        let story = try XCTUnwrap(DayLength.story(today: day(december, minutes: 522), yesterday: day(yesterday, minutes: 525),
                                                  tomorrow: nil, latitude: 45.5))
        XCTAssertEqual(story.kind, .shorter)
        XCTAssertEqual(story.diff, -3)
        XCTAssertEqual(Array(story.lines.dropFirst()), ["That is 3 minutes less than yesterday.", "The days are getting shorter."])
        XCTAssertEqual(story.why, "Why? The Earth is tilted. Each day, the north half leans a little more away from the sun.")
    }

    func testSouthOfTheEquatorNamesTheSouthHalf() throws {
        let longer = try XCTUnwrap(DayLength.story(today: day(december, minutes: 522), yesterday: day(yesterday, minutes: 516),
                                                   tomorrow: nil, latitude: -33.9))
        XCTAssertEqual(longer.kind, .longer)
        XCTAssertEqual(longer.lines[1], "That is 6 minutes more than yesterday.")
        XCTAssertEqual(longer.why, "Why? The Earth is tilted. Each day, the south half leans a little more toward the sun.")
        let shorter = try XCTUnwrap(DayLength.story(today: day(december, minutes: 522), yesterday: day(yesterday, minutes: 528),
                                                    tomorrow: nil, latitude: -33.9))
        XCTAssertEqual(shorter.why, "Why? The Earth is tilted. Each day, the south half leans a little more away from the sun.")
    }

    func testAboutTheSameAsYesterday() throws {
        let story = try XCTUnwrap(DayLength.story(today: day(december, minutes: 522), yesterday: day(yesterday, minutes: 522),
                                                  tomorrow: day(tomorrow, minutes: 530), latitude: 45.5))
        XCTAssertEqual(story.kind, .same)
        XCTAssertEqual(Array(story.lines.dropFirst()), ["That is about the same as yesterday.", "The days are about the same length right now."])
        XCTAssertEqual(story.why, "Why? The Earth is tilted. As it travels around the sun, the days slowly grow and shrink.")
    }

    func testWithoutYesterdayNoComparisonIsMadeUp() throws {
        let story = try XCTUnwrap(DayLength.story(today: day(december, minutes: 522), yesterday: nil,
                                                  tomorrow: day(tomorrow, minutes: 525), latitude: 45.5))
        XCTAssertEqual(story.kind, .longer)
        XCTAssertNil(story.diff)
        XCTAssertEqual(story.lines, ["Today has 8 hours 42 minutes of daylight.", "The days are getting longer."])
        let alone = try XCTUnwrap(DayLength.story(today: day(december, minutes: 522), yesterday: nil, tomorrow: nil, latitude: 45.5))
        XCTAssertEqual(alone.kind, .same)
        XCTAssertEqual(alone.lines, ["Today has 8 hours 42 minutes of daylight."])
    }

    func testNearTheEquatorSaysAboutTheSame() throws {
        for latitude in [1.3, -6.2, 0, 9.9, -9.9] {
            let story = try XCTUnwrap(DayLength.story(today: day(december, minutes: 726), yesterday: day(yesterday, minutes: 725),
                                                      tomorrow: day(tomorrow, minutes: 727), latitude: latitude))
            XCTAssertEqual(story.kind, .equator)
            XCTAssertEqual(story.lines, ["Today has 12 hours 6 minutes of daylight.", "That is about the same as yesterday.",
                                         "Near the equator, the days stay about the same all year."])
            XCTAssertEqual(story.why, "Why? The Earth is tilted, but the middle of the Earth gets nearly the same sunlight all year.")
        }
        XCTAssertEqual(DayLength.story(today: day(december, minutes: 726), yesterday: day(yesterday, minutes: 720),
                                       tomorrow: nil, latitude: 10.5)?.kind, .longer)
    }

    func testPolarDayAndNight() throws {
        XCTAssertTrue(DayLength.sunIsNorth(on: june))
        XCTAssertFalse(DayLength.sunIsNorth(on: december))
        XCTAssertTrue(DayLength.sunIsNorth(on: december.addingTimeInterval(100 * 86_400)))
        let night = try XCTUnwrap(DayLength.story(today: noSun(december), yesterday: day(yesterday, minutes: 60), tomorrow: nil, latitude: 78.2))
        XCTAssertEqual(night.kind, .polarNight)
        XCTAssertEqual(night.minutes, 0)
        XCTAssertNil(night.diff)
        XCTAssertEqual(night.lines, ["The sun does not rise today.", "It stays dark, like one long night."])
        XCTAssertEqual(night.why, "Why? The Earth is tilted. Right now the north half leans away from the sun, so the far north stays in the dark.")
        let light = try XCTUnwrap(DayLength.story(today: noSun(june), yesterday: nil, tomorrow: nil, latitude: 78.2))
        XCTAssertEqual(light.kind, .polarDay)
        XCTAssertEqual(light.minutes, 1440)
        XCTAssertEqual(light.lines, ["The sun does not set today.", "It stays light all day and all night."])
        XCTAssertEqual(light.why, "Why? The Earth is tilted. Right now the north half leans toward the sun, so the far north stays in sunlight.")
        // The far south has its long day in December.
        XCTAssertEqual(DayLength.story(today: noSun(december), yesterday: nil, tomorrow: nil, latitude: -77.8)?.kind, .polarDay)
        XCTAssertEqual(DayLength.story(today: noSun(june), yesterday: nil, tomorrow: nil, latitude: -77.8)?.why,
                       "Why? The Earth is tilted. Right now the south half leans away from the sun, so the far south stays in the dark.")
        // Away from the poles a day with no sun times is missing data: say nothing.
        XCTAssertNil(DayLength.story(today: noSun(december), yesterday: nil, tomorrow: nil, latitude: 59.9))
        XCTAssertNil(DayLength.story(today: nil, yesterday: nil, tomorrow: nil, latitude: 45))
    }

    func testDayAndNightBar() {
        let today = day(december, minutes: 720)   // 6 AM to 6 PM
        let bar = DayLength.bar(today: today, zone: utc, kind: .same)
        XCTAssertEqual(bar.left, 0.25, accuracy: 1e-9)
        XCTAssertEqual(bar.width, 0.5, accuracy: 1e-9)
        let west = DayLength.bar(today: today, zone: TimeZone(secondsFromGMT: -7200)!, kind: .same)
        XCTAssertEqual(west.left, 1.0 / 6, accuracy: 1e-9)
        // A sunset after midnight never runs off the end of the bar.
        let late = DayLength.bar(today: day(december, minutes: 23 * 60, start: 2), zone: utc, kind: .longer)
        XCTAssertEqual(late.left + late.width, 1, accuracy: 1e-9)
        XCTAssertTrue(DayLength.bar(today: noSun(june), zone: utc, kind: .polarDay) == (0, 1))
        XCTAssertTrue(DayLength.bar(today: noSun(december), zone: utc, kind: .polarNight) == (0, 0))
        XCTAssertEqual(DayLength.barLabel(today: noSun(june), zone: utc, kind: .polarDay), "Light all day.")
        XCTAssertEqual(DayLength.barLabel(today: noSun(december), zone: utc, kind: .polarNight), "Dark all day.")
        let label = DayLength.barLabel(today: today, zone: utc, kind: .same)
        XCTAssertTrue(label.hasPrefix("Light from ") && label.hasSuffix(". Dark the rest of the day."), label)
    }

    func testStoryForAForecastUsesYesterdayAndTomorrow() throws {
        let now = december.addingTimeInterval(12 * 3600)
        let current = CurrentWeather(time: now, temperature: 50, feelsLike: 50, humidity: 50, precipitation: 0,
                                     condition: Condition(code: 0, isDay: true), cloudCover: 0, pressureHPa: 1015,
                                     windSpeed: 5, windDirection: 270, windGusts: 5)
        var weather = Weather(current: current, minutely: [], hourly: [],
                              daily: [day(december, minutes: 522), day(tomorrow, minutes: 520)],
                              timeZone: utc, air: nil, alerts: [], fetchedAt: now)
        // No yesterday: tomorrow tells which way the days are going.
        XCTAssertEqual(DayLength.story(for: weather, latitude: 45.5)?.lines,
                       ["Today has 8 hours 42 minutes of daylight.", "The days are getting shorter."])
        weather.yesterday = day(yesterday, minutes: 524)
        XCTAssertEqual(DayLength.story(for: weather, latitude: 45.5)?.lines,
                       ["Today has 8 hours 42 minutes of daylight.", "That is 2 minutes less than yesterday.", "The days are getting shorter."])
        weather.daily = []
        XCTAssertNil(DayLength.story(for: weather, latitude: 45.5))
    }

    // MARK: Trying again when the internet comes back

    func testAtMostOneTryEveryThirtySeconds() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(AutoRetry.gap, 30)
        XCTAssertTrue(AutoRetry.mayRetry(now: t, last: nil))
        XCTAssertFalse(AutoRetry.mayRetry(now: t, last: t))
        XCTAssertFalse(AutoRetry.mayRetry(now: t.addingTimeInterval(29.9), last: t))
        XCTAssertTrue(AutoRetry.mayRetry(now: t.addingTimeInterval(30), last: t))
        // A clock that was set back must not block trying for ever.
        XCTAssertTrue(AutoRetry.mayRetry(now: t.addingTimeInterval(-5), last: t))
    }

    func testOnlyComingBackCounts() {
        XCTAssertFalse(AutoRetry.cameBack(was: nil, now: true))     // the first report when the app opens
        XCTAssertFalse(AutoRetry.cameBack(was: true, now: true))
        XCTAssertFalse(AutoRetry.cameBack(was: true, now: false))
        XCTAssertFalse(AutoRetry.cameBack(was: false, now: false))
        XCTAssertTrue(AutoRetry.cameBack(was: false, now: true))
    }

    func testAConnectionThatComesAndGoesDoesNotCauseAStorm() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        var gate = AutoRetry.Gate()
        XCTAssertFalse(gate.shouldTry(online: true, now: t))                       // app opens with internet
        XCTAssertFalse(gate.shouldTry(online: false, now: t.addingTimeInterval(1)))
        XCTAssertTrue(gate.shouldTry(online: true, now: t.addingTimeInterval(2)))  // back: one try
        var tries = 0
        for i in 0..<20 {                                                          // flickers for the next 20 seconds
            if gate.shouldTry(online: i % 2 == 1, now: t.addingTimeInterval(3 + Double(i))) { tries += 1 }
        }
        XCTAssertEqual(tries, 0)
        XCTAssertFalse(gate.shouldTry(online: false, now: t.addingTimeInterval(40)))
        XCTAssertTrue(gate.shouldTry(online: true, now: t.addingTimeInterval(41)))  // more than 30 seconds later: one more
        XCTAssertFalse(gate.shouldTry(online: true, now: t.addingTimeInterval(100))) // still online: nothing to do
    }
}
