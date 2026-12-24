import XCTest
@testable import WeatherFrog

/// Weather near the animals' home right now: one line under "Meet today's animals". Every landscape has a point
/// (lat, lon, one decimal) and words for where it is. The same words as the web app (web/js/animal-home-weather.js).
final class IdeaAnimalHomeWeatherTests: XCTestCase {
    private typealias Reading = AnimalHomeWeather.Reading

    func testWholeDegreesWithARealMinusSign() {
        XCTAssertEqual([3.2, 2.5, -2.5, -0.4, 0, -3.6, 79.7].map(AnimalHomeWeather.degrees),
                       ["3°", "3°", "\u{2212}3°", "0°", "0°", "\u{2212}4°", "80°"])
        XCTAssertEqual(AnimalHomeWeather.degrees(.nan), "")
    }

    func testSkyWords() {
        let cases: [(Int, Bool?, String)] = [
            (0, true, "sunny"), (0, false, "clear"), (1, nil, "sunny"), (2, true, "partly cloudy"), (3, true, "cloudy"),
            (45, true, "foggy"), (53, true, "drizzling"), (63, false, "raining"), (81, true, "raining"),
            (73, false, "snowing"), (86, true, "snowing"), (95, true, "stormy"), (1234, true, "cloudy"),
        ]
        for (code, isDay, word) in cases {
            XCTAssertEqual(AnimalHomeWeather.skyWord(code: code, isDay: isDay), word, "code \(code)")
        }
    }

