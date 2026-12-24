import XCTest
@testable import WeatherFrog

/// Tap-a-word glossary: ten words, two sentences each, and today's number as the example.
/// The words are the same as web/js/glossary.js (web/tests/test_idea_tap_a_word_glossary.py checks that side).
final class IdeaTapAWordGlossaryTests: XCTestCase {
    private let facts = Glossary.Facts(humidity: 81.6, dew: 44.4, uv: 1.6, aqi: 41.7, pressure: "30.01 inHg",
                                       pop: 35, hi: 52.4, lo: 40.6, temp: 47.5, endangered: 12)

    func testTenWordsInTheSameOrderAsTheWeb() {
        XCTAssertEqual(GlossaryTerm.allCases.map(\.rawValue),
                       ["humidity", "dew", "uv", "air", "pressure", "radar", "forecast", "endangered", "weather", "climate"])
        XCTAssertEqual(GlossaryTerm.allCases.map(\.title),
                       ["Humidity", "Dew point", "UV index", "Air quality", "Pressure", "Radar", "Forecast", "Endangered", "Weather", "Climate"])
    }

    func testEveryMeaningIsTwoShortCalmSentences() {
        for term in GlossaryTerm.allCases {
            XCTAssertEqual(term.meaning.count, 2, term.rawValue)
            for sentence in term.meaning {
                XCTAssertTrue(sentence.hasSuffix("."), sentence)
                XCTAssertTrue((20...100).contains(sentence.count), sentence)
                XCTAssertEqual(sentence.filter { $0 == "." }.count, 1, sentence)
                let lower = sentence.lowercased()
                for word in ["dangerous", "unsafe", "must", "should", "sunscreen", "warning", "unhealthy", "burn", "http", "www"] {
                    XCTAssertFalse(lower.contains(word), "\(word) in: \(sentence)")
                }
            }
        }
    }

    func testTheWordsThemselves() {
        // The same sentences as GLOSSARY in web/js/glossary.js.
        XCTAssertEqual(GlossaryTerm.humidity.meaning, ["Humidity is how much water is hiding in the air.",
                                                       "When the number is high, the air can feel damp and sticky."])
        XCTAssertEqual(GlossaryTerm.dew.meaning, ["The dew point is how cool the air has to get before the water in it turns into tiny drops.",
                                                  "Those drops can become dew on the grass, or fog."])
        XCTAssertEqual(GlossaryTerm.uv.meaning, ["The UV index tells you how strong the sunshine is.", "A bigger number means stronger sun."])
        XCTAssertEqual(GlossaryTerm.air.meaning, ["Air quality tells you how clean the air is.", "A smaller number means cleaner air."])
        XCTAssertEqual(GlossaryTerm.pressure.meaning, ["Pressure is how hard the air above us presses down.",
                                                       "When the number falls, clouds and rain often come along."])
        XCTAssertEqual(GlossaryTerm.radar.meaning, ["Radar is a tool that looks for rain and snow in the sky.",
                                                    "It shows them as colored shapes on a map."])
        XCTAssertEqual(GlossaryTerm.forecast.meaning, ["A forecast is a careful guess about the weather that is coming.",
                                                       "People make it by measuring the air and using big computers."])
        XCTAssertEqual(GlossaryTerm.endangered.meaning, ["Endangered means very few of that kind of animal are left in the wild.",
                                                         "Many people are working to help them."])
        XCTAssertEqual(GlossaryTerm.weather.meaning, ["Weather is what the sky and the air are doing right now.",
                                                      "It can change from hour to hour."])
        XCTAssertEqual(GlossaryTerm.climate.meaning, ["Climate is the kind of weather a place usually has over many years.",
                                                      "One day is weather, and many years together are climate."])
        XCTAssertEqual(Glossary.wordsTile, [.weather, .climate, .forecast, .radar])
        XCTAssertEqual(Glossary.wordsTitle, "Weather words")
        XCTAssertEqual(Glossary.wordsHint, "Tap a word to see what it means.")
        XCTAssertEqual(Glossary.exampleLabel, "For example:")
    }

    func testExamplesUseTodaysNumbers() {
        XCTAssertEqual(Glossary.example(.humidity, facts: facts), "Today the humidity is 82%.")
        XCTAssertEqual(Glossary.example(.dew, facts: facts), "Today the dew point is 44°.")
        XCTAssertEqual(Glossary.example(.uv, facts: facts), "Right now the UV index is 2.")
        XCTAssertEqual(Glossary.example(.air, facts: facts), "Today the air quality number is 42.")
        XCTAssertEqual(Glossary.example(.pressure, facts: facts), "Right now the pressure is 30.01 inHg.")
        XCTAssertEqual(Glossary.example(.radar, facts: facts), "Today the chance of rain is 35%.")
        XCTAssertEqual(Glossary.example(.forecast, facts: facts), "Today's forecast: a high of 52° and a low of 41°.")
        XCTAssertEqual(Glossary.example(.weather, facts: facts), "Right now it is 48° outside.")
        XCTAssertEqual(Glossary.example(.climate, facts: facts), "Today's high of 52° is weather. Many years of days like today make the climate.")
        XCTAssertEqual(Glossary.example(.endangered, facts: facts), "12 of the animals in this app are endangered.")
        var one = facts
        one.endangered = 1
        XCTAssertEqual(Glossary.example(.endangered, facts: one), "1 of the animals in this app is endangered.")
    }

