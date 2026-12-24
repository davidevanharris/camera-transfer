import XCTest
@testable import WeatherFrog

/// Movement: three choices (Still, Gentle, Lively) in place of the speed slider and the "keep still" switch.
final class IdeaMovementThreeChoicesTests: XCTestCase {
    func testTheThreeChoicesAndTheirWords() {
        XCTAssertEqual(MovementChoice.allCases.map(\.name), ["Still", "Gentle", "Lively"])
        XCTAssertEqual(MovementChoice.allCases.map(\.about),
                       ["The animals, rain and snow stay still.", "The usual speed.", "The animals move faster."])
        XCTAssertEqual(MovementChoice.allCases.map(\.id), ["still", "gentle", "lively"])
        XCTAssertTrue(MovementChoice.footer.hasPrefix("Each animal moves in its own natural way"))
    }

    func testEverySavedSpeedShowsAsTheNearestChoice() {
        // Every step of the old slider; half way (1.5) counts as Gentle.
        let speeds = stride(from: 0.25, through: 3.0, by: 0.25).map { $0 }
        XCTAssertEqual(speeds.count, 12)
        let want: [MovementChoice] = Array(repeating: MovementChoice.gentle, count: 6)
            + Array(repeating: MovementChoice.lively, count: 6)
        XCTAssertEqual(speeds.map { MovementChoice.choice(calm: false, speed: $0) }, want)
        // "Keep still" wins over any speed; a speed of nothing counts as the usual one.
        XCTAssertEqual(MovementChoice.choice(calm: true, speed: 1), .still)
        XCTAssertEqual(MovementChoice.choice(calm: true, speed: 3), .still)
        XCTAssertEqual(MovementChoice.choice(calm: false, speed: 0), .gentle)
    }

    func testEachChoiceSavesTheValuesTheAppAlreadyKeeps() {
        let still = MovementChoice.still.values(keeping: 1.75)
        XCTAssertTrue(still.calm)
        XCTAssertEqual(still.speed, 1.75)   // the saved speed is left alone
        let gentle = MovementChoice.gentle.values(keeping: 3)
        XCTAssertFalse(gentle.calm)
        XCTAssertEqual(gentle.speed, 1)
        let lively = MovementChoice.lively.values(keeping: 0.25)
        XCTAssertFalse(lively.calm)
        XCTAssertEqual(lively.speed, 2)
        // What is saved shows as the same choice again.
        for choice in MovementChoice.allCases {
            let v = choice.values(keeping: 1)
            XCTAssertEqual(MovementChoice.choice(calm: v.calm, speed: v.speed), choice)
        }
    }

    func testTheChoiceIsKeptInTheSameSavedValues() {
        let name = "IdeaMovementThreeChoicesTests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        // The same two keys the app has always used.
        let v = MovementChoice.lively.values(keeping: 0.5)
        defaults.set(v.calm, forKey: "calmScene")
        defaults.set(v.speed, forKey: "animationSpeed")
        XCTAssertEqual(MovementChoice.choice(calm: defaults.bool(forKey: "calmScene"),
                                             speed: defaults.double(forKey: "animationSpeed")), .lively)
        // An older in-between speed.
        defaults.set(0.75, forKey: "animationSpeed")
        XCTAssertEqual(MovementChoice.choice(calm: defaults.bool(forKey: "calmScene"),
                                             speed: defaults.double(forKey: "animationSpeed")), .gentle)
    }
}
