import XCTest
@testable import WeatherFrog

final class WeatherFrogTests: XCTestCase {
    private func makeWeather(code: Int = 0, isDay: Bool = true, temperature: Double = 68,
                             wind: Double = 5, minutely: [Double] = []) -> Weather {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let current = CurrentWeather(time: now, temperature: temperature, feelsLike: temperature, humidity: 50,
                                     precipitation: 0, condition: Condition(code: code, isDay: isDay),
                                     cloudCover: 0, pressureHPa: 1015, windSpeed: wind, windDirection: 270, windGusts: wind)
        let minutes = minutely.enumerated().map { i, amount in
            MinutePoint(time: now.addingTimeInterval(Double(i) * 900), precipitation: amount)
        }
        return Weather(current: current, minutely: minutes, hourly: [], daily: [],
                       timeZone: .current, air: nil, alerts: [], fetchedAt: now)
    }

    func testConditionCodes() {
        XCTAssertEqual(Condition(code: 0, isDay: true).kind, .clear)
        XCTAssertEqual(Condition(code: 63, isDay: true).kind, .rain)
        XCTAssertEqual(Condition(code: 81, isDay: true).kind, .rain)
        XCTAssertEqual(Condition(code: 73, isDay: true).kind, .snow)
        XCTAssertEqual(Condition(code: 95, isDay: false).kind, .storm)
        XCTAssertEqual(Condition(code: 0, isDay: false).title, "Clear")
    }

    func testMoods() {
        XCTAssertEqual(FrogBrain.mood(for: makeWeather(), units: .imperial), .sunny)
        XCTAssertEqual(FrogBrain.mood(for: makeWeather(isDay: false), units: .imperial), .clearNight)
        XCTAssertEqual(FrogBrain.mood(for: makeWeather(code: 65), units: .imperial), .rainy)
        XCTAssertEqual(FrogBrain.mood(for: makeWeather(temperature: 95), units: .imperial), .hot)
        XCTAssertEqual(FrogBrain.mood(for: makeWeather(temperature: 35), units: .metric), .hot)
        XCTAssertEqual(FrogBrain.mood(for: makeWeather(temperature: 30), units: .imperial), .cold)
        XCTAssertEqual(FrogBrain.mood(for: makeWeather(wind: 30), units: .imperial), .windy)
    }

    func testRainSentences() {
        XCTAssertNil(FrogBrain.rainSentence(for: makeWeather(minutely: [0, 0, 0, 0])))
        XCTAssertEqual(FrogBrain.rainSentence(for: makeWeather(minutely: [0, 0, 0.02, 0.05])),
                       "Rain starting in about 30 min.")
        XCTAssertEqual(FrogBrain.rainSentence(for: makeWeather(code: 63, minutely: [0.04, 0.01, 0, 0])),
                       "Rain easing off in about 30 min.")
        XCTAssertEqual(FrogBrain.rainSentence(for: makeWeather(code: 73, minutely: [0.04, 0.04])),
                       "Snow for at least the next two hours.")
    }

    func testMoon() {
        // 2024-04-08 18:21 UTC was a new moon (total solar eclipse).
        let newMoon = Date(timeIntervalSince1970: 1_712_600_460)
        let phase = Moon.phase(on: newMoon)
        XCTAssertTrue(phase < 0.03 || phase > 0.97, "phase \(phase)")
        XCTAssertEqual(Moon.name(for: 0.5), "Full moon")
        XCTAssertEqual(Moon.illumination(for: 0.5), 1, accuracy: 0.001)
    }

