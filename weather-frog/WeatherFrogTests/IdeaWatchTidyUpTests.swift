import XCTest
@testable import WeatherFrog

/// The watch tidy-up: four crown pages, the animal card's short sentence, and one of today's animals per hour.
/// The watch views themselves are not in this test target, so the logic they use lives in WatchShared.swift.
final class IdeaWatchTidyUpTests: XCTestCase {
    private func cast(_ count: Int) -> [Animal] {
        (0..<count).map { Animal(id: "animal-\($0)", common: "Animal \($0)", latin: "Animalis \($0)") }
    }

    // MARK: - A different animal each hour

    func testNoAnimalsGivesNothing() {
        for hour in [-1, 0, 7, 23] {
            XCTAssertNil(DailyScene.animal(forHour: hour, from: []))
        }
    }

    func testOneAnimalIsShownEveryHour() {
        let one = cast(1)
        for hour in 0..<24 {
            XCTAssertEqual(DailyScene.animal(forHour: hour, from: one)?.id, "animal-0")
        }
    }

    func testAnimalsTakeTurnsInOrder() {
        let three = cast(3)
        XCTAssertEqual((0..<7).map { DailyScene.animal(forHour: $0, from: three)?.id },
                       ["animal-0", "animal-1", "animal-2", "animal-0", "animal-1", "animal-2", "animal-0"])
        let two = cast(2)
        XCTAssertEqual((0..<4).map { DailyScene.animal(forHour: $0, from: two)?.id },
                       ["animal-0", "animal-1", "animal-0", "animal-1"])
    }

    func testNextHourShowsADifferentAnimalAndAllGetATurn() {
        for count in 2...3 {
            let animals = cast(count)
            var seen = Set<String>()
            for hour in 0..<24 {
                let now = DailyScene.animal(forHour: hour, from: animals)
                let next = DailyScene.animal(forHour: hour + 1, from: animals)
                XCTAssertNotNil(now)
                XCTAssertNotEqual(now?.id, next?.id, "hour \(hour) with \(count) animals")
                if let id = now?.id { seen.insert(id) }
            }
            XCTAssertEqual(seen.count, count)
        }
    }

    func testSameHourAlwaysGivesTheSameAnimal() {
        let three = cast(3)
        XCTAssertEqual(DailyScene.animal(forHour: 14, from: three)?.id, DailyScene.animal(forHour: 14, from: three)?.id)
    }

    func testOddHoursNeverCrash() {
        let three = cast(3)
        XCTAssertEqual(DailyScene.animal(forHour: -1, from: three)?.id, "animal-2")
        XCTAssertEqual(DailyScene.animal(forHour: 24, from: three)?.id, "animal-0")
        XCTAssertNotNil(DailyScene.animal(forHour: Int.min, from: three))
        XCTAssertNotNil(DailyScene.animal(forHour: Int.max, from: three))
    }

    func testHourOfDayFollowsTheWearersClock() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(secondsFromGMT: 9 * 3600)!
        let midnight: Int = 1_800_000_000 - 1_800_000_000 % 86_400
        let seconds: Int = midnight + 5 * 3600 + 59 * 60
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))   // 05:59 UTC
        XCTAssertEqual(DailyScene.hourOfDay(for: date, calendar: utc), 5)
        XCTAssertEqual(DailyScene.hourOfDay(for: date.addingTimeInterval(60), calendar: utc), 6)
        XCTAssertEqual(DailyScene.hourOfDay(for: date, calendar: tokyo), 14)
    }

    /// With the real library: the face's animal is always one of the day's animals, and every one of them is shown.
    func testFaceAnimalIsAlwaysOneOfTodaysAnimals() {
        var date = Date(timeIntervalSince1970: 1_800_000_000)
        for _ in 0..<40 {
            let today = DailyScene.scene(on: date).animals
            XCTAssertFalse(today.isEmpty)
            var shown = Set<String>()
            for hour in 0..<24 {
                let animal = DailyScene.animal(forHour: hour, from: today)
                XCTAssertTrue(today.contains { $0.id == animal?.id })
                if let id = animal?.id { shown.insert(id) }
            }
            XCTAssertEqual(shown, Set(today.map(\.id)))
            date = date.addingTimeInterval(86_400 * 5)
        }
    }

    /// Every animal the watch can list has a common name and a Latin name to show.
    func testEveryAnimalHasBothNames() {
        XCTAssertFalse(AnimalLibrary.all.isEmpty)
        for animal in AnimalLibrary.all {
            XCTAssertFalse(animal.shortCommon.isEmpty, animal.id)
            XCTAssertFalse(animal.latin.trimmingCharacters(in: .whitespaces).isEmpty, animal.id)
        }
    }

    // MARK: - The animal card's sentence

    func testCardShowsTheKidSentenceWhenThereIsOne() {
        var animal = Animal(id: "a", common: "Koala", homeSentence: "The long sentence with a quote in it.")
        XCTAssertEqual(animal.watchCardSentence, "The long sentence with a quote in it.")
        animal.kidSentence = "Hot days make koalas thirsty."
        XCTAssertEqual(animal.watchCardSentence, "Hot days make koalas thirsty.")
        animal.kidSentence = "   "
        XCTAssertEqual(animal.watchCardSentence, "The long sentence with a quote in it.")
    }

    func testCardSentenceIsEmptyWhenTheAnimalHasNone() {
        XCTAssertEqual(Animal(id: "a", common: "Koala").watchCardSentence, "")
    }

    func testEveryCardSentenceComesFromTheAnimalsOwnWords() {
        for animal in AnimalLibrary.all {
            let sentence = animal.watchCardSentence
            let kid = animal.kidSentence.trimmingCharacters(in: .whitespacesAndNewlines)
            let home = animal.homeSentence.trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertEqual(sentence, kid.isEmpty ? home : kid, animal.id)
        }
    }

    // MARK: - Four pages and their words

    func testFourPagesAndTheStartPageClamp() {
        XCTAssertEqual(WatchPages.count, 4)
        XCTAssertEqual([-5, -1, 0, 1, 2, 3, 4, 99].map { WatchPages.clamped($0) }, [0, 0, 0, 1, 2, 3, 3, 3])
    }

    func testNoPlaceMessageMentionsThePhoneAndTheWatchsOwnLocation() {
        let message = WatchPages.noPlaceMessage
        XCTAssertEqual(message, "Open Weather Frog on your iPhone to choose a place. This watch can also use its own location, if a grown-up allows it.")
        XCTAssertFalse(message.contains("http"))
        XCTAssertFalse(message.contains("www."))
    }

    func testUnitsNoteAndAnimalsHeading() {
        XCTAssertEqual(WatchPages.unitsNote(fromPhone: true), "Place and units come from Weather Frog on your iPhone.")
        XCTAssertEqual(WatchPages.unitsNote(fromPhone: false),
                       "Units follow this watch's region. Open Weather Frog on your iPhone to share its place and units.")
        XCTAssertEqual(WatchPages.animalsHeading(count: 1), "Today's animal")
        XCTAssertEqual(WatchPages.animalsHeading(count: 2), "Today's animals")
        XCTAssertEqual(WatchPages.animalsHeading(count: 3), "Today's animals")
    }
}
