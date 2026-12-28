import XCTest
@testable import WeatherFrog

/// Speed and reliability of Language Animals: the warm-up, the voice lookup and the study-level cache.
/// Nothing here speaks, listens or touches the microphone.
final class SpeedLanguageTests: XCTestCase {

    func testALanguageWithNoVoiceCodesHasNoVoiceAndAsksNothing() {
        XCTAssertNil(SpeechCoach.voice(for: []))
        XCTAssertFalse(SpeechCoach.hasVoice(for: []))
    }

    func testAnUnknownLanguageHasNoVoiceEachTimeItIsAsked() {
        // The second answer comes from the short "not found" memory; it must be the same answer.
        XCTAssertNil(SpeechCoach.voice(for: ["zz-ZZ"]))
        XCTAssertNil(SpeechCoach.voice(for: ["zz-ZZ"]))
    }

    func testWarmUpIsSafeToStartManyTimes() {
        LanguageWarmUp.start()
        LanguageWarmUp.start()
        XCTAssertEqual(LanguageLibrary.packs.map { $0.code }, LanguageLibrary.load().map { $0.code })
    }

    func testWarmingStudyLevelsNeverCrashesOnMissingFilesOrNoLevels() {
        LangAdvanced.warmLevels(code: "zz", levels: [3, 4, 5, 6])
        LangAdvanced.warmLevels(code: "", levels: [3])
        LangAdvanced.warmLevels(code: "es", levels: [])
        XCTAssertNil(LangAdvanced.loadLevel(code: "zz", level: 3))
    }

    func testALevelIsStillThereAfterAnotherLanguageHasBeenRead() {
        // Only one language's levels are kept in memory; going back to the first reads it again.
        let first = LangAdvanced.loadLevel(code: "es", level: 3)
        _ = LangAdvanced.loadLevel(code: "fr", level: 3)
        let again = LangAdvanced.loadLevel(code: "es", level: 3)
        XCTAssertEqual(first == nil, again == nil)
        XCTAssertEqual(first?.units.count, again?.units.count)
    }
}
