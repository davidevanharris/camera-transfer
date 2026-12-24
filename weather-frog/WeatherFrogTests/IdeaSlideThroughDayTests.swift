import XCTest
@testable import WeatherFrog

/// Slide through the day: the sums behind the sun on its arc above the scene.
final class IdeaSlideThroughDayTests: XCTestCase {
    private let zone = TimeZone(secondsFromGMT: 0)!
    /// 2027-01-15 00:00 UTC.
    private let midnight = Date(timeIntervalSince1970: 1_799_971_200)

    private func hour(_ offset: Int, temperature: Double = 50, isDay: Bool = true, code: Int = 0) -> HourPoint {
        HourPoint(time: midnight.addingTimeInterval(Double(offset) * 3600), temperature: temperature,
                  feelsLike: temperature, precipProbability: 0, precipitation: 0, condition: Condition(code: code, isDay: isDay),
                  windSpeed: 4, windGusts: 4, uvIndex: 1, visibilityMeters: 20_000, dewPoint: 40)
    }

    /// Yesterday evening, all of today and tomorrow morning; it is 2:20 in the afternoon.
    private func makeWeather(nowTemperature: Double = 61) -> Weather {
        let now = midnight.addingTimeInterval(14 * 3600 + 20 * 60)
        let current = CurrentWeather(time: now, temperature: nowTemperature, feelsLike: nowTemperature, humidity: 50,
                                     precipitation: 0, condition: Condition(code: 0, isDay: true),
                                     cloudCover: 0, pressureHPa: 1015, windSpeed: 5, windDirection: 270, windGusts: 5)
        let hours = (-6..<30).map { hour($0, temperature: 40 + Double($0), isDay: $0 >= 7 && $0 < 17, code: $0 == 19 ? 63 : 0) }
        return Weather(current: current, minutely: [], hourly: hours, daily: [], timeZone: zone, air: nil, alerts: [], fetchedAt: now)
    }

