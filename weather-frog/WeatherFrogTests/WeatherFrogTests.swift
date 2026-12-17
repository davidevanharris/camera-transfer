import XCTest
import UIKit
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
        // The headline never calls a partly cloudy night clear.
        XCTAssertTrue(FrogBrain.line(for: makeWeather(code: 2, isDay: false), units: .imperial).hasPrefix("Partly cloudy tonight."))
        XCTAssertTrue(FrogBrain.line(for: makeWeather(code: 0, isDay: false), units: .imperial).hasPrefix("Clear night."))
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

    /// The web and Android app must show the same animals as the iPhone app in the same hour.
    func testRosterMatchesWebApp() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let morning = Date(timeIntervalSince1970: 20_802 * 86_400 + 9 * 3_600)
        XCTAssertEqual(AnimalRoster.dayNumber(for: morning, calendar: utc), 20_802)
        var west = utc
        west.timeZone = TimeZone(secondsFromGMT: -8 * 3_600)!
        let earlyUTC = Date(timeIntervalSince1970: 20_802 * 86_400 + 3 * 3_600)
        XCTAssertEqual(AnimalRoster.dayNumber(for: earlyUTC, calendar: west), 20_801, "local day, not UTC day")

        let library = AnimalLibrary.all
        try XCTSkipIf(library.count != 35, "the full illustration library is not in this test bundle")
        // Reference picks computed with the web app's roster(day, hour).
        let expected: [(Int, Int, [String])] = [
            (20_802, 9, ["hourglass", "snake-emerald"]),
            (20_802, 14, ["hourglass", "koala-qld"]),
            (20_803, 0, ["koala-vic", "capy-mara", "sloth-brown", "panda-red"]),
            (20_810, 23, ["golfodulcean", "capy-lesser", "sloth-pygmy"]),
            (20_900, 6, ["hourglass", "capy-rockcavy", "panda-qinling"])
        ]
        for (day, hour, ids) in expected {
            XCTAssertEqual(AnimalRoster.animals(day: day, hour: hour, from: library).map(\.id), ids, "day \(day) hour \(hour)")
        }
    }

    func testSceneSummaryAndWording() {
        let frog = Animal(id: "a", kind: "Glass frog", common: "Emerald glass frog", latin: "Espadarana prosoblepon")
        let koala = Animal(id: "b", kind: "Koala", common: "Koala", latin: "Phascolarctos cinereus")
        XCTAssertEqual(LandscapeView.summary(of: [frog, koala], mood: .windy),
                       "2 animals. Emerald glass frog with a long scarf streaming sideways, flying a kite; Koala in a windbreaker jacket, holding a spinning pinwheel.")
        // Every kind has its own outfit for every weather, and no two kinds share one.
        let kinds = AnimalLibrary.kinds + [AnimalLibrary.wildcardKind]
        for mood in FrogMood.spriteOrder {
            XCTAssertEqual(Set(kinds.map { AnimalOutfits.pose(kind: $0, mood: mood) }).count, kinds.count, "\(mood)")
        }
        XCTAssertEqual(AnimalOutfits.scenes.count, kinds.count)
        XCTAssertTrue(AnimalOutfits.scenes.values.allSatisfy { $0.count == 10 })
        XCTAssertEqual(LandscapeView.summary(of: [], mood: .sunny), "An empty landscape.")
        for mood in FrogMood.spriteOrder {
            XCTAssertFalse(mood.pose.isEmpty)
            XCTAssertFalse(mood.outfitTitle.isEmpty)
        }
        XCTAssertEqual(Fmt.compassWord(45), "northeast")
        XCTAssertEqual(Fmt.compassWord(350), "north")
        XCTAssertEqual(Condition(code: 3, isDay: true).title, "Cloudy")
    }

    func testBestActivitiesAndStargazing() {
        // One day starting at local midnight: mild and dry from 9 AM to 5 PM, far too cold otherwise.
        var hours: [HourPoint] = []
        for i in 0..<24 {
            hours.append(hour(i, feels: (9...16).contains(i) ? 64 : -30, isDay: (7...17).contains(i)))
        }
        let start = hours[0].time
        let current = CurrentWeather(time: start, temperature: 20, feelsLike: 20, humidity: 50, precipitation: 0,
                                     condition: Condition(code: 0, isDay: false), cloudCover: 0, pressureHPa: 1015,
                                     windSpeed: 3, windDirection: 0, windGusts: 3)
        let weather = Weather(current: current, minutely: [], hourly: hours, daily: [],
                              timeZone: TimeZone(secondsFromGMT: -28_800)!, air: nil, alerts: [], fetchedAt: start)
        let picks = ActivityPlanner.best(on: start, weather: weather, units: .imperial)
        XCTAssertEqual(picks.count, 3)
        XCTAssertTrue(picks.allSatisfy { $0.window.start >= hours[9].time && $0.window.end <= hours[16].time.addingTimeInterval(3600) })
        XCTAssertTrue(zip(picks, picks.dropFirst()).allSatisfy { $0.window.score >= $1.window.score }, "best first")
        XCTAssertTrue(ActivityPlanner.best(on: start.addingTimeInterval(5 * 86_400), weather: weather, units: .imperial).isEmpty)

        func night(_ cloud: Double?) -> [HourPoint] {
            (0..<6).map { i in
                var h = hour(i, isDay: false)
                h.cloudCover = cloud
                return h
            }
        }
        XCTAssertNil(ActivityPlanner.stargazing(hours: night(nil), moonLit: 0.1), "no cloud data, no verdict")
        XCTAssertEqual(ActivityPlanner.stargazing(hours: night(5), moonLit: 0.1)?.rating, "Good")
        XCTAssertEqual(ActivityPlanner.stargazing(hours: night(5), moonLit: 0.9)?.rating, "Fair")
        XCTAssertEqual(ActivityPlanner.stargazing(hours: night(40), moonLit: 0.1)?.rating, "Fair")
        XCTAssertEqual(ActivityPlanner.stargazing(hours: night(90), moonLit: 0.1)?.rating, "Poor")
        XCTAssertFalse(Fmt.longDay(start, in: TimeZone(secondsFromGMT: 0)!).isEmpty)
    }

    func testCustomActivity() {
        XCTAssertEqual(CustomActivity.fahrenheit(20, from: .metric), 68)
        XCTAssertEqual(CustomActivity.fahrenheit(68, from: .imperial), 68)
        let skate = CustomActivity(id: "custom-1", name: "Skateboarding", low: 50, high: 85, rain: 1.0, daylightOnly: true).activity
        XCTAssertEqual(skate.name, "Skateboarding")
        XCTAssertGreaterThanOrEqual(ActivityPlanner.score(skate, hour: hour(0, feels: 68), units: .imperial).score, 85)
        XCTAssertEqual(ActivityPlanner.score(skate, hour: hour(0, feels: 68, isDay: false), units: .imperial).limit, "After dark")
        XCTAssertLessThan(ActivityPlanner.score(skate, hour: hour(0, feels: 68, pop: 90), units: .imperial).score, 20)
        // A range typed backwards still works.
        let odd = CustomActivity(id: "custom-2", name: "Odd", low: 80, high: 60, rain: 0.3, daylightOnly: false).activity
        XCTAssertEqual(odd.comfort, 60...80)
    }

    func testCardOrder() {
        XCTAssertEqual(ForecastCards.normalized([]), ForecastCards.defaultOrder)
        XCTAssertEqual(ForecastCards.normalized(["daily", "nonsense", "daily", "wear"]),
                       ["daily", "wear", "activities", "rain", "hourly", "details"])
        for id in ForecastCards.defaultOrder {
            XCTAssertFalse(ForecastCards.title(id).isEmpty)
        }
    }

    func testAlertsOnlyAskedForUSPlaces() {
        XCTAssertTrue(WeatherService.couldBeInUS(latitude: 39.74, longitude: -104.99))   // Denver
        XCTAssertTrue(WeatherService.couldBeInUS(latitude: 21.31, longitude: -157.86))   // Honolulu
        XCTAssertTrue(WeatherService.couldBeInUS(latitude: 18.47, longitude: -66.11))    // San Juan
        XCTAssertTrue(WeatherService.couldBeInUS(latitude: 13.44, longitude: 144.79))    // Guam
        XCTAssertFalse(WeatherService.couldBeInUS(latitude: 38.72, longitude: -9.14))    // Lisbon
        XCTAssertFalse(WeatherService.couldBeInUS(latitude: 35.68, longitude: 139.69))   // Tokyo
        XCTAssertFalse(WeatherService.couldBeInUS(latitude: -33.87, longitude: 151.21))  // Sydney
    }

    func testAnimalMotion() {
        let kinds = AnimalLibrary.kinds + [AnimalLibrary.wildcardKind]
        // Subtle: at every moment, for every kind and weather, the movement stays small.
        for kind in kinds {
            for mood in FrogMood.spriteOrder {
                for step in 0..<400 {
                    let pose = AnimalMotion.pose(kind: kind, id: "\(kind)-1", mood: mood, time: Double(step) * 0.173)
                    XCTAssertLessThanOrEqual(abs(pose.dx), 8, "\(kind) \(mood)")
                    XCTAssertLessThanOrEqual(abs(pose.dy), 20, "\(kind) \(mood)")
                    XCTAssertLessThanOrEqual(abs(pose.rotation), 13, "\(kind) \(mood)")
                    XCTAssertLessThanOrEqual(abs(pose.scaleY - 1), 0.09, "\(kind) \(mood)")
                    XCTAssertLessThanOrEqual(abs(pose.scaleX - 1), 0.05, "\(kind) \(mood)")
                }
            }
        }
        // Distinct: every kind has its own manner, and every weather changes it differently.
        XCTAssertEqual(Set(kinds.map { "\(AnimalMotion.manner(for: $0))" }).count, kinds.count)
        XCTAssertEqual(Set(FrogMood.spriteOrder.map { "\(AnimalMotion.weather(for: $0))" }).count, FrogMood.spriteOrder.count)
        // Two animals of the same kind in the same weather still move differently, and each always the same way.
        let one = AnimalMotion.pose(kind: "Sloth", id: "sloth-brown", mood: .rainy, time: 12.5)
        let two = AnimalMotion.pose(kind: "Sloth", id: "sloth-pygmy", mood: .rainy, time: 12.5)
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(one, AnimalMotion.pose(kind: "Sloth", id: "sloth-brown", mood: .rainy, time: 12.5))
        // The same animal answers each weather differently.
        let poses = FrogMood.spriteOrder.map { AnimalMotion.pose(kind: "Panda", id: "panda-giant", mood: $0, time: 3.3) }
        for i in poses.indices {
            for j in poses.indices where j > i {
                XCTAssertNotEqual(poses[i], poses[j])
            }
        }
        // Cold makes them tremble, wind makes them lean, a hot day slows them down.
        XCTAssertGreaterThan(AnimalMotion.weather(for: .cold).shiver, 0)
        XCTAssertGreaterThan(AnimalMotion.weather(for: .windy).lean, 0)
        XCTAssertGreaterThan(AnimalMotion.weather(for: .hot).period, AnimalMotion.weather(for: .rainy).period)
        XCTAssertEqual(SettingsView.speedName(1), "Gentle (the usual speed)")
        XCTAssertEqual(SettingsView.speedName(3), "Fast")
    }

    func testRadarTilesCloserThanTheSourceHas() {
        // At or below zoom 7 the tile is used as it is.
        let same = RadarOverlay.source(z: 6, x: 10, y: 22)
        XCTAssertEqual([same.z, same.x, same.y, same.extra], [6, 10, 22, 0])
        // Closer in, the zoom-7 tile that contains it is used and enlarged.
        let close = RadarOverlay.source(z: 9, x: 83, y: 197)
        XCTAssertEqual([close.z, close.x, close.y, close.extra], [7, 20, 49, 2])

        // A 256-point picture, red on the left half and blue on the right: the right-hand quarter tile is all blue.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 256))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 128, y: 0, width: 128, height: 256))
        }
        let piece = RadarOverlay.cut(picture, x: 1, y: 0, extra: 1).flatMap { UIImage(data: $0)?.cgImage }
        XCTAssertEqual(piece?.width, 256)
        XCTAssertEqual(piece?.height, 256)
        XCTAssertNil(RadarOverlay.cut(Data([1, 2, 3]), x: 0, y: 0, extra: 1))
    }

    func testMapLayers() throws {
        // A 2 x 2 grid: 0 and 10 on top, 20 and 30 below.
        let grid = GridField(layer: .temperature, columns: 2, rows: 2, values: [0, 10, 20, 30])
        XCTAssertEqual(MapField.sample(grid, x: 0, y: 0), 0)
        XCTAssertEqual(MapField.sample(grid, x: 1, y: 1), 30)
        XCTAssertEqual(MapField.sample(grid, x: 0.5, y: 0.5) ?? -1, 15, accuracy: 0.001)
        // A missing point is left out, not treated as zero.
        let holed = GridField(layer: .temperature, columns: 2, rows: 2, values: [nil, 10, 10, 10])
        XCTAssertEqual(MapField.sample(holed, x: 0.25, y: 0.25) ?? -1, 10, accuracy: 0.001)
        XCTAssertNil(MapField.sample(GridField(layer: .wind, columns: 2, rows: 2, values: [nil, nil, nil, nil]), x: 0.5, y: 0.5))

        // Cold is bluer than hot, in either unit.
        let cold = MapField.color(for: .temperature, value: 20, units: .imperial)
        let hot = MapField.color(for: .temperature, value: 100, units: .imperial)
        XCTAssertGreaterThan(cold.b, cold.r)
        XCTAssertGreaterThan(hot.r, hot.b)
        let sameCold = MapField.color(for: .temperature, value: (20.0 - 32) * 5 / 9, units: .metric)
        XCTAssertEqual(sameCold.b, cold.b, accuracy: 0.001)
        XCTAssertEqual(MapField.airWord(41), "Good")
        XCTAssertEqual(MapField.airWord(160), "Unhealthy")
        XCTAssertEqual(MapField.airWord(900), "Hazardous")
        XCTAssertFalse(MapField.airAdvice(41).isEmpty)

        let image = try XCTUnwrap(MapField.image(for: grid, units: .imperial, width: 16, height: 12))
        XCTAssertEqual(image.width, 16)
        XCTAssertEqual(image.height, 12)
        for layer in MapLayer.allCases where layer != .rain {
            XCTAssertFalse(MapField.legend(for: layer, units: .metric).colors.isEmpty)
        }

        // One point answers with one object, several with a list.
        let one = try OMPoint.decodeList(Data(#"{"current":{"temperature_2m":12.5,"wind_speed_10m":4}}"#.utf8))
        XCTAssertEqual(one.count, 1)
        XCTAssertEqual(one[0].current?.temperature_2m, 12.5)
        let many = try OMPoint.decodeList(Data(#"[{"current":{"us_aqi":41}},{"current":{"us_aqi":null}}]"#.utf8))
        XCTAssertEqual(many.map { $0.current?.us_aqi }, [41, nil])
    }

    private func hour(_ offset: Int, feels: Double = 62, pop: Double = 0, wind: Double = 4, code: Int = 0,
                      isDay: Bool = true, uv: Double = 3) -> HourPoint {
        HourPoint(time: Date(timeIntervalSince1970: 1_800_000_000 + Double(offset) * 3600), temperature: feels,
                  feelsLike: feels, precipProbability: pop, precipitation: 0, condition: Condition(code: code, isDay: isDay),
                  windSpeed: wind, windGusts: wind, uvIndex: uv, visibilityMeters: 20_000, dewPoint: 45)
    }

    private func activity(_ id: String) -> Activity {
        Activity.all.first { $0.id == id }!
    }

    func testActivityScores() {
        XCTAssertEqual(Set(Activity.all.map(\.id)).count, Activity.all.count)
        XCTAssertGreaterThanOrEqual(Activity.all.count, 24)

        let run = activity("run")
        XCTAssertGreaterThanOrEqual(ActivityPlanner.score(run, hour: hour(0, feels: 48), units: .imperial).score, 90)
        XCTAssertEqual(ActivityPlanner.score(run, hour: hour(0, code: 95), units: .imperial).score, 0)
        XCTAssertEqual(ActivityPlanner.score(run, hour: hour(0, isDay: false), units: .imperial).limit, "After dark")
        // A run on a mild 62°F day is fine: how warm running makes you changes clothing, not the score.
        XCTAssertGreaterThanOrEqual(ActivityPlanner.score(run, hour: hour(0, feels: 62), units: .imperial).score, 85)
        let hot = ActivityPlanner.score(run, hour: hour(0, feels: 88), units: .imperial)
        XCTAssertLessThan(hot.score, 30)
        XCTAssertEqual(hot.limit, "Too hot")
        let wet = ActivityPlanner.score(activity("picnic"), hour: hour(0, feels: 72, pop: 90), units: .imperial)
        XCTAssertLessThan(wet.score, 20)
        XCTAssertEqual(wet.limit, "Rain likely")
        XCTAssertEqual(ActivityPlanner.score(activity("paddle"), hour: hour(0, feels: 74, wind: 20), units: .imperial).limit, "Too windy")

        // Same weather in metric units scores the same.
        let metric = ActivityPlanner.score(run, hour: hour(0, feels: 9, wind: 6), units: .metric)
        XCTAssertGreaterThanOrEqual(metric.score, 90)

        let stars = activity("stars")
        XCTAssertEqual(ActivityPlanner.score(stars, hour: hour(0, feels: 70), units: .imperial).score, 0)
        XCTAssertGreaterThanOrEqual(ActivityPlanner.score(stars, hour: hour(0, feels: 70, isDay: false), units: .imperial).score, 90)
        XCTAssertLessThan(ActivityPlanner.score(stars, hour: hour(0, feels: 70, code: 3, isDay: false), units: .imperial).score, 30)

        let ski = activity("ski")
        XCTAssertGreaterThanOrEqual(ActivityPlanner.score(ski, hour: hour(0, feels: 20, pop: 80, code: 73), units: .imperial).score, 80)
        XCTAssertLessThan(ActivityPlanner.score(ski, hour: hour(0, feels: 60), units: .imperial).score, 20)
    }

    func testActivityWindows() {
        func item(_ offset: Int, _ score: Double) -> ActivityPlanner.HourScore {
            ActivityPlanner.HourScore(time: Date(timeIntervalSince1970: 1_800_000_000 + Double(offset) * 3600), score: score, limit: nil)
        }
        let scores = [item(0, 20), item(1, 70), item(2, 90), item(3, 80), item(4, 30), item(5, 66), item(6, 10), item(7, 95)]
        let windows = ActivityPlanner.windows(from: scores)
        XCTAssertEqual(windows.count, 3)
        XCTAssertEqual(windows[0].start, scores[1].time)
        XCTAssertEqual(windows[0].end, scores[3].time.addingTimeInterval(3600))
        XCTAssertEqual(windows[0].score, 80)
        XCTAssertEqual(windows[2].score, 95)
        XCTAssertEqual(ActivityPlanner.windows(from: scores, limit: 1).first?.score, 95)
        XCTAssertTrue(ActivityPlanner.windows(from: [item(0, 10), item(1, 40)]).isEmpty)
        // With a calendar, a good stretch stops at midnight (hour 16 here is midnight in UTC-8... the day changes after item 15).
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: -28_800)!
        let overnight = (20..<28).map { item($0, 90) }
        let split = ActivityPlanner.windows(from: overnight, calendar: calendar)
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(split[0].end, split[1].start)
        XCTAssertEqual(ActivityPlanner.windows(from: overnight).count, 1)
        XCTAssertNotNil(ActivityPlanner.caveat(for: Activity.all.first { $0.id == "ski" }!))
        XCTAssertNil(ActivityPlanner.caveat(for: Activity.all.first { $0.id == "walk" }!))
        XCTAssertEqual(ActivityPlanner.rating(90), "Great")
        XCTAssertEqual(ActivityPlanner.rating(82), "Good")
        XCTAssertEqual(ActivityPlanner.rating(50), "Fair")
    }

    func testOutfits() {
        let walk = activity("walk")
        let cold = ActivityPlanner.outfit(for: walk, hour: hour(0, feels: 28, pop: 80, wind: 22, code: 63), units: .imperial)
        XCTAssertTrue(cold.contains("Warm coat, hat and gloves"))
        XCTAssertTrue(cold.contains("Rain jacket and shoes that can get wet"))
        XCTAssertTrue(cold.contains("Windproof jacket"))
        let sunny = ActivityPlanner.outfit(for: activity("beach"), hour: hour(0, feels: 84, uv: 9), units: .imperial)
        XCTAssertTrue(sunny.contains("Light, breathable top and shorts"))
        XCTAssertTrue(sunny.contains("Sunscreen, sunglasses and a hat"))
        XCTAssertTrue(sunny.contains("Swimsuit and towel"))
        // Running feels warmer than walking in the same air.
        XCTAssertNotEqual(ActivityPlanner.outfit(for: activity("run"), hour: hour(0, feels: 40), units: .imperial).first,
                          ActivityPlanner.outfit(for: walk, hour: hour(0, feels: 40), units: .imperial).first)
        let night = ActivityPlanner.outfit(for: activity("dog"), hour: hour(0, feels: 55, isDay: false), units: .imperial)
        XCTAssertTrue(night.contains("A light or something reflective"))
    }

    func testWeekAndYesterday() throws {
        // Two days of hours, starting at local midnight: good running weather in the mornings only.
        var hours: [HourPoint] = []
        for i in 0..<48 {
            let h = i % 24
            hours.append(hour(i, feels: (6...10).contains(h) ? 50 : 95, isDay: (6...18).contains(h)))
        }
        let start = hours[0].time
        let current = CurrentWeather(time: start, temperature: 60, feelsLike: 60, humidity: 50, precipitation: 0,
                                     condition: Condition(code: 0, isDay: false), cloudCover: 0, pressureHPa: 1015,
                                     windSpeed: 3, windDirection: 0, windGusts: 3)
        let weather = Weather(current: current, minutely: [], hourly: hours, daily: [],
                              timeZone: TimeZone(secondsFromGMT: -28_800)!, air: nil, alerts: [], fetchedAt: start)
        let week = ActivityPlanner.week(activity("run"), weather: weather, units: .imperial)
        XCTAssertEqual(week.count, 2)
        XCTAssertEqual(week[0].window?.start, hours[6].time)
        XCTAssertEqual(week[0].window?.end, hours[10].time.addingTimeInterval(3600))
        XCTAssertEqual(week[1].window?.start, hours[30].time)

        // A feed that starts yesterday: today is split from yesterday.
        let json = """
        {"utc_offset_seconds":0,"timezone":"UTC",
         "current":{"time":1800100000,"temperature_2m":10,"weather_code":0,"is_day":1},
         "minutely_15":{"time":[1800010000,1800099900,1800100800],"precipitation":[1.0,0.0,0.0]},
         "hourly":{"time":[1800097200,1800100800],"temperature_2m":[9,10],"apparent_temperature":[8,9],
                   "precipitation_probability":[0,0],"precipitation":[0,0],"weather_code":[0,0],
                   "wind_speed_10m":[5,5],"wind_gusts_10m":[8,8],"uv_index":[1,2],"visibility":[20000,20000],
                   "dew_point_2m":[4,4],"is_day":[1,1],"snowfall":[0,0.7]},
         "daily":{"time":[1799971200,1800057600,1800144000],"weather_code":[3,0,71],"temperature_2m_max":[4,12,13],
                  "temperature_2m_min":[1,6,7],"sunrise":[1,2,3],"sunset":[4,5,6],"uv_index_max":[1,2,3],
                  "precipitation_sum":[0,0,2],"precipitation_probability_max":[0,0,80],"wind_speed_10m_max":[5,6,7],
                  "snowfall_sum":[0,0,3.5]}}
        """
        let decoded = try JSONDecoder().decode(OMForecast.self, from: Data(json.utf8)).toWeather(air: nil, alerts: [])
        XCTAssertEqual(decoded.yesterday?.high, 4)
        XCTAssertEqual(decoded.today?.high, 12)
        XCTAssertEqual(decoded.daily.count, 2)
        XCTAssertEqual(decoded.daily.last?.snowSum, 3.5)
        XCTAssertEqual(decoded.minutely.count, 2, "15-minute steps from before now are dropped")
        XCTAssertEqual(decoded.hourly.last?.snowfall, 0.7)
        XCTAssertTrue(FrogBrain.line(for: decoded, units: .metric).contains("8° warmer than yesterday"))
        XCTAssertEqual(Fmt.windWord(10, units: .imperial), "Gentle breeze")
        XCTAssertEqual(Fmt.windWord(10, units: .metric), "Light breeze")
    }

    func testBriefingAndHourMood() {
        let day = DayPoint(date: Date(timeIntervalSince1970: 1_800_000_000), condition: Condition(code: 61, isDay: true),
                           high: 61.4, low: 48.2, sunrise: Date(), sunset: Date(), uvMax: 3, precipSum: 0.2,
                           precipProbability: 70, windMax: 10)
        XCTAssertEqual(Briefing.text(for: day, units: .imperial), "Light rain. High 61°, low 48°. Rain likely (70%).")
        var snowy = day
        snowy.snowSum = 2
        XCTAssertTrue(Briefing.text(for: snowy, units: .metric).contains("Snow: 2.0 cm."))

        XCTAssertEqual(FrogBrain.mood(for: hour(0, feels: 60, code: 73), units: .imperial), .snowy)
        XCTAssertEqual(FrogBrain.mood(for: hour(0, feels: 60, isDay: false), units: .imperial), .clearNight)
        let zone = TimeZone(secondsFromGMT: 0)!
        XCTAssertTrue(FrogBrain.line(for: hour(0, feels: 60, pop: 40, code: 61), in: zone).hasSuffix("light rain, 40% chance of rain."))
    }

    func testLandscapeSlots() {
        for count in 2...4 {
            let slots = LandscapeView.slots(for: count)
            XCTAssertEqual(slots.count, count)
            // Nearest first: each one further back and smaller than the one before.
            for i in 1..<slots.count {
                XCTAssertLessThan(slots[i].depth, slots[i - 1].depth)
                XCTAssertLessThan(slots[i].size, slots[i - 1].size)
            }
        }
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
