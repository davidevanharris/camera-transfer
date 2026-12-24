import XCTest
@testable import WeatherFrog

/// "Why?" explainers: one short answer from the numbers on the screen, or none when they do not fit a story.
/// The same cases as web/tests/test_idea_why_explainers.py, so the two apps say the same words.
final class IdeaWhyExplainersTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// `hours` are (temperature, dew point, isDay) for now and the hours after it.
    private func weather(code: Int = 3, isDay: Bool = true, temp: Double = 60, feels: Double? = nil, humidity: Double = 50,
                         wind: Double = 5, gusts: Double = 8, cloud: Double = 50,
                         hours: [(Double, Double, Bool)]? = nil, alert: Bool = false) -> Weather {
        let current = CurrentWeather(time: start, temperature: temp, feelsLike: feels ?? temp, humidity: humidity,
                                     precipitation: 0, condition: Condition(code: code, isDay: isDay),
                                     cloudCover: cloud, pressureHPa: 1015, windSpeed: wind, windDirection: 270, windGusts: gusts)
        let points = (hours ?? [(temp, temp - 20, isDay)]).enumerated().map { i, h in
            HourPoint(time: start.addingTimeInterval(Double(i) * 3600), temperature: h.0, feelsLike: h.0,
                      precipProbability: 0, precipitation: 0, condition: Condition(code: code, isDay: h.2),
                      windSpeed: wind, windGusts: gusts, uvIndex: 0, visibilityMeters: 20_000, dewPoint: h.1)
        }
        let alerts = alert ? [WeatherAlert(id: "a", event: "Wind Advisory", headline: "", description: "", instruction: "",
                                           severity: "Moderate", sender: "NWS", expires: nil)] : []
        return Weather(current: current, minutely: [], hourly: points, daily: [],
                       timeZone: .current, air: nil, alerts: alerts, fetchedAt: start)
    }

    private func why(_ weather: Weather, _ units: Units = .imperial) -> WhyAnswer? {
        let answer = FrogBrain.why(for: weather, units: units)
        if let answer {
            XCTAssertTrue(answer.question.hasPrefix("Why ") && answer.question.hasSuffix("?"), answer.question)
            XCTAssertTrue(answer.answer.contains("usually") || answer.answer.contains("often"), answer.answer)
            XCTAssertTrue(answer.answer.hasSuffix(".") && !answer.answer.contains("!"), answer.answer)
            XCTAssertNotNil(answer.answer.rangeOfCharacter(from: .decimalDigits), answer.answer)
            XCTAssertLessThanOrEqual(answer.answer.count, 230)
            XCTAssertEqual(answer.line, "\(answer.question) \(answer.answer)")
        }
        return answer
    }

    func testFog() {
        XCTAssertEqual(why(weather(code: 45, temp: 57, hours: [(57, 55, true)])),
                       WhyAnswer(id: "fog", question: "Why is it foggy?",
                                 answer: "The air is 57°. At about 55° the water hiding in it turns into tiny drops. When those two numbers are this close, the drops often float low as fog."))
        let cooled = "The air has cooled to 57°. That is cool enough for the water hiding in it to turn into tiny drops, and those drops often float low as fog."
        XCTAssertEqual(why(weather(code: 48, temp: 57, hours: [(57, 57, true)]))?.answer, cooled)
        // A dew point above the air temperature is shown as the same number.
        XCTAssertEqual(why(weather(code: 45, temp: 57, hours: [(57, 58.4, true)]))?.answer, cooled)
        XCTAssertEqual(why(weather(code: 45, temp: 57, hours: [(57, 53, true)]))?.id, "fog")
        XCTAssertNil(why(weather(code: 45, temp: 57, hours: [(57, 52, true)])), "too far apart: the story does not fit")
        XCTAssertNil(why(weather(code: 3, temp: 57, hours: [(57, 56, true)])), "close numbers but no fog")
        XCTAssertEqual(why(weather(code: 45, temp: 14, hours: [(14, 12, true)]), .metric)?.answer.contains("At about 12°"), true)
        XCTAssertNil(why(weather(code: 45, temp: 14, hours: [(14, 11, true)]), .metric))
    }

    func testSnowInsteadOfRain() {
        XCTAssertEqual(why(weather(code: 73, temp: 29)),
                       WhyAnswer(id: "snow", question: "Why is it snowing and not raining?",
                                 answer: "It is 29°, and water freezes at 32°. In air this cold, the water in the clouds usually falls as snowflakes instead of raindrops."))
        XCTAssertEqual(why(weather(code: 71, temp: 34))?.answer,
                       "It is 34° down here, just above freezing at 32°. High up in the clouds it is usually colder, so snowflakes often reach the ground before they melt.")
        XCTAssertNil(why(weather(code: 73, temp: 38)))
        XCTAssertEqual(why(weather(code: 73, temp: -2), .metric)?.answer.hasPrefix("It is \(Fmt.temp(-2)), and water freezes at 0°."), true)
        XCTAssertEqual(why(weather(code: 85, temp: 1.4, feels: 1), .metric)?.answer.contains("just above freezing at 0°"), true)
        XCTAssertNil(why(weather(code: 63, temp: 29)), "rain, not snow")
    }

    func testFeelsColder() {
        XCTAssertEqual(why(weather(temp: 31, feels: 25, wind: 9)),
                       WhyAnswer(id: "colder", question: "Why does it feel colder than 31°?",
                                 answer: "The air is 31°, but it feels like 25°. The wind is blowing at 9 mph, and moving air usually carries warmth away from your skin."))
        XCTAssertNil(why(weather(temp: 31, feels: 25, wind: 3)), "hardly any wind to explain it")
        XCTAssertNil(why(weather(temp: 31, feels: 29, wind: 9)), "hardly any gap")
        XCTAssertNil(why(weather(temp: 55, feels: 49, wind: 10)), "not cool enough")
        XCTAssertEqual(why(weather(temp: -1, feels: -5, wind: 15), .metric)?.answer.hasPrefix("The air is \(Fmt.temp(-1)), but it feels like \(Fmt.temp(-5)). The wind is blowing at 15 km/h,"), true)
        // Snow too warm for its own story still feels cold.
        XCTAssertEqual(why(weather(code: 73, temp: 38, feels: 30, wind: 12))?.id, "colder")
        // Cold and windy: the cold comes first, and the wind is its reason.
        XCTAssertEqual(why(weather(temp: 31, feels: 20, wind: 26, gusts: 40))?.id, "colder")
    }

    func testHotAndSticky() {
        XCTAssertEqual(why(weather(code: 1, temp: 88, feels: 95, humidity: 78)),
                       WhyAnswer(id: "sticky", question: "Why does it feel hot and sticky?",
                                 answer: "The air is holding a lot of water today: the humidity is 78%. Sweat usually dries slowly in damp air, so 88° feels more like 95°."))
        XCTAssertNil(why(weather(temp: 88, feels: 95, humidity: 40)))
        XCTAssertNil(why(weather(temp: 88, feels: 88, humidity: 78)))
        XCTAssertNil(why(weather(temp: 74, feels: 78, humidity: 90)))
        XCTAssertEqual(why(weather(temp: 31, feels: 35, humidity: 70), .metric)?.id, "sticky")
    }

    func testWindy() {
        XCTAssertEqual(why(weather(code: 2, temp: 59, feels: 53, wind: 24, gusts: 38)),
                       WhyAnswer(id: "windy", question: "Why is it windy?",
                                 answer: "Wind is air on the move. It usually flows from where air is squeezed together to where it is spread out. Right now it is moving at 24 mph, with gusts up to 38 mph."))
        XCTAssertEqual(why(weather(wind: 24, gusts: 24))?.answer.hasSuffix("Right now it is moving at 24 mph."), true)
        XCTAssertEqual(why(weather(wind: 12, gusts: 31))?.answer.hasSuffix("Right now it is moving at 12 mph, with gusts up to 31 mph."), true)
        XCTAssertEqual(why(weather(wind: 39, gusts: 61), .metric)?.answer.hasSuffix("Right now it is moving at 39 km/h, with gusts up to 61 km/h."), true)
        XCTAssertNil(why(weather(wind: 10, gusts: 15)))
        XCTAssertNil(why(weather(wind: 30, gusts: 45), .metric), "30 km/h is a breeze, not a windy day")
    }

    func testClearNightCooling() {
        let cooling: [(Double, Double, Bool)] = [(61, 50, false), (58, 50, false), (55, 50, false), (70, 50, true), (40, 50, false)]
        XCTAssertEqual(why(weather(code: 0, isDay: false, temp: 61, cloud: 5, hours: cooling)),
                       WhyAnswer(id: "night", question: "Why does it get cooler on a clear night?",
                                 answer: "There are no clouds tonight to act like a blanket. Warmth from the ground usually drifts up into the sky, so it may cool from 61° to about 55° by morning."))
        XCTAssertNil(why(weather(code: 0, isDay: false, temp: 61, cloud: 5, hours: [(61, 50, false), (60, 50, false), (59, 50, false), (70, 50, true)])), "hardly cools")
        XCTAssertNil(why(weather(code: 0, isDay: false, temp: 61, cloud: 5, hours: [(61, 50, false), (70, 50, true)])), "morning is already here")
        XCTAssertNil(why(weather(code: 0, isDay: false, temp: 61, cloud: 80, hours: [(61, 50, false), (55, 50, false)])))
        XCTAssertNil(why(weather(code: 3, isDay: false, temp: 61, cloud: 5, hours: [(61, 50, false), (55, 50, false)])))
        XCTAssertNil(why(weather(code: 0, isDay: true, temp: 61, cloud: 5, hours: [(61, 50, true), (55, 50, false)])))
        XCTAssertEqual(why(weather(code: 0, isDay: false, temp: 16, cloud: 5, hours: [(16, 9, false), (14, 9, false)]), .metric)?.answer.contains("from 16° to about 14°"), true)
    }

    func testQuietWhenTheHeadlineIsAboutSomethingElse() {
        // With an official alert, or freezing rain, the line beside the button is about that.
        XCTAssertNil(why(weather(code: 73, temp: 29, alert: true)))
        XCTAssertNil(why(weather(wind: 24, gusts: 38, alert: true)))
        for code in [56, 57, 66, 67] {
            XCTAssertNil(why(weather(code: code, temp: 31, feels: 22, wind: 14)))
        }
        XCTAssertNil(why(weather()), "an ordinary mild cloudy day has no story")
    }
}
