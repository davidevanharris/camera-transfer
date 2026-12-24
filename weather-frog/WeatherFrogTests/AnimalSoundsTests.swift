import XCTest
@testable import WeatherFrog

/// Animal voices: the recordings are credited in Settings, stand-ins are marked honestly, the scene page gets the
/// list of recordings as real JSON, and the page is told when "Animal sounds" is switched off.
final class AnimalSoundsTests: XCTestCase {
    private let index: Data = Data("""
    {"version":1,"sounds":{
      "capy-guineapig":{"file":"capy-guineapig.m4a","seconds":2.75,"env":[0,0.5,1],"credit":"The undertow","licence":"Public domain","source":"Wikimedia Commons.","url":"https://example.invalid/x","standin":true,"standinName":"Domestic guinea pig (Cavia porcellus)"},
      "koala-nsw":{"file":"koala-nsw.m4a","seconds":2.8,"env":[0,1,0.2],"credit":"James  Ray","licence":"CC BY-SA 4.0","source":"Wikimedia Commons","url":"https://example.invalid/y","standin":false}},
     "none":["sihek"],"needsOwner":[]}
    """.utf8)

    func testCreditsNameTheRecordistLicenceAndSourceInPlainText() {
        let lines = AnimalSounds.credits(from: index)
        XCTAssertEqual(lines.count, 2)
        // In the order of the animals' names; no addresses, since this is a children's app.
        let koala: String = AnimalSounds.clean(AnimalLibrary.animal(id: "koala-nsw")?.common ?? "koala-nsw")
        XCTAssertTrue(lines.contains("\(koala). Recording: James Ray. Licence: CC BY-SA 4.0. Source: Wikimedia Commons."), "\(lines)")
        XCTAssertTrue(lines.allSatisfy { !$0.contains("http") })
    }

    func testAStandInIsMarkedAsACloseRelative() {
        let lines = AnimalSounds.credits(from: index)
        let guineaPig = lines.first { $0.contains("The undertow") }
        XCTAssertEqual(guineaPig?.hasSuffix("Source: Wikimedia Commons. This is a recording of a close relative: Domestic guinea pig (Cavia porcellus)."), true)
        XCTAssertEqual(lines.filter { $0.contains("close relative") }.count, 1)
        // A stand-in with no name given is still marked.
        let plain = AnimalSounds.Recording(id: "x", credit: "A. Person", licence: "CC0 1.0", source: "iNaturalist", standIn: true, standInName: "")
        XCTAssertEqual(AnimalSounds.creditLine(name: "Some frog", recording: plain),
                       "Some frog. Recording: A. Person. Licence: CC0 1.0. Source: iNaturalist. This is a recording of a close relative.")
    }

    func testNoIndexMeansNoCreditsAndNothingForThePage() {
        XCTAssertEqual(AnimalSounds.credits(from: nil), [])
        XCTAssertEqual(AnimalSounds.credits(from: Data("not json".utf8)), [])
        XCTAssertNil(AnimalSounds.pageScript(from: nil))
        XCTAssertNil(AnimalSounds.pageScript(from: Data("alert(1)".utf8)))
        XCTAssertNil(AnimalSounds.pageScript(from: Data("[1,2]".utf8)))
    }

    func testThePageIsHandedTheIndexAsJSON() throws {
        let script = try XCTUnwrap(AnimalSounds.pageScript(from: index))
        let head = "window.WFScene && window.WFScene.sounds && window.WFScene.sounds("
        XCTAssertTrue(script.hasPrefix(head) && script.hasSuffix(");"))
        let json = String(script.dropFirst(head.count).dropLast(2))
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual((back["sounds"] as? [String: Any])?.keys.sorted(), ["capy-guineapig", "koala-nsw"])
    }

    func testThePageIsToldOnlyWhenTheSoundsAreOff() {
        let on = SceneScript.call(day: 1, mood: "sunny", night: false, speed: 1, calm: false)
        XCTAssertFalse(on.contains("sounds"))
        XCTAssertEqual(SceneScript.call(day: 1, mood: "sunny", night: false, speed: 1, calm: false, sounds: true), on)
        XCTAssertTrue(SceneScript.call(day: 1, mood: "sunny", night: false, speed: 1, calm: false, sounds: false).hasSuffix("\"style\":\"storybook\",\"sounds\":false});"))
    }

    /// Every recording in the app is credited and its file is in the app beside the page (snd-<animal id>.m4a).
    func testEveryBundledRecordingIsCreditedAndThere() throws {
        let data = try XCTUnwrap(AnimalSounds.indexData(), "sounds-index.json is not in the app")
        let recordings = AnimalSounds.recordings(from: data)
        XCTAssertFalse(recordings.isEmpty)
        for recording in recordings {
            XCTAssertNotNil(AnimalLibrary.animal(id: recording.id), "\(recording.id) is not one of the animals")
            XCTAssertFalse(recording.credit.isEmpty || recording.licence.isEmpty || recording.source.isEmpty, "\(recording.id) is not fully credited")
            XCTAssertNotNil(Bundle.main.url(forResource: "snd-" + recording.id, withExtension: "m4a"), "snd-\(recording.id).m4a is not in the app")
        }
        XCTAssertEqual(AnimalSounds.credits(from: data).count, recordings.count)
    }
}