    func testTodayHasItsOwnHoursOnly() {
        let weather = makeWeather()
        let hours = DaySlide.hours(in: weather)
        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours.first?.time, midnight)
        XCTAssertEqual(hours.last?.time, midnight.addingTimeInterval(23 * 3600))
        XCTAssertEqual(DaySlide.nowIndex(in: hours, now: weather.current.time), 14)
        // Before the first hour it is simply the first one, never out of range.
        XCTAssertEqual(DaySlide.nowIndex(in: hours, now: midnight.addingTimeInterval(-60)), 0)
        XCTAssertEqual(DaySlide.nowIndex(in: hours, now: midnight.addingTimeInterval(40 * 3600)), 23)
    }

    func testHeldHourIsNilForNowAndForOtherDays() {
        let weather = makeWeather()
        XCTAssertNil(DaySlide.hour(at: nil, in: weather))
        // The hour it is now shows the real "now", not the forecast for that hour.
        XCTAssertNil(DaySlide.hour(at: midnight.addingTimeInterval(14 * 3600), in: weather))
        // An hour that is not today's (a slide left over from another place or day) counts as now.
        XCTAssertNil(DaySlide.hour(at: midnight.addingTimeInterval(26 * 3600), in: weather))
        XCTAssertNil(DaySlide.hour(at: midnight.addingTimeInterval(-2 * 3600), in: weather))
        let evening = DaySlide.hour(at: midnight.addingTimeInterval(19 * 3600), in: weather)
        XCTAssertEqual(evening?.temperature, 59)
        XCTAssertEqual(evening?.condition.isDay, false)
        // The scene's mood for that hour is the forecast's: rain at 7 in the evening.
        XCTAssertEqual(evening.map { FrogBrain.mood(for: $0, units: .imperial) }, .rainy)
        // An earlier hour of today can be shown too.
        XCTAssertEqual(DaySlide.hour(at: midnight.addingTimeInterval(9 * 3600), in: weather)?.temperature, 49)
    }

    func testArcIsLowAtTheEndsAndHighInTheMiddle() {
        let width: CGFloat = 358
        let first = DaySlide.point(index: 0, count: 24, width: width)
        let last = DaySlide.point(index: 23, count: 24, width: width)
        XCTAssertEqual(first.x, DaySlide.pad, accuracy: 0.001)
        XCTAssertEqual(last.x, width - DaySlide.pad, accuracy: 0.001)
        XCTAssertEqual(first.y, DaySlide.base, accuracy: 0.001)
        XCTAssertEqual(last.y, DaySlide.base, accuracy: 0.001)
        let ys = (0..<24).map { DaySlide.point(index: $0, count: 24, width: width).y }
        XCTAssertEqual(ys.min()!, DaySlide.base - DaySlide.rise, accuracy: 0.2)
        for i in 1...11 { XCTAssertLessThan(ys[i], ys[i - 1]) }     // climbing all morning
        for i in 13...23 { XCTAssertGreaterThan(ys[i], ys[i - 1]) } // coming down all afternoon
        // The whole 44-point sun stays inside the strip.
        XCTAssertGreaterThanOrEqual(ys.min()! - 22, 0)
        XCTAssertLessThanOrEqual(ys.max()! + 22, DaySlide.height)
        // One hour only: it sits in the middle and nothing divides by zero.
        XCTAssertEqual(DaySlide.point(index: 0, count: 1, width: width).x, width / 2, accuracy: 0.001)
    }

    func testFingerFindsTheNearestHour() {
        let width: CGFloat = 358
        for i in 0..<24 {
            let x = DaySlide.point(index: i, count: 24, width: width).x
            XCTAssertEqual(DaySlide.index(x: x, count: 24, width: width), i)
            XCTAssertEqual(DaySlide.index(x: x + 3, count: 24, width: width), i)
        }
        XCTAssertEqual(DaySlide.index(x: -40, count: 24, width: width), 0)
        XCTAssertEqual(DaySlide.index(x: 4000, count: 24, width: width), 23)
        XCTAssertEqual(DaySlide.index(x: 100, count: 1, width: width), 0)
        XCTAssertEqual(DaySlide.index(x: 10, count: 24, width: 0), 0)
    }

    func testLabelSaysTheHourAndTemperature() {
        let weather = makeWeather(nowTemperature: 61.4)
        let hours = DaySlide.hours(in: weather)
        XCTAssertEqual(DaySlide.label(hour: hours[14], isNow: true, nowTemperature: 61.4, zone: zone), "Now · 61°")
        XCTAssertEqual(DaySlide.spoken(hour: hours[14], isNow: true, nowTemperature: 61.4, zone: zone), "Now, 61 degrees")
        let label = DaySlide.label(hour: hours[19], isNow: false, nowTemperature: 61.4, zone: zone)
        XCTAssertTrue(label.hasSuffix(" · 59°"), label)
        XCTAssertTrue(label.hasPrefix(Fmt.hour(hours[19].time, in: zone)), label)
        XCTAssertFalse(label.hasPrefix("Now"))
        XCTAssertTrue(DaySlide.spoken(hour: hours[19], isNow: false, nowTemperature: 61.4, zone: zone).hasSuffix(", 59 degrees"))
        XCTAssertEqual(DaySlide.name, "Slide through the day")
    }

    func testDriftGoesBackToNowOneHourAtATime() {
        XCTAssertNil(DaySlide.stepToward(14, now: 14))
        XCTAssertEqual(DaySlide.stepToward(20, now: 14), 19)
        XCTAssertEqual(DaySlide.stepToward(3, now: 14), 4)
        // From either end of the day it always arrives, and never passes now.
        for start in [0, 23] {
            var index = start, steps = 0
            while let next = DaySlide.stepToward(index, now: 14) { index = next; steps += 1; XCTAssertLessThan(steps, 30) }
            XCTAssertEqual(index, 14)
            XCTAssertEqual(steps, abs(start - 14))
        }
    }
}
