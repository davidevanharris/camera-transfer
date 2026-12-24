import XCTest
@testable import WeatherFrog

/// Geography Animals: the Journey, the habitat matcher, the gentle quiz and the reward stage (spec 3.5, 3.8, 3.10;
/// WeatherFrog/Geography/GeoJourneyView.swift, GeoHabitatView.swift, GeoQuizView.swift, GeoRewardStage.swift).
/// The same ideas as web/tests/test_geo_play.py: the journey visits every stop in order and ends; a lock with three
/// steps has three chambers; the matcher never says "wrong"; the quiz has no count anywhere; with less motion the
/// stage swaps pictures instead of moving them. Every test works from a small file written here, or from the
/// bundled template, and copes with sections that are missing.
final class GeoPlayTests: XCTestCase {

    // MARK: A small country written for the tests

    private static let fixture = """
    {
      "format": 1, "iso2": "zz", "iso3": "ZZZ", "name": "Testland",
      "map": {
        "projection": { "kind": "equirect", "lon0": 0, "lat0": 0, "k": 1 },
        "bounds": [0, 0, 4, 4],
        "outline": [[[0, 0], [4, 0], [4, 4], [0, 4]]],
        "places": [
          { "id": "town-a", "name": "Town A", "kind": "town", "lat": 1, "lon": 1, "minBand": 1, "text": { "b1": "A town." }, "src": "test" },
          { "id": "town-b", "name": "Town B", "kind": "town", "lat": 2, "lon": 2, "minBand": 1, "text": { "b1": "B town." }, "src": "test" },
          { "id": "peak", "name": "Peak", "kind": "mountain", "lat": 3, "lon": 3, "minBand": 3, "text": { "b1": "A peak." }, "src": "test" }
        ],
        "habitats": [
          { "id": "forest", "name": "Forest", "at": [1, 1], "text": { "b1": "Trees." }, "landscape": "panama", "src": "test" },
          { "id": "island", "name": "Island", "at": [3, 1], "text": { "b1": "Sea all round." }, "landscape": "escudo", "src": "test" }
        ]
      },
      "parts": {
        "animals": { "title": "Animals", "list": [
          { "animal": "golden", "habitat": "forest", "text": { "b1": "Golden line." }, "src": "test" },
          { "animal": "sloth-pygmy", "habitat": "island", "text": { "b1": "Sloth line." }, "src": "test" },
          { "animal": "no-such-animal", "habitat": "forest", "src": "test" },
          { "animal": "harlequin", "habitat": "no-such-home", "src": "test" },
          { "animal": "golden", "habitat": "island", "src": "test" }
        ] },
        "climate": { "months": { "tempC": [27,27,28,28,27,27,27,27,27,26,26,27], "rainMm": [30,10,15,70,220,210,180,200,250,330,260,100], "src": "test" } }
      },
      "journeys": [ {
        "id": "trip", "title": "A trip", "vehicle": "ship", "minBand": 1,
        "path": [[0, 0], [1, 0], [2, 0], [3, 0], [4, 0]],
        "stops": [
          { "id": "end", "at": 4, "name": "The end", "kind": "sea", "level": 0, "text": { "b1": "Done." }, "src": "test" },
          { "id": "start", "at": 0, "name": "Start", "kind": "sea", "level": 0, "src": "test" },
          { "id": "up", "at": 1, "name": "Up lock", "kind": "lock", "steps": 3, "level": 26, "src": "test" },
          { "id": "lake", "at": 2, "name": "Lake", "kind": "lake", "src": "test" },
          { "id": "down", "at": 3, "name": "Down lock", "kind": "lock", "steps": 2, "level": 0, "src": "test" },
          { "id": "lost", "at": 99, "name": "Off the path", "kind": "town", "src": "test" }
        ]
      } ],
      "quiz": {
        "where": [
          { "id": "q1", "kind": "choice", "minBand": 1, "q": { "b1": "Pick one." },
            "choices": [ { "id": "a", "text": { "b1": "Yes" } }, { "id": "b", "text": { "b1": "No" } },
                         { "id": "c", "text": { "b1": "Maybe" }, "minBand": 2 }, { "id": "d", "text": { "b1": "Later" }, "minBand": 4 } ],
            "answer": "a", "why": { "b1": "Because." }, "src": "test" },
          { "id": "q2", "kind": "find", "minBand": 1, "q": { "b1": "Find Town B." }, "target": { "layer": "places", "id": "town-b" }, "why": { "b1": "There." }, "src": "test" },
          { "id": "q3", "kind": "find", "minBand": 1, "q": { "b1": "Find nothing." }, "target": { "layer": "places", "id": "nowhere" }, "src": "test" },
          { "id": "q4", "kind": "month", "minBand": 1, "q": { "b1": "Tap the wettest month." }, "answer": 10, "why": { "b1": "October." }, "src": "test" },
          { "id": "q5", "kind": "choice", "minBand": 4, "q": { "b1": "Hard one." },
            "choices": [ { "id": "a", "text": { "b1": "One" } }, { "id": "b", "text": { "b1": "Two" } } ], "answer": "b", "src": "test" },
          { "id": "q6", "kind": "choice", "minBand": 1, "q": { "b1": "Broken." }, "choices": [ { "id": "a", "text": { "b1": "Only" } } ], "answer": "a", "src": "test" },
          { "id": "q7", "kind": "choice", "minBand": 1, "q": { "b1": "Another." },
            "choices": [ { "id": "x", "text": { "b1": "X" } }, { "id": "y", "text": { "b1": "Y" } } ], "answer": "y", "src": "test" },
          { "id": "q8", "kind": "choice", "minBand": 1, "q": { "b1": "And another." },
            "choices": [ { "id": "x", "text": { "b1": "X" } }, { "id": "y", "text": { "b1": "Y" } } ], "answer": "x", "src": "test" },
          { "id": "q9", "kind": "choice", "minBand": 1, "q": { "b1": "One too many." },
            "choices": [ { "id": "x", "text": { "b1": "X" } }, { "id": "y", "text": { "b1": "Y" } } ], "answer": "x", "src": "test" }
        ]
      },
      "stamp": { "need": 5 }
    }
    """