    func testNamesInsideASentence() {
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("Giant panda"), "giant panda")
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("Painted bat (painted woolly bat)"), "painted bat")
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("King cobra (Northern king cobra)"), "king cobra")
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("Koala mother with joey"), "koala mother with joey")
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("Grey-headed flying-fox"), "grey-headed flying-fox")
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("ʻAlalā (Hawaiian crow)"), "ʻalalā")
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("Sihek (Guam kingfisher)"), "sihek")
        // A place or a person's name keeps its capital.
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("San Francisco garter snake"), "San Francisco garter snake")
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("Santa Catarina's guinea pig"), "Santa Catarina's guinea pig")
        XCTAssertEqual(AnimalHomeWeather.nameInSentence("Himalayan red panda"), "Himalayan red panda")
        XCTAssertEqual(AnimalHomeWeather.nameInSentence(""), "")
    }

    func testSentenceMatchesTheWebApp() {
        let snow = Reading(temperature: 3.2, code: 73, isDay: false, precipitation: 0.4)
        XCTAssertEqual(AnimalHomeWeather.sentence(near: "in the Himalaya", animals: ["Himalayan red panda"], there: snow,
                                                  here: Reading(temperature: 12.4, code: 3, isDay: true, precipitation: 0)),
                       "Near the home of the Himalayan red panda in the Himalaya it is 3° and snowing. It is night there. Here it is 12° and cloudy.")
        XCTAssertEqual(AnimalHomeWeather.sentence(near: "in eastern Australia", animals: ["New South Wales koala", "Queensland koala"],
                                                  there: Reading(temperature: 26.5, code: 0, isDay: true, precipitation: 0),
                                                  here: Reading(temperature: 15.7, code: 61, isDay: true, precipitation: 0.2)),
                       "Near the home of today's animals in eastern Australia it is 27° and sunny. It is day there. Here it is 16° and raining.")
        // Day or night unknown, and no "here": those parts are left out.
        XCTAssertEqual(AnimalHomeWeather.sentence(near: "on Palmyra Atoll", animals: ["Sihek (Guam kingfisher)"],
                                                  there: Reading(temperature: 28, code: 2, isDay: nil, precipitation: nil), here: nil),
                       "Near the home of the sihek on Palmyra Atoll it is 28° and partly cloudy.")
        XCTAssertEqual(AnimalHomeWeather.lead(near: "", animals: ["Giant panda"]), "Near the home of the giant panda")
        XCTAssertEqual(AnimalHomeWeather.source, "Weather near the animals' home: Open-Meteo.")
    }

    func testReadingFromOpenMeteo() {
        let full = Data(#"{"latitude":27.1,"longitude":88.1,"timezone":"Asia/Kolkata","current":{"time":"2026-12-16T21:00","interval":900,"temperature_2m":3.2,"weather_code":73,"is_day":0,"precipitation":0.4}}"#.utf8)
        XCTAssertEqual(AnimalHomeWeather.reading(from: full), Reading(temperature: 3.2, code: 73, isDay: false, precipitation: 0.4))
        let bare = Data(#"{"current":{"temperature_2m":20,"weather_code":1}}"#.utf8)
        XCTAssertEqual(AnimalHomeWeather.reading(from: bare), Reading(temperature: 20, code: 1, isDay: nil, precipitation: nil))
        // Without both needed numbers there is no reading, so no line.
        XCTAssertNil(AnimalHomeWeather.reading(from: Data(#"{"current":{"temperature_2m":20}}"#.utf8)))
        XCTAssertNil(AnimalHomeWeather.reading(from: Data(#"{"current":{"temperature_2m":null,"weather_code":3}}"#.utf8)))
        XCTAssertNil(AnimalHomeWeather.reading(from: Data(#"{"error":true}"#.utf8)))
        XCTAssertNil(AnimalHomeWeather.reading(from: Data("not json".utf8)))
    }

    func testSavedCopyIsUsedForOneHour() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let saved = AnimalHomeWeather.Saved(at: at, there: Reading(temperature: 1, code: 1, isDay: true, precipitation: 0))
        XCTAssertEqual(AnimalHomeWeather.timeToLive, 3600)
        XCTAssertTrue(AnimalHomeWeather.isFresh(saved, now: at))
        XCTAssertTrue(AnimalHomeWeather.isFresh(saved, now: at.addingTimeInterval(3599)))
        XCTAssertFalse(AnimalHomeWeather.isFresh(saved, now: at.addingTimeInterval(3600)))
        XCTAssertFalse(AnimalHomeWeather.isFresh(saved, now: at.addingTimeInterval(-5)))   // the clock went back
        XCTAssertFalse(AnimalHomeWeather.isFresh(nil, now: at))
    }

    func testPointsFromLandscapeData() {
        let data = Data(#"""
        [{"id":"himalaya","title":"Himalayan forest","lat":27.1,"lon":88.1,"near":"in the Himalaya","animals":["panda-red"]},
         {"id":"old","title":"No point yet","animals":[]},
         {"id":"off","lat":127.1,"lon":88.1},
         {"id":"bare","lat":-42.5,"lon":-64.0}]
        """#.utf8)
        let points = AnimalHomeWeather.points(from: data)
        XCTAssertEqual(points.keys.sorted(), ["bare", "himalaya"])
        XCTAssertEqual(points["himalaya"], AnimalHomeWeather.Point(id: "himalaya", lat: 27.1, lon: 88.1, near: "in the Himalaya"))
        XCTAssertEqual(points["bare"]?.near, "")
        XCTAssertTrue(AnimalHomeWeather.points(from: Data("nope".utf8)).isEmpty)
    }

    /// Every bundled landscape has a point rounded to one decimal and words for where it is, and every one of
    /// its animals makes a whole sentence.
    func testEveryBundledLandscapeHasAPoint() throws {
        let landscapes = AnimalLibrary.landscapes
        try XCTSkipIf(landscapes.count != 20, "landscapes.json is not in this test bundle")
        let points = AnimalHomeWeather.points
        XCTAssertEqual(Set(points.keys), Set(landscapes.map(\.id)))
        XCTAssertEqual(Set(points.values.map { "\($0.lat),\($0.lon)" }).count, 20)
        for land in landscapes {
            let point = try XCTUnwrap(points[land.id], land.id)
            XCTAssertEqual((point.lat * 10).rounded() / 10, point.lat, accuracy: 1e-9, land.id)
            XCTAssertEqual((point.lon * 10).rounded() / 10, point.lon, accuracy: 1e-9, land.id)
            XCTAssertTrue((-60...60).contains(point.lat) && (-180...180).contains(point.lon), land.id)
            XCTAssertTrue(point.near.hasPrefix("in ") || point.near.hasPrefix("on "), land.id)
            XCTAssertFalse(point.near.hasSuffix("."), land.id)
            for animal in AnimalLibrary.all where animal.landscape == land.id {
                let text = AnimalHomeWeather.sentence(near: point.near, animals: [animal.common],
                                                      there: Reading(temperature: 20, code: 3, isDay: true, precipitation: 0),
                                                      here: Reading(temperature: 10, code: 3, isDay: true, precipitation: 0))
                XCTAssertTrue(text.hasPrefix("Near the home of the "), text)
                XCTAssertTrue(text.hasSuffix(" \(point.near) it is 20° and cloudy. It is day there. Here it is 10° and cloudy."), text)
                XCTAssertFalse(text.contains("("), text)
                for word in ["danger", "threat", "risk", "because", "climate"] {
                    XCTAssertFalse(text.lowercased().contains(word), text)
                }
            }
        }
        XCTAssertEqual(points["himalaya"]?.lat, 27.1)
        XCTAssertEqual(points["himalaya"]?.lon, 88.1)
        XCTAssertEqual(points["himalaya"]?.near, "in the Himalaya")
        XCTAssertEqual(try XCTUnwrap(points["patagonia"]).lat, -42.5, accuracy: 1e-9)
    }
}
