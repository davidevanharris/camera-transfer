import XCTest
@testable import WeatherFrog

/// Wind you can see: the Wind tile says what to look for outside (the Beaufort scale in our own words) and which
/// way the wind is blowing, with an arrow. The same words as the web app (web/js/wind-you-can-see.js).
final class IdeaWindYouCanSeeTests: XCTestCase {
    func testLevelsStartAtTheSameSpeedsAsTheBeaufortScale() {
        for (units, starts) in [(Units.imperial, WindLook.startsMph), (Units.metric, WindLook.startsKmh)] {
            XCTAssertEqual(starts.count, 11)
            for (i, speed) in starts.enumerated() {
                XCTAssertEqual(WindLook.level(Double(speed), units: units), i + 1, "\(units) \(speed)")
                XCTAssertEqual(WindLook.level(Double(speed - 1), units: units), i, "\(units) \(speed - 1)")
            }
            XCTAssertEqual(WindLook.level(0, units: units), 0)
            XCTAssertEqual(WindLook.level(0.4, units: units), 0)
            XCTAssertEqual(WindLook.level(400, units: units), 11)
            XCTAssertEqual(WindLook.level(-3, units: units), 0)
            XCTAssertEqual(WindLook.level(.nan, units: units), 0)
        }
        XCTAssertEqual(WindLook.startsMph, [1, 4, 8, 13, 19, 25, 32, 39, 47, 55, 64])
        XCTAssertEqual(WindLook.startsKmh, [1, 6, 12, 20, 29, 39, 50, 62, 75, 89, 103])
        // The words follow the rounded number the tile shows.
        XCTAssertEqual(WindLook.level(7.4, units: .imperial), 2)
        XCTAssertEqual(WindLook.level(7.6, units: .imperial), 3)
    }

    func testLooksAreOurOwnPlainWordsInBothUnitSystems() {
        XCTAssertEqual(WindLook.looks.count, 12)
        XCTAssertEqual(Set(WindLook.looks).count, 12)
        XCTAssertEqual(WindLook.look(9, units: .imperial), "Leaves and small twigs keep moving and a light flag flies out")
        XCTAssertEqual(WindLook.look(5, units: .imperial), "Leaves rustle and you feel it on your face")
        XCTAssertEqual(WindLook.look(9, units: .metric), "Leaves rustle and you feel it on your face")
        XCTAssertEqual(WindLook.look(22, units: .imperial), "Small trees sway and little waves form on ponds")
        XCTAssertEqual(WindLook.look(35, units: .metric), "Small trees sway and little waves form on ponds")
        XCTAssertEqual(WindLook.look(0, units: .metric), "Smoke goes straight up and leaves stay still")
        XCTAssertEqual(WindLook.look(70, units: .imperial), "Many trees are blown over")
    }

    func testLooksSayOnlyWhatIsSeen() {
        // Short and plain, with nothing that tells anyone what to do, and no alarm.
        let notAllowed = ["should", "must", "careful", "danger", "indoors", "inside", "avoid", "don't", "do not", "warning", "safe", "hurt", "you need"]
        for line in WindLook.looks {
            let words = line.split(separator: " ").count
            XCTAssertTrue((3...12).contains(words), line)
            XCTAssertFalse(line.hasSuffix("."), line)
            for word in notAllowed {
                XCTAssertFalse(line.lowercased().contains(word), "\(word) in: \(line)")
            }
        }
    }

    func testArrowPointsTheWayTheWindIsGoing() {
        // Wind from the west goes to the east, so the arrow points right.
        XCTAssertEqual(WindLook.arrow(270), "→")
        XCTAssertEqual(WindLook.arrow(0), "↓")
        XCTAssertEqual(WindLook.arrow(350), "↓")
        XCTAssertEqual(WindLook.arrow(45), "↙")
        XCTAssertEqual(WindLook.arrow(90), "←")
        XCTAssertEqual(WindLook.arrow(135), "↖")
        XCTAssertEqual(WindLook.arrow(180), "↑")
        XCTAssertEqual(WindLook.arrow(225), "↗")
        XCTAssertEqual(WindLook.arrow(315), "↘")
        XCTAssertEqual(WindLook.from(270), "→ Blowing from the west")
        XCTAssertEqual(WindLook.from(240), "↗ Blowing from the southwest")
    }

    func testTileNote() {
        XCTAssertEqual(WindLook.note(speed: 9, direction: 270, gusts: 14, units: .imperial),
                       "Leaves and small twigs keep moving and a light flag flies out. → Blowing from the west. Gusts 14 mph.")
        XCTAssertEqual(WindLook.note(speed: 35, direction: 0, gusts: 52.4, units: .metric),
                       "Small trees sway and little waves form on ponds. ↓ Blowing from the north. Gusts 52 km/h.")
        // The same wind as the web test's fixture, in both unit systems.
        XCTAssertEqual(WindLook.note(speed: 9.9, direction: 240, gusts: 16.8, units: .imperial),
                       "Leaves and small twigs keep moving and a light flag flies out. ↗ Blowing from the southwest. Gusts 17 mph.")
        XCTAssertEqual(WindLook.note(speed: 15.9, direction: 240, gusts: 27.0, units: .metric),
                       "Leaves and small twigs keep moving and a light flag flies out. ↗ Blowing from the southwest. Gusts 27 km/h.")
        // Still air is not blowing from anywhere.
        XCTAssertEqual(WindLook.note(speed: 0.3, direction: 270, gusts: 2, units: .imperial),
                       "Smoke goes straight up and leaves stay still. Gusts 2 mph.")
    }

    func testCamsCreditWording() {
        XCTAssertEqual(WindLook.camsCredit, "Air quality: CAMS (Copernicus Atmosphere Monitoring Service).")
    }
}
