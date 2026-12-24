import XCTest
@testable import WeatherFrog

/// Read it to me: the sentences the speaker button reads (Core/Briefing.swift). The forecast is the place, the
/// temperature, the frog's sentence, what to wear and the alert sentence; an animal is its common name and its home
/// sentence, never the Latin name. The same words as the web app (web/js/read-it-to-me.js).
final class IdeaReadItToMeTests: XCTestCase {
    func testTemperaturesAreReadAsWords() {
        XCTAssertEqual(Briefing.spokenTemp(54), "54 degrees")
        XCTAssertEqual(Briefing.spokenTemp(-3), "minus 3 degrees")
        XCTAssertEqual(Briefing.spokenTemp(1), "1 degree")
        XCTAssertEqual(Briefing.spokenTemp(-1), "minus 1 degree")
        XCTAssertEqual(Briefing.spokenTemp(0), "0 degrees")
        XCTAssertEqual(Briefing.spokenTemp(-0.4), "0 degrees")
        XCTAssertEqual(Briefing.spokenTemp(31.6), "32 degrees")
        XCTAssertNil(Briefing.spokenTemp(.nan))
        XCTAssertNil(Briefing.spokenTemp(.infinity))
    }

    func testSignsBecomeWords() {
        XCTAssertEqual(Briefing.speakable("High 61°, low \u{2212}3°."), "High 61 degrees, low minus 3 degrees.")
        XCTAssertEqual(Briefing.speakable("Rain likely (70%)."), "Rain likely (70 percent).")
        XCTAssertEqual(Briefing.speakable("It is -2° now"), "It is minus 2 degrees now")
        XCTAssertEqual(Briefing.speakable("14°C and 57°F"), "14 degrees and 57 degrees")
        XCTAssertEqual(Briefing.speakable("\u{26A0}\u{FE0E} Wind  Advisory"), "Wind Advisory")
        XCTAssertEqual(Briefing.speakable("5-7° warmer"), "5 to 7 degrees warmer")
        XCTAssertEqual(Briefing.speakable(Fmt.temp(-3)), "minus 3 degrees")
        XCTAssertEqual(Briefing.speakable(""), "")
        XCTAssertEqual(Briefing.spokenSentence("Sunscreen"), "Sunscreen.")
        XCTAssertEqual(Briefing.spokenSentence("Mild."), "Mild.")
        XCTAssertEqual(Briefing.spokenSentence("  "), "")
    }

    func testForecastPartsComeInOrder() {
        let full = Briefing.spoken(place: "Oslo", temperature: -3, line: "Cold and clear, with a high of 1°",
                                   wear: ["Warm coat, hat and gloves", "Sunscreen"], alert: true)
        XCTAssertEqual(full, ["Oslo.", "It is minus 3 degrees.", "Cold and clear, with a high of 1 degree.", "What to wear now.",
                              "Warm coat, hat and gloves.", "Sunscreen.", FrogBrain.kidAlertLine])
        // Missing parts are left out: no clothes means no "What to wear", no alert means no alert sentence.
        XCTAssertEqual(Briefing.spoken(place: "Oslo", temperature: 12, line: "Mild."), ["Oslo.", "It is 12 degrees.", "Mild."])
        XCTAssertEqual(Briefing.spoken(place: "Oslo", temperature: nil, line: "Mild."), ["Oslo.", "Mild."])
        XCTAssertEqual(Briefing.spoken(place: "", temperature: nil, line: ""), [])
        let later = Briefing.spoken(place: "Oslo", temperature: 8, line: "Afternoon at 3 PM: cloudy, 40% chance of rain.",
                                    wearTitle: "What to wear at 3 PM afternoon", wear: ["Long sleeves or a light layer"])
        XCTAssertEqual(later, ["Oslo.", "It is 8 degrees.", "Afternoon at 3 PM: cloudy, 40 percent chance of rain.",
                               "What to wear at 3 PM afternoon.", "Long sleeves or a light layer."])
        for part in full + later {
            XCTAssertFalse(part.contains("°") || part.contains("%") || part.contains("  "), part)
            XCTAssertTrue(".!?…".contains(part.last ?? " "), part)
        }
    }

    func testAnimalIsCommonNameThenHomeSentenceAndNeverLatin() {
        XCTAssertEqual(Briefing.spokenAnimal(common: "Wood frog", homeSentence: "Wood frogs live in forests across Canada and Alaska"),
                       ["Wood frog.", "Wood frogs live in forests across Canada and Alaska."])
        XCTAssertEqual(Briefing.spokenAnimal(common: "Wood frog", homeSentence: ""), ["Wood frog."])
        for animal in AnimalLibrary.all {
            let parts = Briefing.spokenAnimal(common: animal.common, homeSentence: animal.homeSentence)
            XCTAssertEqual(parts.first, Briefing.spokenSentence(animal.common))
            XCTAssertLessThanOrEqual(parts.count, 2)
            if !animal.homeSentence.contains(animal.latin) {
                XCTAssertFalse(parts.joined(separator: " ").contains(animal.latin), animal.common)
            }
        }
    }

    func testButtonWordsMatchTheWeb() {
        XCTAssertEqual(ReadAloud.readLabel, "Read it to me")
        XCTAssertEqual(ReadAloud.stopLabel, "Stop reading")
    }
}
