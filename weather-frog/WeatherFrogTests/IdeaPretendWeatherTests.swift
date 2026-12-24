import XCTest
@testable import WeatherFrog

/// Pretend Weather: picture buttons change the scene's mood and light, never the forecast.
final class IdeaPretendWeatherTests: XCTestCase {
    func testFivePictureButtonsInOrder() {
        XCTAssertEqual(PretendWeather.Kind.allCases.map(\.name), ["Sun", "Rain", "Snow", "Wind", "Storm"])
        XCTAssertEqual(PretendWeather.Kind.allCases.map(\.rawValue), ["sun", "rain", "snow", "wind", "storm"])
        // Every button has its own picture.
        XCTAssertEqual(Set(PretendWeather.Kind.allCases.map(\.symbol)).count, 5)
    }

    func testMoodsMatchTheWebScene() {
        // The same table as pretendMood() in web/js/pretend-weather.js.
        let day = PretendWeather.Kind.allCases.map { PretendWeather.Choice(kind: $0, night: false).mood }
        let night = PretendWeather.Kind.allCases.map { PretendWeather.Choice(kind: $0, night: true).mood }
        XCTAssertEqual(day, [.sunny, .rainy, .snowy, .windy, .stormy])
        // Pretend sun at night is a clear night; the others keep their weather and only lose the light.
        XCTAssertEqual(night, [.clearNight, .rainy, .snowy, .windy, .stormy])
    }

    func testBannerWords() {
        XCTAssertEqual(PretendWeather.Choice(kind: .rain, night: false).words, "Pretend rain. The numbers still show the real weather.")
        XCTAssertEqual(PretendWeather.Choice(kind: .storm, night: true).words, "Pretend storm at night. The numbers still show the real weather.")
        XCTAssertEqual(PretendWeather.button, "Pretend")
        XCTAssertEqual(PretendWeather.back, "Back to real weather")
        XCTAssertEqual(PretendWeather.help, "Pick some pretend weather for the picture. The real forecast stays the same.")
    }

    func testRealWeatherShowsWhenNotPretending() {
        XCTAssertEqual(PretendWeather.mood(nil, real: .foggy), .foggy)
        XCTAssertTrue(PretendWeather.isDay(nil, real: true))
        XCTAssertFalse(PretendWeather.isDay(nil, real: false))
    }

    func testPretendingOverridesOnlyMoodAndLight() {
        let snowNight = PretendWeather.Choice(kind: .snow, night: true)
        XCTAssertEqual(PretendWeather.mood(snowNight, real: .hot), .snowy)
        XCTAssertFalse(PretendWeather.isDay(snowNight, real: true))
        let sunDay = PretendWeather.Choice(kind: .sun, night: false)
        XCTAssertEqual(PretendWeather.mood(sunDay, real: .stormy), .sunny)
        XCTAssertTrue(PretendWeather.isDay(sunDay, real: false))
    }

    func testDayNightSwitch() {
        // The switch on its own starts with pretend sun, so every tap shows something in the picture.
        XCTAssertEqual(PretendWeather.switching(nil, toNight: true), PretendWeather.Choice(kind: .sun, night: true))
        XCTAssertEqual(PretendWeather.switching(nil, toNight: true).mood, .clearNight)
        // With weather already picked it keeps the weather and changes the light.
        let rain = PretendWeather.picking(.rain, night: false)
        XCTAssertEqual(PretendWeather.switching(rain, toNight: true), PretendWeather.Choice(kind: .rain, night: true))
        XCTAssertEqual(PretendWeather.switching(PretendWeather.switching(rain, toNight: true), toNight: false), rain)
        // A picture button keeps where the switch stands.
        XCTAssertEqual(PretendWeather.picking(.wind, night: true), PretendWeather.Choice(kind: .wind, night: true))
    }

    func testThePageGetsThePretendMoodAndLight() {
        // The same call the landscape makes: the pretend mood and "night" reach WFScene.set, nothing else changes.
        let choice = PretendWeather.Choice(kind: .storm, night: true)
        let mood = PretendWeather.mood(choice, real: .sunny)
        let isDay = PretendWeather.isDay(choice, real: true)
        XCTAssertEqual(SceneScript.call(day: 20_000, mood: mood.rawValue, night: !isDay, speed: 1, calm: false),
                       "window.WFScene && window.WFScene.set({\"day\":20000,\"mood\":\"stormy\",\"night\":true,\"speed\":1.000,\"calm\":false,\"style\":\"storybook\"});")
    }
}