    private func country(_ json: String = fixture) throws -> GeoCountry {
        try JSONDecoder().decode(GeoCountry.self, from: Data(json.utf8))
    }

    private func template() throws -> GeoCountry {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "geo-country-template", withExtension: "json"),
                                "geo-country-template.json is not in the app")
        return try JSONDecoder().decode(GeoCountry.self, from: Data(contentsOf: url))
    }

    private func hasDigit(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
    }

    // MARK: The reward stage

    func testTricksGoRoundInTheSpecOrder() {
        XCTAssertEqual(GeoTrick.allCases.map(\.rawValue), ["hop", "special", "spin", "together"])
        XCTAssertEqual((0...7).map { GeoTrick.forCheer($0) }, [.hop, .special, .spin, .together, .hop, .special, .spin, .together])
        XCTAssertEqual(GeoTrick.forCheer(-1), .together)
    }

    func testNextCheerFindsTheWantedTrick() {
        XCTAssertEqual(GeoReward.nextCheer(after: 0, playing: .together), 3)
        XCTAssertEqual(GeoReward.nextCheer(after: 3, playing: .together), 7)
        XCTAssertEqual(GeoReward.nextCheer(after: 0, playing: .special), 1)
        XCTAssertEqual(GeoTrick.forCheer(GeoReward.nextCheer(after: 12, playing: .spin)), .spin)
    }

    func testTheStageHasKnownAnimalsOnlyEachOnceAtMostThree() {
        let ids = GeoReward.animals(["golden", "no-such-animal", "golden", "harlequin", "sloth-pygmy", "bat-white"]).map(\.id)
        XCTAssertEqual(ids, ["golden", "harlequin", "sloth-pygmy"])
        XCTAssertTrue(GeoReward.animals([]).isEmpty)
        XCTAssertEqual(GeoReward.hero(cheer: 4, count: 3), 1)
        XCTAssertEqual(GeoReward.hero(cheer: 4, count: 0), 0)
    }

    func testWithLessMotionTheStageSwapsToTheSpecialPicture() {
        XCTAssertEqual(GeoReward.stillCells(.special, count: 3, hero: 1), [0, 4, 0])
        XCTAssertEqual(GeoReward.stillCells(.hop, count: 2, hero: 0), [4, 0])
        XCTAssertEqual(GeoReward.stillCells(.together, count: 3, hero: 2), [4, 4, 4])
        XCTAssertEqual(GeoReward.stillCells(.spin, count: 0, hero: 0), [])
        // The stage uses the language stage's rule for how much may move.
        XCTAssertEqual(LangStageMotion.from(calm: true, speed: 1, reduceMotion: false), .still)
        XCTAssertEqual(LangStageMotion.from(calm: false, speed: 1, reduceMotion: true), .still)
    }

    func testStageWordsAreKindNeverCountAndOnlyJumpersHop() throws {
        let animals = GeoReward.animals(["golden", "sloth-pygmy", "bat-white"])
        XCTAssertEqual(animals.count, 3)
        for trick in GeoTrick.allCases {
            for hero in animals {
                let words = GeoReward.words(trick, hero: hero, everyone: animals)
                XCTAssertFalse(words.isEmpty)
                XCTAssertFalse(hasDigit(words), words)
                XCTAssertFalse(words.lowercased().contains("wrong"), words)
            }
        }
        let bat = try XCTUnwrap(animals.first { $0.id == "bat-white" })
        let sloth = try XCTUnwrap(animals.first { $0.id == "sloth-pygmy" })
        XCTAssertFalse(GeoReward.jumps(bat))
        XCTAssertFalse(GeoReward.jumps(sloth))
        XCTAssertFalse(GeoReward.words(.hop, hero: bat, everyone: []).contains("hops"))
        XCTAssertEqual(GeoReward.finishLine, "You finished. The animals loved it.")
    }

    // MARK: The Journey

    func testTheJourneyVisitsEveryStopInOrderAndEnds() throws {
        let trip = try XCTUnwrap(try country().journeys.first)
        let plan = GeoJourneyPlan(trip)
        // The stop that points off the path is left out; the rest are in path order.
        XCTAssertEqual(plan.stops.map(\.id), ["start", "up", "lake", "down", "end"])
        var visited = [0]
        var at = 0
        while let next = plan.next(after: at) {
            XCTAssertEqual(next, at + 1)
            visited.append(next)
            at = next
        }
        XCTAssertEqual(visited, Array(plan.stops.indices))
        XCTAssertEqual(at, plan.lastIndex)
        XCTAssertNil(plan.next(after: plan.lastIndex))
        XCTAssertEqual(plan.leg(to: 1).count, 2)
        XCTAssertEqual(plan.leg(to: 0).count, 1)
        XCTAssertEqual(plan.point(4)?.lon, 4)
        XCTAssertNil(plan.point(9))
    }

    func testWaterLevelsCarryOnWhereAStopGivesNone() throws {
        let plan = GeoJourneyPlan(try XCTUnwrap(try country().journeys.first))
        XCTAssertEqual(plan.levelBefore(0), 0)
        XCTAssertEqual(plan.levelAfter(1), 26)
        XCTAssertEqual(plan.levelAfter(2), 26)      // the lake gives no level: it is the level of the lock before
        XCTAssertEqual(plan.levelBefore(3), 26)
        XCTAssertEqual(plan.levelAfter(3), 0)
        XCTAssertEqual(plan.profile.map(\.metres), [0, 26, 26, 0, 0])
    }

    func testALockWithThreeStepsShowsThreeChambers() throws {
        let plan = GeoJourneyPlan(try XCTUnwrap(try country().journeys.first))
        XCTAssertEqual(plan.stops.map(GeoJourneyPlan.chambers), [0, 3, 0, 2, 0])
        let before = GeoLockDiagram.state(steps: 3, from: 0, to: 26, progress: 0)
        XCTAssertEqual(before.waters.count, 5)                 // the water before, three chambers, the water after
        XCTAssertEqual(before.shipLevel, 0, accuracy: 0.001)
        XCTAssertEqual(before.shipBay, 1)
        XCTAssertFalse(before.gatesClosed)
        let middle = GeoLockDiagram.state(steps: 3, from: 0, to: 26, progress: 0.5)
        XCTAssertEqual(middle.shipBay, 2)
        XCTAssertTrue(middle.gatesClosed)
        XCTAssertEqual(middle.shipLevel, 13, accuracy: 0.001)
        let after = GeoLockDiagram.state(steps: 3, from: 0, to: 26, progress: 1)
        XCTAssertEqual(after.shipBay, 3)
        XCTAssertEqual(after.shipLevel, 26, accuracy: 0.001)
        XCTAssertFalse(after.gatesClosed)
        // Going down works the same way, and nonsense progress is held between 0 and 1.
        XCTAssertEqual(GeoLockDiagram.state(steps: 2, from: 26, to: 0, progress: 7).shipLevel, 0, accuracy: 0.001)
        XCTAssertEqual(GeoLockDiagram.state(steps: 0, from: 5, to: 5, progress: .nan).waters.count, 3)
    }

    func testHeightsAreInTheChildsUnits() {
        XCTAssertEqual(GeoJourneyPlan.heightText(26, units: .metric, band: .b3), "26 m")
        XCTAssertEqual(GeoJourneyPlan.heightText(26, units: .imperial, band: .b3), "85 ft")
        XCTAssertEqual(GeoJourneyPlan.heightText(26, units: .metric, band: .b4), "26 m (85 ft)")
        XCTAssertEqual(GeoJourneyPlan.heightText(16.5, units: .imperial, band: .b4), "54 ft (16.5 m)")
    }

    func testTheTemplateJourneyPlays() throws {
        let pa = try template()
        guard let trip = pa.journeys.first else { return }   // a country with no journey simply has no button
        let plan = GeoJourneyPlan(trip)
        XCTAssertTrue(plan.isPlayable)
        XCTAssertEqual(plan.stops.map(\.at), plan.stops.map(\.at).sorted())
        for stop in plan.stops where stop.kind == "lock" {
            XCTAssertGreaterThan(GeoJourneyPlan.chambers(stop), 0, stop.id)
        }
        XCTAssertEqual(plan.levelAfter(plan.lastIndex), 0, accuracy: 0.001)   // it ends at the sea
    }

    // MARK: The habitat matcher

    func testTheMatcherUsesOnlyKnownAnimalsWithKnownHomes() throws {
        let entries = GeoHabitatMatch.entries(try country())
        XCTAssertEqual(entries.map(\.animal), ["golden", "sloth-pygmy"])
        let golden = try XCTUnwrap(entries.first)
        XCTAssertTrue(GeoHabitatMatch.isHome(golden, "forest"))
        XCTAssertFalse(GeoHabitatMatch.isHome(golden, "island"))
        XCTAssertFalse(GeoHabitatMatch.allHome(["golden"], of: entries))
        XCTAssertTrue(GeoHabitatMatch.allHome(["golden", "sloth-pygmy"], of: entries))
        XCTAssertFalse(GeoHabitatMatch.allHome([], of: []))
    }

    func testTheMatcherNeverMarksAnAnimalWrong() throws {
        let c = try country()
        let home = try XCTUnwrap(c.map.habitats.first { $0.id == "island" })
        let lines = [GeoHabitatMatch.peekLine(common: "Pygmy three-toed sloth", home: home),
                     GeoHabitatMatch.allHomeLine, GeoHabitatMatch.startLine]
        for line in lines {
            let lower = line.lowercased()
            XCTAssertFalse(lower.contains("wrong") || lower.contains("try again") || lower.contains("oops"), line)
            XCTAssertFalse(hasDigit(line), line)
        }
        XCTAssertTrue(lines[0].contains("Island"))
    }

    // MARK: The gentle quiz

    func testQuizItemsFollowTheBandAndStopAtFour() throws {
        let c = try country()
        let b1 = GeoQuiz.items(c, part: "where", band: .b1)
        // q3 (no such place), q4 (months are b3 and up), q5 (b4) and q6 (one choice) are left out; four at most.
        XCTAssertEqual(b1.map(\.id), ["q1", "q2", "q7", "q8"])
        XCTAssertEqual(GeoQuiz.items(c, part: "where", band: .b3, max: 10).map(\.id), ["q1", "q2", "q4", "q7", "q8", "q9"])
        XCTAssertEqual(GeoQuiz.items(c, part: "where", band: .b4, max: 10).map(\.id), ["q1", "q2", "q4", "q5", "q7", "q8", "q9"])
        XCTAssertTrue(GeoQuiz.items(c, part: "history", band: .b4).isEmpty)
        XCTAssertTrue(GeoQuiz.items(c, part: "where", band: .b4, max: 0).isEmpty)
        // Items written for the child's own band come first: a b4 child with room for two meets q5.
        XCTAssertEqual(GeoQuiz.items(c, part: "where", band: .b4, max: 2).map(\.id), ["q1", "q5"])
    }

    func testChoicesKeepTheAnswerAndFitTheBand() throws {
        let item = try XCTUnwrap(try country().quiz["where"]?.first)
        let b1 = GeoQuiz.choices(item, band: .b1)
        XCTAssertEqual(b1.count, 2)
        XCTAssertTrue(b1.contains { $0.id == "a" })
        XCTAssertEqual(Set(GeoQuiz.choices(item, band: .b2).map(\.id)), ["a", "b", "c"])
        XCTAssertEqual(Set(GeoQuiz.choices(item, band: .b4).map(\.id)), ["a", "b", "c", "d"])
        // The same order every time.
        XCTAssertEqual(GeoQuiz.choices(item, band: .b4).map(\.id), GeoQuiz.choices(item, band: .b4).map(\.id))
        XCTAssertTrue(GeoQuiz.isRight(item, choice: "a"))
        XCTAssertFalse(GeoQuiz.isRight(item, choice: "b"))
        XCTAssertFalse(GeoQuiz.isRight(item, month: 1))
    }

    func testFindAndMonthItems() throws {
        let c = try country()
        let find = try XCTUnwrap(c.quiz["where"]?.first { $0.id == "q2" })
        XCTAssertEqual(GeoQuiz.findTarget(find, country: c)?.name, "Town B")
        let b1 = GeoQuiz.findChoices(find, country: c, band: .b1)
        XCTAssertEqual(b1.count, 2)
        XCTAssertTrue(b1.contains { $0.id == "town-b" })
        // The peak only shows from b3, so it is never offered to a younger child.
        XCTAssertFalse(GeoQuiz.findChoices(find, country: c, band: .b2).contains { $0.id == "peak" })
        let month = try XCTUnwrap(c.quiz["where"]?.first { $0.id == "q4" })
        XCTAssertTrue(GeoQuiz.isRight(month, month: 10))
        XCTAssertFalse(GeoQuiz.isRight(month, month: 2))
        XCTAssertEqual(GeoQuiz.monthName(10), "October")
        XCTAssertEqual(GeoQuiz.monthName(13), "")
        XCTAssertEqual(GeoQuiz.rainText(330, units: .metric), "330 mm")
        XCTAssertEqual(GeoQuiz.rainText(330, units: .imperial), "13 in")
    }

    func testTheQuizHasNoCountAnywhereInItsWords() {
        for line in [GeoQuiz.hereItIs, GeoQuiz.endTitle, GeoQuiz.emptyLine] {
            XCTAssertFalse(hasDigit(line), line)
            let lower = line.lowercased()
            XCTAssertFalse(lower.contains("wrong") || lower.contains("score") || lower.contains(" of "), line)
        }
    }

    func testPartTitlesComeFromTheFileOrTheSpec() throws {
        let c = try country()
        XCTAssertEqual(GeoQuiz.partTitle(c, "animals"), "Animals")
        XCTAssertEqual(GeoQuiz.partTitle(c, "landuse"), "How people use the land")
        XCTAssertEqual(GeoQuiz.partTitle(c, "where"), "Where is it?")
    }

    // MARK: Missing sections

    func testACountryWithNothingInItBreaksNothing() throws {
        let bare = try country(#"{ "format": 1, "iso2": "yy", "name": "Bare" }"#)
        XCTAssertTrue(GeoQuiz.items(bare, part: "where", band: .b4).isEmpty)
        XCTAssertTrue(GeoQuiz.stageAnimals(bare).isEmpty)
        XCTAssertTrue(GeoHabitatMatch.entries(bare).isEmpty)
        XCTAssertTrue(GeoHabitatMatch.habitats(bare).isEmpty)
        XCTAssertTrue(bare.journeys.isEmpty)
        var empty = GeoJourney()
        empty.stops = []
        XCTAssertFalse(GeoJourneyPlan(empty).isPlayable)
        XCTAssertTrue(GeoJourneyPlan(empty).leg(to: 0).isEmpty)
        XCTAssertEqual(GeoJourneyPlan(empty).levelAfter(0), 0)
    }

    func testTheTemplateQuizAndAnimalsAreUsable() throws {
        let pa = try template()
        for band in GeoBand.allCases {
            for (part, _) in pa.quiz {
                let items = GeoQuiz.items(pa, part: part, band: band)
                XCTAssertLessThanOrEqual(items.count, 4)
                for item in items where item.kind == "choice" {
                    XCTAssertLessThanOrEqual(GeoQuiz.choices(item, band: band).count, GeoQuiz.maxChoices(band))
                }
            }
        }
        // Every animal in the matcher has a home in the file.
        let homes = Set(pa.map.habitats.map(\.id))
        for entry in GeoHabitatMatch.entries(pa) {
            XCTAssertTrue(homes.contains(entry.habitat ?? ""), entry.animal)
        }
    }
}
