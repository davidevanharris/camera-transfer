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
        XCTAssertEqual(PretendWeather.Choice(kind: .rain, night: false).words, "Testing: rain. This is not the real forecast.")
        XCTAssertEqual(PretendWeather.Choice(kind: .storm, night: true, temperature: 40).words, "Testing: storm at night, 40°. This is not the real forecast.")
        XCTAssertEqual(PretendWeather.button, "Testing")
        XCTAssertEqual(PretendWeather.back, "Back to real weather")
    }

    func testTemperatureAndAnimalAreKeptApart() {
        // Only an animal: the weather and the light stay real.
        let onlyAnimal = PretendWeather.showing(animal: "panda-giant", from: nil)
        XCTAssertEqual(onlyAnimal?.animal, "panda-giant")
        XCTAssertEqual(PretendWeather.mood(onlyAnimal, real: .foggy), .foggy)
        XCTAssertFalse(PretendWeather.isDay(onlyAnimal, real: false))
        // Adding weather keeps the animal; taking everything away ends the testing.
        let both = PretendWeather.picking(.snow, night: false, from: onlyAnimal)
        XCTAssertEqual(both.animal, "panda-giant")
        XCTAssertEqual(both.mood, .snowy)
        XCTAssertNil(PretendWeather.showing(animal: nil, from: onlyAnimal))
        let hot = PretendWeather.showing(temperature: 101, from: nil)
        XCTAssertEqual(hot?.temperature, 101)
        XCTAssertNil(PretendWeather.showing(temperature: nil, from: hot))
        XCTAssertTrue(PretendWeather.temperatureRange(.imperial).contains(101))
        XCTAssertFalse(PretendWeather.temperatureRange(.metric).contains(101))
    }

    func testDaysTakeTurnsBetweenNearbyAndFaraway() {
        let lands = AnimalLibrary.landscapes
        guard lands.count == DailyScene.perm.count else { return XCTFail("landscapes and their order differ in length") }
        // Every home has a position on the globe.
        XCTAssertEqual(Set(lands.map(\.id)), Set(SceneDay.homes.keys))
        // Test places: Portland, Denver, Lisbon.
        for (lat, lon) in [(45.52, -122.68), (39.74, -104.99), (38.72, -9.14)] {
            guard let near = SceneDay.nearestIndex(latitude: lat, longitude: lon) else { return XCTFail("no nearest home") }
            var far = Set<Int>()
            for real in 20_800..<20_880 {
                let index = DailyScene.landscapeIndex(day: SceneDay.day(real: real, latitude: lat, longitude: lon))
                if SceneDay.isNearbyDay(real) { XCTAssertEqual(index, near) } else { XCTAssertNotEqual(index, near); far.insert(index) }
            }
            XCTAssertEqual(far.count, lands.count - 1)   // 40 faraway days visit every other home
        }
        XCTAssertEqual(lands[SceneDay.nearestIndex(latitude: 45.52, longitude: -122.68) ?? -1].id, "sfpeninsula")
        // With no place, the day is left as it is.
        XCTAssertEqual(SceneDay.day(real: 20_801, latitude: nil, longitude: nil), 20_801)
    }

    func testAChosenAnimalComesFirst() {
        for land in AnimalLibrary.landscapes {
            for id in land.animals {
                let day = SceneDay.day(real: 20_801, latitude: 45.52, longitude: -122.68, animal: id)
                XCTAssertEqual(DailyScene.landscape(day: day)?.id, land.id)
                XCTAssertEqual(DailyScene.animalIDs(day: day, landscape: land).first, id)
            }
        }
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
