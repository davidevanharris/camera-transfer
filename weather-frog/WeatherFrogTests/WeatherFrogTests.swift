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
                       "Rain starting in about 30 minutes.")
        XCTAssertEqual(FrogBrain.rainSentence(for: makeWeather(code: 63, minutely: [0.04, 0.01, 0, 0])),
                       "Rain stopping in about 30 minutes.")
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

    // MARK: Who appears

    func testDayNumber() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let morning = Date(timeIntervalSince1970: 20_802 * 86_400 + 9 * 3_600)
        XCTAssertEqual(DailyScene.dayNumber(for: morning, calendar: utc), 20_802)
        var west = utc
        west.timeZone = TimeZone(secondsFromGMT: -8 * 3_600)!
        let earlyUTC = Date(timeIntervalSince1970: 20_802 * 86_400 + 3 * 3_600)
        XCTAssertEqual(DailyScene.dayNumber(for: earlyUTC, calendar: west), 20_801, "local day, not UTC day")
    }

    func testDailySceneArithmetic() {
        // The same numbers the web app computes (mulberry32 seeded with day + 4242, first draw).
        XCTAssertEqual(DailyScene.draw(day: 20_800), 0.028446013340726495, accuracy: 1e-12)
        XCTAssertEqual(DailyScene.draw(day: 20_803), 0.5253172644879669, accuracy: 1e-12)
        XCTAssertEqual(DailyScene.draw(day: 20_805), 0.7130720166023821, accuracy: 1e-12)
        XCTAssertEqual(DailyScene.draw(day: 20_820), 0.765625104540959, accuracy: 1e-12)
        XCTAssertEqual((20_800...20_805).map { DailyScene.landscapeIndex(day: $0) }, [0, 7, 13, 3, 16, 10])
        XCTAssertEqual(Set(DailyScene.perm), Set(0..<20), "every landscape takes a turn")

        // Synthetic landscapes, so this part does not need the bundled files.
        let five = Landscape(id: "five", animals: ["a", "b", "c", "d", "e"])
        XCTAssertEqual(DailyScene.animalIDs(day: 20_800, landscape: five), ["a"])               // draw 0.03 -> 1, start 1040 % 5 = 0
        XCTAssertEqual(DailyScene.animalIDs(day: 20_803, landscape: five), ["a", "b"])          // draw 0.53 -> 2
        XCTAssertEqual(DailyScene.animalIDs(day: 20_820, landscape: five), ["b", "c", "d"])     // draw 0.77 -> 3, start 1041 % 5 = 1
        let two = Landscape(id: "two", animals: ["x", "y"])
        XCTAssertEqual(DailyScene.animalIDs(day: 20_820, landscape: two), ["y", "x"], "never more than the members, wrapping round")
        XCTAssertTrue(DailyScene.animalIDs(day: 20_820, landscape: Landscape(id: "none")).isEmpty)
        for day in 20_000..<20_400 {
            let count = DailyScene.animalIDs(day: day, landscape: five).count
            XCTAssertTrue((1...3).contains(count), "day \(day)")
        }
        // Days before 1970 do not crash.
        XCTAssertTrue((0..<20).contains(DailyScene.landscapeIndex(day: -7)))
    }

    /// The table the web app must match (see the report).
    func testDailySceneMatchesWebApp() throws {
        let landscapes = AnimalLibrary.landscapes
        try XCTSkipIf(landscapes.count != 20, "landscapes.json is not in this test bundle")
        let expected: [(Int, String, [String])] = [
            (20_800, "choco", ["glass-manduriacu"]),
            (20_801, "patagonia", ["capy-mara"]),
            (20_802, "roundisland", ["snake-roundisland"]),
            (20_803, "eucalypt", ["koala-nsw", "koala-qld"]),
            (20_804, "costarica", ["bluesided"]),
            (20_805, "thai", ["bat-painted", "snake-kingcobra"]),
        ]
        for (day, landscape, ids) in expected {
            let land = try XCTUnwrap(DailyScene.landscape(day: day, from: landscapes))
            XCTAssertEqual(land.id, landscape, "day \(day)")
            XCTAssertEqual(DailyScene.animals(day: day, landscape: land).map(\.id), ids, "day \(day)")
        }
    }

    // MARK: Data

    func testBundledAnimalsAndLandscapes() throws {
        let animals = AnimalLibrary.all
        let landscapes = AnimalLibrary.landscapes
        try XCTSkipIf(animals.isEmpty || landscapes.isEmpty, "the JSON files are not in this test bundle")
        XCTAssertEqual(animals.count, 32)
        XCTAssertEqual(landscapes.count, 20)
        XCTAssertEqual(Set(animals.map(\.id)).count, animals.count, "ids are unique")
        let landIDs = Set(landscapes.map(\.id))
        for animal in animals {
            XCTAssertFalse(animal.common.isEmpty, animal.id)
            XCTAssertFalse(animal.latin.isEmpty, animal.id)
            XCTAssertTrue(landIDs.contains(animal.landscape), animal.id)
            XCTAssertTrue(["NT", "VU", "EN", "CR", "EW"].contains(animal.status), animal.id)
            XCTAssertTrue(["main", "one of several", "not a main threat", "unclear"].contains(animal.climate), animal.id)
            XCTAssertNotNil(MoveStyle(rawValue: animal.move), animal.id)
            XCTAssertEqual(animal.behaviours.count, 6, animal.id)
            XCTAssertFalse(animal.homeSentence.isEmpty, animal.id)
            // The card's short sentence: our own words, short enough for a young reader, never a quote.
            XCTAssertFalse(animal.kidSentence.isEmpty, animal.id)
            XCTAssertLessThanOrEqual(animal.kidSentence.split(separator: " ").count, 15, animal.id)
            XCTAssertFalse(animal.kidSentence.contains("\u{201C}") || animal.kidSentence.contains("\""), animal.id)
            XCTAssertTrue(animal.homeSentence.contains(animal.quote), "the quote is inside the sentence: \(animal.id)")
            XCTAssertFalse(animal.quote.isEmpty, animal.id)
            XCTAssertLessThan(animal.quote.split(separator: " ").count, 15, "the quote is under 15 words: \(animal.id)")
            XCTAssertFalse(animal.quoteSource.isEmpty, animal.id)
            // Learn more is at most 75 words.
            let words = animal.learnMore.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
            XCTAssertGreaterThan(words, 0, animal.id)
            XCTAssertLessThanOrEqual(words, 75, animal.id)
            for cell in 0..<6 {
                XCTAssertNotNil(animal.behaviourLabel(cell), "\(animal.id) cell \(cell)")
            }
        }
        for land in landscapes {
            XCTAssertEqual(land.spots.count, 4, land.id)
            XCTAssertTrue(land.spots.allSatisfy { (0...1).contains($0.x) && !$0.name.isEmpty }, land.id)
            XCTAssertFalse(land.title.isEmpty, land.id)
            XCTAssertEqual(AnimalLibrary.members(of: land).count, land.animals.count, "every listed animal exists: \(land.id)")
        }
        // Every animal appears in some landscape.
        let listed = Set(landscapes.flatMap(\.animals))
        XCTAssertEqual(listed, Set(animals.map(\.id)))
    }

    func testDecodingToleratesMissingKeys() {
        let json = #"[{"id":"x","common":"Test frog"},{"common":"no id"},{"id":"y","status":"EN","behaviours":"not a list","photos":null,"sources":[{"url":"https://example.org"}]}]"#
        let animals = AnimalLibrary.decodeAnimals(Data(json.utf8))
        XCTAssertEqual(animals.map(\.id), ["x", "y"], "an animal without an id is skipped")
        XCTAssertEqual(animals[0].common, "Test frog")
        XCTAssertEqual(animals[0].latin, "")
        XCTAssertNil(animals[0].indigenous)
        XCTAssertTrue(animals[1].behaviours.isEmpty)
        XCTAssertTrue(animals[1].photos.isEmpty)
        XCTAssertEqual(animals[1].sources.first?.url, "https://example.org")
        XCTAssertEqual(animals[1].sources.first?.title, "")
        XCTAssertEqual(animals[1].moveStyle, .walk, "an unknown way of moving falls back to walking")
        XCTAssertTrue(AnimalLibrary.decodeAnimals(Data("nonsense".utf8)).isEmpty)

        let lands = AnimalLibrary.decodeLandscapes(Data(#"[{"id":"l","spots":[{"name":"a creek","x":0.3},{"x":7}]}]"#.utf8))
        XCTAssertEqual(lands.first?.spots.count, 2)
        XCTAssertEqual(lands.first?.spots.last?.x, 1, "x is kept between 0 and 1")
        XCTAssertTrue(lands.first?.animals.isEmpty ?? false)
    }

    func testStatusWording() {
        XCTAssertEqual(AnimalStatus.kidLine("NT"), "This animal could be in danger soon if things don't change.")
        XCTAssertEqual(AnimalStatus.kidLine("VU"), "This animal has a high chance of disappearing from the wild.")
        XCTAssertEqual(AnimalStatus.kidLine("EN"), "This animal has a very high chance of disappearing from the wild.")
        XCTAssertEqual(AnimalStatus.kidLine("CR"), "This animal is in the most danger of disappearing from the wild.")
        XCTAssertEqual(AnimalStatus.kidLine("EW"), "This animal no longer lives free in nature. It lives only in places where people care for it.")
        XCTAssertEqual(AnimalStatus.climateLine("main"), "Climate change is one of the main dangers for this animal.")
        XCTAssertEqual(AnimalStatus.climateLine("one of several"), "Climate change is one of several dangers for this animal.")
        XCTAssertEqual(AnimalStatus.climateLine("not a main threat"), "Climate change is not the main danger for this animal. The bigger problems are described above.")
        XCTAssertEqual(AnimalStatus.climateLine("unclear"), "Scientists are still studying how climate change affects this animal.")
        XCTAssertEqual(["NT", "VU", "EN", "CR", "EW"].map { AnimalStatus.dots($0) }, [1, 2, 3, 4, 5])
        XCTAssertEqual(AnimalStatus.name("CR"), "Critically Endangered")
        let labelled = Animal(id: "a", status: "EN", statusLabel: "Scientists recommend Endangered. Not yet officially listed.")
        XCTAssertEqual(labelled.statusText, "Scientists recommend Endangered. Not yet officially listed.")
        XCTAssertEqual(Animal(id: "b", status: "VU").statusText, "Vulnerable")
        XCTAssertEqual(AnimalStatus.shortLabel("hopping, mid-leap with legs stretched (movement frame 1)"), "Hopping")
        XCTAssertEqual(AnimalStatus.shortLabel("sitting on a broad green leaf"), "Sitting on a broad green leaf")
        XCTAssertEqual(AnimalStatus.shortLabel("  "), "")
        XCTAssertEqual(AnimalStatus.actions.count, 3)
        XCTAssertEqual(SettingsView.metCount(["koala-nsw", "an-old-id"], library: [Animal(id: "koala-nsw"), Animal(id: "koala-qld")]), 1)
    }

    func testSceneSummaryAndWording() {
        let frog = Animal(id: "a", kind: "Glass frog", common: "Emerald glass frog", latin: "Espadarana prosoblepon")
        let koala = Animal(id: "b", kind: "Koala", common: "Koala", latin: "Phascolarctos cinereus")
        let land = Landscape(id: "l", title: "Gum tree forest, Australia")
        XCTAssertEqual(LandscapeView.summary(landscape: land, animals: [frog, koala]),
                       "Today's animals live here: Gum tree forest, Australia. 2 animals: Emerald glass frog, Koala.")
        XCTAssertEqual(LandscapeView.summary(landscape: nil, animals: []), "No animals right now.")
        XCTAssertEqual(Fmt.compassWord(45), "northeast")
        XCTAssertEqual(Fmt.compassWord(350), "north")
        XCTAssertEqual(Condition(code: 3, isDay: true).title, "Cloudy")
    }

    // MARK: The behaviour loop

    private func member(_ id: String, move: MoveStyle = .walk, index: Int = 0, size: Int = 1,
                        leader: String? = nil, homeX: Double = 0.4) -> SceneMember {
        SceneMember(id: id, move: move, leaderID: leader ?? id, leaderMove: move, index: index, groupSize: size,
                    homeX: homeX, low: 0.1, high: 0.7, spacing: 0.12, depth: 1, size: 150)
    }

    func testChoreographyStaysInBounds() {
        for move in MoveStyle.allCases {
            for mood in FrogMood.allCases {
                let m = member("animal-\(move.rawValue)", move: move)
                var step = 0.0
                while step < 400 {
                    let s = AnimalChoreography.state(for: m, mood: mood, time: step, command: nil)
                    XCTAssertTrue((0...1).contains(s.x), "\(move) \(mood) x \(s.x)")
                    XCTAssertTrue((0...9).contains(s.cell), "\(move) \(mood) cell \(s.cell)")
                    XCTAssertGreaterThanOrEqual(s.lift, 0)
                    XCTAssertLessThanOrEqual(s.lift, 1)
                    if let drop = s.accessoryDrop {
                        XCTAssertTrue((0...1).contains(drop))
                        XCTAssertNotNil(mood.accessory, "no accessory falls in weather without one")
                    }
                    if s.resting {
                        XCTAssertEqual(s.cell, mood.restingCell)
                    } else {
                        XCTAssertTrue((1...5).contains(s.cell), "activities use the natural pictures")
                    }
                    step += 0.37
                }
            }
        }
        // Same input, same answer.
        XCTAssertEqual(AnimalChoreography.state(for: member("koala-nsw"), mood: .rainy, time: 123.4, command: nil),
                       AnimalChoreography.state(for: member("koala-nsw"), mood: .rainy, time: 123.4, command: nil))
    }

    func testRestingCells() {
        XCTAssertEqual(FrogMood.sunny.restingCell, 6)
        XCTAssertEqual(FrogMood.hot.restingCell, 6)
        XCTAssertEqual(FrogMood.rainy.restingCell, 7)
        XCTAssertEqual(FrogMood.stormy.restingCell, 7)
        XCTAssertEqual(FrogMood.snowy.restingCell, 8)
        XCTAssertEqual(FrogMood.cold.restingCell, 8)
        XCTAssertEqual(FrogMood.clearNight.restingCell, 9)
        XCTAssertEqual(FrogMood.cloudy.restingCell, 0)
        XCTAssertEqual(FrogMood.foggy.restingCell, 0)
        XCTAssertEqual(FrogMood.windy.restingCell, 0)
        XCTAssertNil(FrogMood.windy.accessory)
        XCTAssertEqual(FrogMood.clearNight.accessory, .nightcap)
        // At the very start every animal rests.
        let s = AnimalChoreography.state(for: member("a"), mood: .sunny, time: 0, command: nil)
        XCTAssertTrue(s.resting)
        XCTAssertEqual(s.cell, 6)
        XCTAssertEqual(s.x, 0.4, accuracy: 1e-9)
    }

    func testChoreographyMovesAndMirrors() {
        // Over a few minutes each animal travels, eats and does its special thing.
        let m = member("glass-manduriacu", move: .hop)
        var cells = Set<Int>()
        var leftward = 0
        var rightward = 0
        var previous = AnimalChoreography.state(for: m, mood: .cloudy, time: 0, command: nil)
        var step = 0.05
        while step < 600 {
            let s = AnimalChoreography.state(for: m, mood: .cloudy, time: step, command: nil)
            cells.insert(s.cell)
            if s.cell == 1 || s.cell == 2 {
                XCTAssertFalse(s.resting)
                if s.x < previous.x - 1e-6 { leftward += 1; XCTAssertTrue(s.mirrored, "faces left when travelling left") }
                if s.x > previous.x + 1e-6 { rightward += 1; XCTAssertFalse(s.mirrored, "faces right when travelling right") }
            } else {
                XCTAssertFalse(s.mirrored)
            }
            previous = s
            step += 0.05
        }
        XCTAssertTrue(cells.isSuperset(of: [0, 1, 2, 3, 4]), "\(cells)")
        XCTAssertGreaterThan(leftward + rightward, 0)
        // Travel alternates the two movement pictures about three times a second.
        let t = AnimalChoreography.travelling(from: 0.2, to: 0.6, move: .walk, progress: 0.5, local: 0.1, duration: 4, drop: nil)
        let u = AnimalChoreography.travelling(from: 0.2, to: 0.6, move: .walk, progress: 0.55, local: 0.4, duration: 4, drop: nil)
        XCTAssertEqual(t.cell, 1)
        XCTAssertEqual(u.cell, 2)
        XCTAssertFalse(t.mirrored)
        XCTAssertTrue(AnimalChoreography.travelling(from: 0.6, to: 0.2, move: .walk, progress: 0.5, local: 0.1, duration: 4, drop: nil).mirrored)
        // Fliers lift off, hoppers hop a little, walkers stay on the ground.
        XCTAssertGreaterThan(AnimalChoreography.travelling(from: 0.2, to: 0.6, move: .fly, progress: 0.5, local: 1, duration: 4, drop: nil).lift, 0.5)
        XCTAssertEqual(AnimalChoreography.travelling(from: 0.2, to: 0.6, move: .walk, progress: 0.5, local: 1, duration: 4, drop: nil).lift, 0)
        XCTAssertLessThan(MoveStyle.run.naturalDuration, MoveStyle.walk.naturalDuration, "runners are quicker")
    }

    func testNightSleepAndAccessoryDrop() {
        let m = member("koala-qld", move: .climb)
        var slept = false
        var dropped = false
        var step = 0.0
        while step < 600 {
            let s = AnimalChoreography.state(for: m, mood: .clearNight, time: step, command: nil)
            if s.cell == 5 { slept = true }
            if s.resting { XCTAssertEqual(s.cell, 9) }
            if s.accessoryDrop != nil { dropped = true }
            step += 0.25
        }
        XCTAssertTrue(slept, "every third activity at night is sleep")
        XCTAssertTrue(dropped, "the nightcap falls off when the animal gets up")
        // No accessory in cloudy weather.
        step = 0
        while step < 300 {
            XCTAssertNil(AnimalChoreography.state(for: m, mood: .cloudy, time: step, command: nil).accessoryDrop)
            step += 0.5
        }
    }

    func testCommandSendsEveryoneToTheSpot() {
        let spots: [Double] = [0.125, 0.375, 0.625, 0.875]
        let group = [member("koala-nsw", move: .climb, index: 0, size: 3),
                     member("koala-qld", move: .climb, index: 1, size: 3, leader: "koala-nsw"),
                     member("koala-vic", move: .climb, index: 2, size: 3, leader: "koala-nsw")]
        let loner = SceneMember(id: "bat-flyingfox", move: .fly, leaderID: "bat-flyingfox", leaderMove: .fly, index: 0, groupSize: 1,
                                homeX: 0.8, low: 0.08, high: 0.92, spacing: 0.15, depth: 0.5, size: 110)
        for (index, x) in spots.enumerated() {
            let command = SceneCommand(spot: index, x: x, issuedAt: 30)
            // Just after arriving, while doing the spot's action (at night spot 4 means a 10-second sleep).
            let lonerFrom = AnimalChoreography.state(id: loner.leaderID, move: loner.leaderMove, mood: .clearNight, time: 30, command: nil,
                                                     homeX: loner.homeX, low: loner.low, high: loner.high).x
            let lonerArrive = 30 + AnimalChoreography.travelTime(from: lonerFrom, to: x, move: .fly)
            let lonerState = AnimalChoreography.state(for: loner, mood: .clearNight, time: lonerArrive + 0.3, command: command)
            XCTAssertEqual(lonerState.x, x, accuracy: 1e-9, "spot \(index)")

            let leader = group[0]
            let from = AnimalChoreography.state(id: leader.leaderID, move: leader.leaderMove, mood: .clearNight, time: 30, command: nil,
                                                homeX: leader.homeX, low: leader.low, high: leader.high).x
            let target = min(max(x, leader.low), leader.high)
            let arrive = 30 + AnimalChoreography.travelTime(from: from, to: target, move: .climb)
            // Followers trail by half a second each, so look at each one that much later.
            let positions = group.map { AnimalChoreography.state(for: $0, mood: .clearNight, time: arrive + 0.3 + 0.5 * Double($0.index), command: command).x }
            XCTAssertEqual(positions[0], target, accuracy: 1e-9, "spot \(index)")
            // Side by side, not on top of each other.
            XCTAssertEqual(positions[1] - positions[0], 0.12, accuracy: 1e-9)
            XCTAssertEqual(positions[2] - positions[1], 0.12, accuracy: 1e-9)
            XCTAssertTrue(positions.allSatisfy { (0...1).contains($0) })
        }
        // While travelling every animal uses the movement pictures, followers half a second behind.
        let command = SceneCommand(spot: 3, x: 0.875, issuedAt: 1)
        let early = AnimalChoreography.state(for: group[0], mood: .cloudy, time: 2, command: command)
        XCTAssertTrue(early.cell == 1 || early.cell == 2)
        XCTAssertFalse(early.mirrored, "going right")
        let follower = AnimalChoreography.state(for: group[1], mood: .cloudy, time: 2, command: command)
        let leaderBefore = AnimalChoreography.state(for: group[0], mood: .cloudy, time: 1.5, command: command)
        XCTAssertEqual(follower.x, leaderBefore.x + 0.12, accuracy: 1e-9)
        // Spot actions: 1 special, 2 eat, 4 rest by day.
        let arrived = 1 + AnimalChoreography.travelTime(from: 0.4, to: 0.7, move: .climb) + 0.5
        XCTAssertEqual(AnimalChoreography.state(for: group[0], mood: .cloudy, time: arrived, command: SceneCommand(spot: 0, x: 0.875, issuedAt: 1)).cell, 4)
        XCTAssertEqual(AnimalChoreography.state(for: group[0], mood: .cloudy, time: arrived, command: SceneCommand(spot: 1, x: 0.875, issuedAt: 1)).cell, 3)
        XCTAssertTrue(AnimalChoreography.state(for: group[0], mood: .cloudy, time: arrived, command: SceneCommand(spot: 3, x: 0.875, issuedAt: 1)).resting)
    }

    func testFrozenScene() {
        XCTAssertTrue(AnimalChoreography.isFrozen(speed: 0, calm: false, reduceMotion: false))
        XCTAssertTrue(AnimalChoreography.isFrozen(speed: 1, calm: true, reduceMotion: false))
        XCTAssertTrue(AnimalChoreography.isFrozen(speed: 1, calm: false, reduceMotion: true))
        XCTAssertFalse(AnimalChoreography.isFrozen(speed: 1, calm: false, reduceMotion: false))
        let m = member("a", index: 1, size: 2, leader: "b")
        let still = AnimalChoreography.frozenState(for: m, mood: .snowy, command: nil)
        XCTAssertTrue(still.resting)
        XCTAssertEqual(still.cell, 8)
        XCTAssertEqual(still.lift, 0)
        XCTAssertNil(still.accessoryDrop)
        XCTAssertEqual(still.x, 0.52, accuracy: 1e-9)
        let sent = AnimalChoreography.frozenState(for: m, mood: .snowy, command: SceneCommand(spot: 0, x: 0.6, issuedAt: 0))
        XCTAssertEqual(sent.x, 0.72, accuracy: 1e-9, "beside the leader at the spot")
    }

    func testSceneMembers() {
        let koalas = [Animal(id: "k1", kind: "Koala", move: "climb"), Animal(id: "bat", kind: "Bat", move: "fly"),
                      Animal(id: "k2", kind: "Koala", move: "climb")]
        let members = AnimalChoreography.members(for: koalas)
        XCTAssertEqual(members.map(\.id), ["k1", "k2", "bat"], "same kinds together")
        XCTAssertEqual(members[1].leaderID, "k1")
        XCTAssertEqual(members[1].index, 1)
        XCTAssertEqual(members[2].groupSize, 1)
        XCTAssertGreaterThan(members[0].depth, members[2].depth)
        for m in members {
            XCTAssertLessThanOrEqual(m.low, m.high)
            // The whole group fits in the scene.
            XCTAssertLessThanOrEqual(m.high + m.spacing * Double(m.groupSize - 1), 1)
            // Neighbours do not stand on top of each other.
            if m.groupSize > 1 { XCTAssertGreaterThan(m.spacing * 430, m.size * 0.8) }
        }
        // Different "Wildcard" animals are different species and move on their own.
        let guests = AnimalChoreography.members(for: [Animal(id: "golden", kind: "Wildcard"), Animal(id: "harlequin", kind: "Wildcard")])
        XCTAssertEqual(guests.map(\.groupSize), [1, 1])
        XCTAssertTrue(AnimalChoreography.members(for: []).isEmpty)
    }

    func testVisibilityUsesTheFeedsOwnUnit() {
        // Imperial forecasts give visibility in feet, metric ones in meters.
        XCTAssertEqual(Fmt.visibility(5280 * 2.5, units: .imperial), "2.5 mi")
        XCTAssertEqual(Fmt.visibility(57_086, units: .imperial), "10+ mi")
        XCTAssertEqual(Fmt.visibility(5_000, units: .metric), "5.0 km")
        XCTAssertEqual(Fmt.visibility(24_000, units: .metric), "16+ km")
    }

    func testHowItFeelsComesBeforeWind() {
        let clear = Condition(code: 0, isDay: true)
        // Bitterly cold and windy: the cold is the news.
        XCTAssertEqual(FrogBrain.mood(condition: clear, temperature: -4, wind: 30, units: .imperial), .cold)
        XCTAssertEqual(FrogBrain.mood(condition: clear, temperature: 95, wind: 30, units: .imperial), .hot)
        XCTAssertEqual(FrogBrain.mood(condition: clear, temperature: 60, wind: 30, units: .imperial), .windy)
    }

    func testFreezingRainIsNotOrdinaryRain() {
        for code in [56, 57, 66, 67] { XCTAssertTrue(Condition(code: code, isDay: true).isFreezing) }
        for code in [51, 61, 63, 80, 71, 95] { XCTAssertFalse(Condition(code: code, isDay: true).isFreezing) }
        let walk = activity("walk")
        let icy = ActivityPlanner.outfit(for: walk, hour: hour(0, feels: 30, pop: 90, code: 66), units: .imperial)
        XCTAssertTrue(icy.contains("Waterproof jacket and boots with a good grip"))
        let hot = ActivityPlanner.outfit(for: walk, hour: hour(0, feels: 98, code: 0), units: .imperial)
        XCTAssertTrue(hot.contains("Water to drink"))
    }

    func testPolarDaysHaveNoSunTimes() {
        let midnight = Date(timeIntervalSince1970: 1_800_000_000)
        var day = DayPoint(date: midnight, condition: Condition(code: 0, isDay: true), high: 0, low: 0,
                           sunrise: midnight, sunset: midnight, uvMax: 0, precipSum: 0, precipProbability: 0, windMax: 0)
        XCTAssertFalse(day.hasSunTimes)
        day.sunset = midnight.addingTimeInterval(8 * 3600)
        XCTAssertTrue(day.hasSunTimes)
    }

    func testGrownUpGate() {
        let problem = GrownUpGate.Problem(a: 7, b: 6)
        XCTAssertEqual(problem.question, "What is seven times six?")
        XCTAssertEqual(GrownUpGate.Problem(a: 23, b: 7).question, "What is twenty-three times seven?")
        XCTAssertTrue(GrownUpGate.check("42", for: problem))
        XCTAssertTrue(GrownUpGate.check(" 42 ", for: problem))
        XCTAssertFalse(GrownUpGate.check("41", for: problem))
        XCTAssertFalse(GrownUpGate.check("", for: problem))
        XCTAssertFalse(GrownUpGate.check("forty-two", for: problem))
        XCTAssertFalse(GrownUpGate.check("42.0", for: problem))
        for _ in 0..<200 {
            let random = GrownUpGate.randomProblem()
            // Two digits times one digit, never a round ten: not a times-table fact.
            XCTAssertTrue((13...29).contains(random.a))
            XCTAssertNotEqual(random.a % 10, 0)
            XCTAssertTrue((6...9).contains(random.b))
        }
        XCTAssertEqual(GrownUpGate.wrongAnswer, "Not quite. Ask a grown-up to help.")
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
                       ["daily", "wear", "animals", "activities", "rain", "hourly", "details"])
        XCTAssertEqual(ForecastCards.defaultOrder.first, "animals")
        XCTAssertEqual(ForecastCards.title("animals"), "Meet today's animals")
        for id in ForecastCards.defaultOrder {
            XCTAssertFalse(ForecastCards.title(id).isEmpty)
        }
    }

    func testLocationIsAskedForAgainAFewTimes() {
        XCTAssertEqual(LocationManager.retryDelay(afterFailures: 1, denied: false), 3)
        XCTAssertEqual(LocationManager.retryDelay(afterFailures: 3, denied: false), 9)
        XCTAssertNil(LocationManager.retryDelay(afterFailures: 4, denied: false), "it gives up after three more tries")
        XCTAssertNil(LocationManager.retryDelay(afterFailures: 1, denied: true), "a no is a no: it never asks again")
    }

    func testAlertHeadlineUsesAChildsWords() {
        XCTAssertEqual(FrogBrain.kidAlertTopic("Hydrologic Outlook"), "flooding")
        XCTAssertEqual(FrogBrain.kidAlertTopic("Flash Flood Warning"), "flooding")
        XCTAssertEqual(FrogBrain.kidAlertTopic("Fire Weather Watch"), "wildfire danger")
        XCTAssertEqual(FrogBrain.kidAlertTopic("Wind Chill Advisory"), "very cold weather")
        XCTAssertEqual(FrogBrain.kidAlertTopic("High Wind Warning"), "strong wind")
        XCTAssertEqual(FrogBrain.kidAlertTopic("Winter Storm Watch"), "snow or ice")
        XCTAssertEqual(FrogBrain.kidAlertTopic("Ice Storm Warning"), "snow or ice")
        XCTAssertEqual(FrogBrain.kidAlertTopic("Severe Thunderstorm Warning"), "thunderstorms")
        XCTAssertNil(FrogBrain.kidAlertTopic("Special Weather Statement"))
        XCTAssertEqual(FrogBrain.kidAlertSentence(for: "Hydrologic Outlook"),
                       "There is a weather alert about flooding. Ask a grown-up to read it with you.")
        // An alert we cannot name keeps the plain sentence, and no alert is ever described as mild or severe.
        XCTAssertEqual(FrogBrain.kidAlertSentence(for: "Special Weather Statement"), FrogBrain.kidAlertLine)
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
        let kinds = ["Glass frog", "Sloth", "Koala", "Panda", "Capybara", "Bat", "Snake", "Wildcard"]
        // Subtle: at every moment, for every kind and weather, the movement stays small.
        for kind in kinds {
            for mood in FrogMood.allCases {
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
        XCTAssertEqual(Set(FrogMood.allCases.map { "\(AnimalMotion.weather(for: $0))" }).count, FrogMood.allCases.count)
        // Two animals of the same kind in the same weather still move differently, and each always the same way.
        let one = AnimalMotion.pose(kind: "Sloth", id: "sloth-brown", mood: .rainy, time: 12.5)
        let two = AnimalMotion.pose(kind: "Sloth", id: "sloth-pygmy", mood: .rainy, time: 12.5)
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(one, AnimalMotion.pose(kind: "Sloth", id: "sloth-brown", mood: .rainy, time: 12.5))
        // The same animal answers each weather differently.
        let poses = FrogMood.allCases.map { AnimalMotion.pose(kind: "Panda", id: "panda-giant", mood: $0, time: 3.3) }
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
        XCTAssertTrue(sunny.contains("Light, cool top and shorts"))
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

    func testSceneLayout() {
        // Nearer animals stand lower in the picture.
        XCTAssertGreaterThan(LandscapeView.baselineShare(depth: 1), LandscapeView.baselineShare(depth: 0.3))
        XCTAssertLessThan(LandscapeView.baselineShare(depth: 1), 1)
        XCTAssertGreaterThan(LandscapeView.baselineShare(depth: 0), 1.0 / 3, "below the empty sky third")
        XCTAssertEqual(LandscapeView.extraHeight, LandscapeView.tagRoom + LandscapeView.lineRoom + LandscapeView.sheetOverlap)
        XCTAssertEqual(AnimalPlaceholder.accessory(for: 7), .leaf)
        XCTAssertNil(AnimalPlaceholder.accessory(for: 0))
        XCTAssertGreaterThanOrEqual(SpriteStore.placeholderHue(for: "koala-nsw"), 0)
        XCTAssertLessThan(SpriteStore.placeholderHue(for: "koala-nsw"), 1)
    }

    func testSceneScript() {
        XCTAssertEqual(SceneScript.call(day: 20_000, mood: FrogMood.clearNight.rawValue, night: true, speed: 1.5, calm: false),
                       "window.WFScene && window.WFScene.set({\"day\":20000,\"mood\":\"clearNight\",\"night\":true,\"speed\":1.500,\"calm\":false,\"style\":\"storybook\"});")
        // Only a known art style reaches the page; anything else is the default.
        XCTAssertTrue(SceneScript.call(day: 1, mood: "sunny", night: false, speed: 1, calm: false, style: "clay").hasSuffix("\"style\":\"clay\"});"))
        XCTAssertTrue(SceneScript.call(day: 1, mood: "sunny", night: false, speed: 1, calm: false, style: "x\");alert(1)//").hasSuffix("\"style\":\"storybook\"});"))
        // Eight styles: "Real photos" became "Lifelike", and "Nature film" is gone.
        XCTAssertEqual(ArtStyle.allCases.count, 8)
        XCTAssertEqual(ArtStyle.photo.title, "Lifelike")
        XCTAssertNil(ArtStyle(rawValue: "nature"))
        let odd = SceneScript.call(day: 1, mood: "sun\"ny');x", night: false, speed: .nan, calm: true)
        XCTAssertTrue(odd.contains("\"mood\":\"sunnyx\""))
        XCTAssertTrue(odd.contains("\"speed\":1.000"))
        XCTAssertTrue(SceneScript.call(day: 1, mood: "", night: false, speed: 9, calm: true).contains("\"mood\":\"sunny\",\"night\":false,\"speed\":3.000,\"calm\":true"))
        XCTAssertEqual(SceneMessage.parse(["type": "animal", "id": "panda-red"]), .animal("panda-red"))
        XCTAssertEqual(SceneMessage.parse(["type": "spots", "found": [0, 2], "name": "the pond"] as [String: Any]), .spots([0, 2], "the pond"))
        XCTAssertEqual(SceneMessage.parse(["type": "ready"]), .ready)
        XCTAssertEqual(SceneMessage.parse(["type": "shown"]), .shown)
        XCTAssertNil(SceneMessage.parse("ready"))
        XCTAssertTrue(SceneScript.allowsNavigation(to: URL(fileURLWithPath: "/tmp/scene.html")))
        XCTAssertFalse(SceneScript.allowsNavigation(to: URL(string: "https://example.com")))
    }

    /// A fresh, empty settings store for one test, and a way to throw it away afterwards.
    private func scratchDefaults(_ name: String) -> (UserDefaults, () -> Void) {
        let suite = "WeatherFrogTests." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    @MainActor func testOldNatureFilmChoiceBecomesLifelike() {
        let (defaults, cleanUp) = scratchDefaults("artStyle")
        defer { cleanUp() }
        XCTAssertEqual(AppModel(defaults: defaults).artStyle, "storybook")
        defaults.set("nature", forKey: "artStyle")
        let model = AppModel(defaults: defaults)
        XCTAssertEqual(model.artStyle, "photo")
        XCTAssertEqual(ArtStyle(rawValue: model.artStyle), .photo)
        model.setArtStyle("clay")
        XCTAssertEqual(AppModel(defaults: defaults).artStyle, "clay")
    }

    @MainActor func testCurrentLocationIsRoundedAndKeptWhileNearby() throws {
        let (defaults, cleanUp) = scratchDefaults("currentLocation")
        defer { cleanUp() }
        // Lisbon is the place on screen, so nothing here asks the weather services for a forecast.
        let lisbon = Place(id: "lisbon", name: "Lisbon", region: "Portugal", latitude: 38.72, longitude: -9.13)
        defaults.set(try JSONEncoder().encode([lisbon]), forKey: "places")
        defaults.set("lisbon", forKey: "selectedID")
        let model = AppModel(defaults: defaults)
        func here() -> Place? { model.places.first { $0.id == Place.currentLocationID } }

        // About a kilometre is kept: two decimals.
        model.updateCurrentLocation(latitude: 45.52345, longitude: -122.67891, name: "Portland", region: "Oregon, United States")
        XCTAssertEqual(here()?.latitude ?? 0, 45.52, accuracy: 0.000001)
        XCTAssertEqual(here()?.longitude ?? 0, -122.68, accuracy: 0.000001)
        XCTAssertEqual(model.selectedPlace?.id, "lisbon")

        // A fix a little way off, with no name found: the same coordinates, name and forecast stay.
        model.weather[Place.currentLocationID] = makeWeather()
        model.updateCurrentLocation(latitude: 45.529, longitude: -122.684, name: LocationManager.fallbackName, region: "")
        XCTAssertEqual(here()?.latitude ?? 0, 45.52, accuracy: 0.000001)
        XCTAssertEqual(here()?.longitude ?? 0, -122.68, accuracy: 0.000001)
        XCTAssertEqual(here()?.name, "Portland")
        XCTAssertEqual(here()?.region, "Oregon, United States")
        XCTAssertNotNil(model.weather[Place.currentLocationID])

        // Somewhere else: the new place, and the old forecast is dropped.
        model.updateCurrentLocation(latitude: 39.7392, longitude: -104.9847, name: "Denver", region: "Colorado, United States")
        XCTAssertEqual(here()?.latitude ?? 0, 39.74, accuracy: 0.000001)
        XCTAssertEqual(here()?.name, "Denver")
        XCTAssertNil(model.weather[Place.currentLocationID])
        XCTAssertEqual(model.places.count, 2)
    }

    func testMostSeriousAlertComesFirst() {
        func alert(_ id: String, _ severity: String) -> WeatherAlert {
            WeatherAlert(id: id, event: id, headline: "", description: "", instruction: "", severity: severity, sender: "", expires: nil)
        }
        let sorted = WeatherService.sortedBySeverity([alert("wind", "Minor"), alert("statement", "Unknown"), alert("tornado", "Extreme"),
                                                      alert("fog", "Minor"), alert("storm", "Severe"), alert("heat", "Moderate")])
        // Alerts of the same severity keep the order the service gave them.
        XCTAssertEqual(sorted.map(\.id), ["tornado", "storm", "heat", "wind", "fog", "statement"])
        XCTAssertTrue(WeatherService.sortedBySeverity([]).isEmpty)
    }

    func testSnowIsCalledSnow() {
        let zone = TimeZone(secondsFromGMT: 0)!
        XCTAssertTrue(FrogBrain.line(for: hour(0, feels: 28, pop: 40, code: 73), in: zone).hasSuffix("40% chance of snow."))
        var day = DayPoint(date: Date(timeIntervalSince1970: 1_800_000_000), condition: Condition(code: 73, isDay: true),
                           high: 30, low: 22, sunrise: Date(), sunset: Date(), uvMax: 1, precipSum: 0,
                           precipProbability: 70, windMax: 5)
        XCTAssertTrue(Briefing.text(for: day, units: .imperial).hasSuffix(" Snow likely (70%)."))
        day.precipProbability = 30
        XCTAssertTrue(Briefing.text(for: day, units: .imperial).hasSuffix(" 30% chance of snow."))
    }

    func testGapsInTheFeedAreLeftOut() throws {
        // The second hour has no temperature; the first hour and the day have no weather code.
        let json = """
        {"utc_offset_seconds":-28800,"timezone":"America/Los_Angeles",
         "current":{"time":1800000000,"temperature_2m":58.2,"is_day":1,"weather_code":2},
         "hourly":{"time":[1800000000,1800003600],"temperature_2m":[58.2,null],"apparent_temperature":[56.0,55.0],
                   "precipitation_probability":[0,0],"precipitation":[0.0,0.0],"weather_code":[null,61],
                   "wind_speed_10m":[8.1,8.0],"wind_gusts_10m":[15.0,14.0],"uv_index":[3.2,3.0],"visibility":[24000,24000],
                   "dew_point_2m":[49.0,49.0],"is_day":[1,1]},
         "daily":{"time":[1799971200],"weather_code":[null],"temperature_2m_max":[61.0],"temperature_2m_min":[50.1],
                  "sunrise":[1799997000],"sunset":[1800031000],"uv_index_max":[4.1],"precipitation_sum":[0.12],
                  "precipitation_probability_max":[65],"wind_speed_10m_max":[14.0]}}
        """
        let weather = try JSONDecoder().decode(OMForecast.self, from: Data(json.utf8)).toWeather(air: nil, alerts: [])
        XCTAssertEqual(weather.hourly.count, 1, "an hour with no temperature is left out, not shown as 0°")
        XCTAssertEqual(weather.hourly.first?.temperature, 58.2)
        // A missing weather code reads as cloudy, never as clear.
        XCTAssertEqual(weather.hourly.first?.condition.kind, Condition(code: 3, isDay: true).kind)
        XCTAssertEqual(weather.daily.first?.condition.kind, Condition(code: 3, isDay: true).kind)
        XCTAssertNotEqual(Condition(code: 3, isDay: true).kind, .clear)
    }

    func testHotNightSkyAndLegendMinusSign() {
        // A hot night has the clear night sky, not the daytime orange one.
        XCTAssertEqual(MoodPalette.make(.hot, isDay: false), MoodPalette.make(.clearNight, isDay: false))
        XCTAssertNotEqual(MoodPalette.make(.hot, isDay: true), MoodPalette.make(.clearNight, isDay: false))
        // Negative temperatures on the map legend use the real minus sign, as everywhere else.
        XCTAssertEqual(MapField.legend(for: .temperature, units: .imperial).low, "\u{2212}10°")
        XCTAssertEqual(MapField.legend(for: .temperature, units: .metric).low, "\u{2212}23°")
        XCTAssertEqual(MapField.legend(for: .temperature, units: .imperial).high, "105°")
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

    // MARK: Apple Watch

    func testWatchPlaceContextRoundTrip() {
        // Portland, rounded to about a kilometre.
        let context = WatchPlaceContext(name: "Portland", latitude: 45.5152, longitude: -122.6784, units: .imperial)
        XCTAssertEqual(context.latitude, 45.52, accuracy: 0.0001)
        XCTAssertEqual(context.longitude, -122.68, accuracy: 0.0001)
        XCTAssertEqual(WatchPlaceContext(dictionary: context.dictionary), context)

        let lisbon = WatchPlaceContext(name: "Lisbon", latitude: 38.7223, longitude: -9.1393, units: .metric)
        XCTAssertEqual(WatchPlaceContext(dictionary: lisbon.dictionary)?.units, .metric)
        XCTAssertEqual(lisbon.place.latitude, 38.72, accuracy: 0.0001)

        XCTAssertNil(WatchPlaceContext(dictionary: [:]))
        XCTAssertNil(WatchPlaceContext(dictionary: ["name": "Denver", "lat": 139.7, "lon": -104.99]))
        XCTAssertEqual(WatchPlaceContext(dictionary: ["name": "  ", "lat": 39.74, "lon": -104.99])?.name, "Your place")
    }

    func testWatchShortAnimalNames() {
        XCTAssertEqual(Animal(id: "a", common: "Koala (Queensland)").shortCommon, "Koala")
        XCTAssertEqual(Animal(id: "b", common: "King cobra (Northern king cobra)").shortCommon, "King cobra")
        XCTAssertEqual(Animal(id: "c", common: "Red panda").shortCommon, "Red panda")
        for animal in AnimalLibrary.all {
            XCTAssertFalse(animal.shortCommon.contains("("), animal.id)
            XCTAssertFalse(animal.shortCommon.isEmpty, animal.id)
        }
    }

    /// The watch and the phone must show the same landscape and animals on the same day.
    func testWatchPicksTheSameDayAsThePhone() {
        let calendar = Calendar.current
        var date = Date(timeIntervalSince1970: 1_800_000_000)
        for _ in 0..<60 {
            let day = DailyScene.dayNumber(for: date)
            let land = DailyScene.landscape(day: day)
            let phone: [Animal] = land.map { DailyScene.animals(day: day, landscape: $0) } ?? []
            let watch = DailyScene.scene(on: date, calendar: calendar)
            XCTAssertEqual(watch.landscape?.id, land?.id)
            XCTAssertEqual(watch.animals.map(\.id), phone.map(\.id))
            XCTAssertFalse(watch.animals.isEmpty)
            date = date.addingTimeInterval(86_400 * 3 + 3_600)
        }
    }

    /// Every animal has the small still picture the watch shows (made by tools/make_watch_pictures.py).
    func testEveryAnimalHasAWatchPicture() throws {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("WatchApp/Animals")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: folder.path), "Source folder not reachable from the test")
        XCTAssertFalse(AnimalLibrary.all.isEmpty)
        for animal in AnimalLibrary.all {
            let file = folder.appendingPathComponent("watch-\(animal.id).png")
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "Missing watch picture for \(animal.id)")
        }
    }
}