    func testNoNumberMeansNoExample() {
        let empty = Glossary.Facts()
        for term in GlossaryTerm.allCases {
            XCTAssertNil(Glossary.example(term, facts: empty), term.rawValue)
            // The meaning is still there: the sheet simply has no example line.
            let entry = Glossary.entry(term, facts: empty)
            XCTAssertEqual(entry.title, term.title)
            XCTAssertEqual(entry.meaning, term.meaning)
            XCTAssertNil(entry.example)
        }
        var zero = Glossary.Facts()
        zero.endangered = 0
        XCTAssertNil(Glossary.example(.endangered, facts: zero))
        // A forecast with a high but no low makes no "high and low" sentence.
        var half = Glossary.Facts()
        half.hi = 60
        XCTAssertNil(Glossary.example(.forecast, facts: half))
        XCTAssertEqual(Glossary.example(.climate, facts: half), "Today's high of 60° is weather. Many years of days like today make the climate.")
        // Not-a-number from a broken feed is treated as missing.
        var broken = Glossary.Facts()
        broken.humidity = .nan
        broken.temp = .infinity
        XCTAssertNil(Glossary.example(.humidity, facts: broken))
        XCTAssertNil(Glossary.example(.weather, facts: broken))
    }

    func testWhichTilesAreWords() {
        XCTAssertEqual(Glossary.terms(forTile: "UV index"), [.uv])
        XCTAssertEqual(Glossary.terms(forTile: "Air quality"), [.air])
        XCTAssertEqual(Glossary.terms(forTile: "Humidity"), [.humidity, .dew])
        XCTAssertEqual(Glossary.terms(forTile: "Pressure"), [.pressure])
        for plain in ["Wind", "Feels like", "Visibility", "Sunrise", "Golden hour", "Rain today", "Moon", "Pollen", "Snow", ""] {
            XCTAssertEqual(Glossary.terms(forTile: plain), [], plain)
        }
    }

    func testFactsComeFromTheForecastOnScreen() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let current = CurrentWeather(time: now, temperature: 47.5, feelsLike: 45, humidity: 81.6, precipitation: 0,
                                     condition: Condition(code: 3, isDay: true), cloudCover: 90, pressureHPa: 1016.2,
                                     windSpeed: 5, windDirection: 200, windGusts: 9)
        let hour = HourPoint(time: now, temperature: 47.5, feelsLike: 45, precipProbability: 30, precipitation: 0,
                             condition: Condition(code: 3, isDay: true), windSpeed: 5, windGusts: 9, uvIndex: 1.6,
                             visibilityMeters: 30000, dewPoint: 44.4)
        let day = DayPoint(date: now, condition: Condition(code: 3, isDay: true), high: 52.4, low: 40.6,
                           sunrise: now.addingTimeInterval(-3 * 3600), sunset: now.addingTimeInterval(6 * 3600),
                           uvMax: 2, precipSum: 0.1, precipProbability: 35, windMax: 12)
        let air = AirQuality(usAQI: 41.7, pm25: nil, pm10: nil, ozone: nil, grassPollen: nil, birchPollen: nil, ragweedPollen: nil)
        let weather = Weather(current: current, minutely: [], hourly: [hour], daily: [day], timeZone: .current,
                              air: air, alerts: [], fetchedAt: now)
        let animals = [Animal(id: "a", status: "EN"), Animal(id: "b", status: "CR"), Animal(id: "c", status: "VU"), Animal(id: "d")]
        let got = Glossary.facts(weather: weather, units: .imperial, animals: animals)
        XCTAssertEqual(got, Glossary.Facts(humidity: 81.6, dew: 44.4, uv: 1.6, aqi: 41.7, pressure: Fmt.pressure(1016.2, units: .imperial),
                                           pop: 35, hi: 52.4, lo: 40.6, temp: 47.5, endangered: 2))
        XCTAssertEqual(Glossary.facts(weather: weather, units: .metric, animals: animals).pressure, "1016 hPa")
        XCTAssertEqual(Glossary.example(.pressure, facts: got), "Right now the pressure is \(Fmt.pressure(1016.2, units: .imperial)).")
        // No forecast yet: only the animal count is known, so only "Endangered" has an example.
        let none = Glossary.facts(weather: nil, units: .imperial, animals: animals)
        XCTAssertEqual(none, Glossary.Facts(endangered: 2))
        XCTAssertEqual(GlossaryTerm.allCases.filter { Glossary.example($0, facts: none) != nil }, [.endangered])
        // Air quality the feed does not have: no air example, the rest stay.
        var noAir = weather
        noAir.air = nil
        XCTAssertNil(Glossary.example(.air, facts: Glossary.facts(weather: noAir, units: .imperial, animals: animals)))
    }

    func testEndangeredCountInTheRealLibrary() {
        // The app's own animals: the count is the Endangered and Critically Endangered ones, and it is not everything.
        let all = AnimalLibrary.all
        let count = Glossary.endangeredCount()
        XCTAssertEqual(count, all.filter { ["EN", "CR"].contains($0.status) }.count)
        XCTAssertLessThan(count, max(1, all.count))
        XCTAssertEqual(Glossary.endangeredCount(in: []), 0)
    }

    func testBelowZeroUsesARealMinusSign() {
        var cold = Glossary.Facts()
        cold.temp = -3.2
        XCTAssertEqual(Glossary.example(.weather, facts: cold), "Right now it is \u{2212}3° outside.")
    }
}