    func testAnimalRoster() {
        var library: [Animal] = []
        for kind in AnimalLibrary.kinds {
            for n in 1...4 {
                library.append(Animal(id: "\(kind)-\(n)", kind: kind, common: "\(kind) \(n)", latin: "Latin \(n)"))
            }
        }
        for n in 1...3 {
            library.append(Animal(id: "wild-\(n)", kind: AnimalLibrary.wildcardKind, common: "Wild \(n)", latin: "Latin"))
        }

        var seenCounts = Set<Int>()
        var seenAnimals = Set<String>()
        for day in 20_000..<20_010 {
            var wildcardHours = 0
            for hour in 0..<24 {
                let group = AnimalRoster.animals(day: day, hour: hour, from: library)
                XCTAssertTrue((2...4).contains(group.count), "day \(day) hour \(hour): \(group.count)")
                XCTAssertEqual(Set(group.map(\.id)).count, group.count, "animals in a group are all different")
                XCTAssertEqual(Set(group.map(\.kind)).count, group.count, "one of each kind at most")
                XCTAssertEqual(group, AnimalRoster.animals(day: day, hour: hour, from: library), "same hour, same group")
                seenCounts.insert(group.count)
                group.forEach { seenAnimals.insert($0.id) }
                let wild = group.filter(\.isWildcard)
                XCTAssertTrue(wild.count <= 1)
                if let guest = wild.first {
                    wildcardHours += 1
                    XCTAssertEqual(guest.id, "wild-\(day % 3 + 1)", "one wildcard guest per day")
                }
            }
            XCTAssertGreaterThanOrEqual(wildcardHours, 8, "the wildcard shows up through the day")
        }
        XCTAssertEqual(seenCounts, [2, 3, 4])
        XCTAssertEqual(seenAnimals.count, library.count, "every animal gets a turn")
        XCTAssertTrue(AnimalRoster.animals(day: 1, hour: 1, from: []).isEmpty)
    }

    func testFormatting() {
        XCTAssertEqual(Fmt.temp(71.6), "72°")
        XCTAssertEqual(Fmt.compass(0), "N")
        XCTAssertEqual(Fmt.compass(350), "N")
        XCTAssertEqual(Fmt.compass(90), "E")
        XCTAssertEqual(Fmt.compass(225), "SW")
    }

    func testForecastDecoding() throws {
        let json = """
        {"utc_offset_seconds":-28800,"timezone":"America/Los_Angeles",
         "current":{"time":1800000000,"temperature_2m":58.2,"relative_humidity_2m":71,"apparent_temperature":56.0,
                    "is_day":1,"precipitation":0.0,"weather_code":2,"cloud_cover":40,"pressure_msl":1018.2,
                    "wind_speed_10m":8.1,"wind_direction_10m":290,"wind_gusts_10m":15.0},
         "minutely_15":{"time":[1800000000,1800000900],"precipitation":[0.0,null]},
         "hourly":{"time":[1800000000],"temperature_2m":[58.2],"apparent_temperature":[56.0],
                   "precipitation_probability":[null],"precipitation":[0.0],"weather_code":[2],
                   "wind_speed_10m":[8.1],"wind_gusts_10m":[15.0],"uv_index":[3.2],"visibility":[24000],
                   "dew_point_2m":[49.0],"is_day":[1]},
         "daily":{"time":[1799971200],"weather_code":[61],"temperature_2m_max":[61.0],"temperature_2m_min":[50.1],
                  "sunrise":[1799997000],"sunset":[1800031000],"uv_index_max":[4.1],"precipitation_sum":[0.12],
                  "precipitation_probability_max":[65],"wind_speed_10m_max":[14.0]}}
        """
        let forecast = try JSONDecoder().decode(OMForecast.self, from: Data(json.utf8))
        let weather = forecast.toWeather(air: nil, alerts: [])
        XCTAssertEqual(weather.current.condition.kind, .partlyCloudy)
        XCTAssertEqual(weather.minutely.count, 2)
        XCTAssertEqual(weather.hourly.first?.precipProbability, 0)
        XCTAssertEqual(weather.daily.first?.condition.kind, .rain)
        XCTAssertEqual(weather.timeZone.identifier, "America/Los_Angeles")
    }
}
