import XCTest
@testable import WeatherFrog

/// Animal voices: the recordings are credited in Settings, stand-ins are marked honestly, the scene page gets the
/// list of recordings as real JSON, and the page is told when "Animal sounds" is switched off. The app plays the
/// recordings itself: only for ids in its own list, never one that is switched off, and never over speaking practice.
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
        // Every recording the page may ask for can be found by its id alone.
        for id in AnimalSounds.playableIDs(from: data) {
            let name = try XCTUnwrap(AnimalSounds.resourceName(for: id, among: AnimalSounds.playableIDs(from: data)), id)
            XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "m4a"), "\(name).m4a is not in the app")
        }
    }

    // MARK: Notes, "off", and playing in the app

    /// A second small index: one recording with a note, one switched off, one with nothing to move a mouth with,
    /// and one whose name is a path.
    private let extras: Data = Data("""
    {"version":1,"sounds":{
      "koala-qld":{"file":"koala-qld.m4a","seconds":3.1,"env":[0,1,0.2],"credit":"Cobi Calyx","licence":"CC BY 4.0","source":"iNaturalist","standin":false,"note":"  Same species, recorded in South Australia. "},
      "koala-joey":{"file":"koala-joey.m4a","seconds":3.8,"env":[0,1,0.2],"credit":"Ben Fisher","licence":"CC BY 4.0","source":"iNaturalist","standin":false,"note":"An adult's call.","off":true},
      "koala-vic":{"file":"koala-vic.m4a","seconds":3.5,"env":[0,1,0.2],"credit":"Ben Fisher","licence":"CC BY 4.0","source":"iNaturalist","off":false},
      "panda-red":{"file":"panda-red.m4a","seconds":2,"env":[1],"credit":"Mizunoryu","licence":"Public domain","source":"Wikimedia Commons"},
      "../koala-nsw":{"file":"../koala-nsw.m4a","seconds":2,"env":[0,1,0],"credit":"Nobody","licence":"None","source":"Nowhere"}},
     "none":[],"needsOwner":[]}
    """.utf8)

    func testANoteIsShownAtTheEndOfTheCreditLine() {
        let lines = AnimalSounds.credits(from: extras)
        let line = lines.first { $0.contains("Cobi Calyx") }
        XCTAssertEqual(line?.hasSuffix("Recording: Cobi Calyx. Licence: CC BY 4.0. Source: iNaturalist. Same species, recorded in South Australia."), true, "\(lines)")
        // A stand-in's note comes after the words about the close relative; no note leaves the line as it was.
        let standIn = AnimalSounds.Recording(id: "x", credit: "A. Person", licence: "CC0 1.0", source: "iNaturalist", standIn: true, standInName: "Some toad", note: "A pet's call")
        XCTAssertEqual(AnimalSounds.creditLine(name: "Some frog", recording: standIn),
                       "Some frog. Recording: A. Person. Licence: CC0 1.0. Source: iNaturalist. This is a recording of a close relative: Some toad. A pet's call.")
        XCTAssertTrue(AnimalSounds.credits(from: index).allSatisfy { $0.hasSuffix("Wikimedia Commons.") || $0.hasSuffix("(Cavia porcellus).") })
    }

    func testARecordingSwitchedOffIsNeitherCreditedNorPlayable() {
        let lines = AnimalSounds.credits(from: extras)
        XCTAssertFalse(lines.contains { $0.contains("An adult's call") }, "\(lines)")
        XCTAssertEqual(AnimalSounds.recordings(from: extras).map { $0.id }.sorted(), ["../koala-nsw", "koala-qld", "koala-vic", "panda-red"])
        let playable = AnimalSounds.playableIDs(from: extras)
        XCTAssertFalse(playable.contains("koala-joey"), "switched off")
        XCTAssertTrue(playable.contains("koala-vic"), "\"off\": false changes nothing")
        XCTAssertFalse(playable.contains("panda-red"), "no loudness envelope: the page never plays it either")
        XCTAssertNil(AnimalSounds.resourceName(for: "koala-joey", among: playable))
        // Only a real JSON true switches a recording off.
        XCTAssertTrue(AnimalSounds.isOff(["off": true]))
        XCTAssertFalse(AnimalSounds.isOff(["off": 1]))
        XCTAssertFalse(AnimalSounds.isOff(["off": "true"]))
        XCTAssertFalse(AnimalSounds.isOff([:]))
    }

    func testOnlyAPlainIdFromTheIndexNamesAFile() {
        let playable = AnimalSounds.playableIDs(from: extras)
        XCTAssertEqual(AnimalSounds.resourceName(for: "koala-qld", among: playable), "snd-koala-qld")
        // Unknown animals, and every way of writing a path. ("../koala-nsw" is even listed in this index.)
        XCTAssertTrue(playable.contains("../koala-nsw"))
        for bad in ["", "koala-nsw", "sihek", "../koala-nsw", "koala-qld.m4a", "snd-koala-qld", "koala-qld/", "/koala-qld", "koala-qld/../koala-vic",
                    "..", "%2e%2e%2fkoala-qld", "koala-qld\u{0}", " koala-qld", "KOALA-QLD", "koala\\qld", "file:///koala-qld", String(repeating: "a", count: 65)] {
            XCTAssertNil(AnimalSounds.resourceName(for: bad, among: playable), "\(bad) must not name a file")
        }
        XCTAssertNil(AnimalSounds.resourceName(for: "../koala-nsw", among: ["../koala-nsw"]))
        XCTAssertTrue(AnimalSounds.isPlainID("glass_frog-2"))
        XCTAssertFalse(AnimalSounds.isPlainID("glass.frog"))
    }

    func testNoIndexMeansNothingIsPlayable() {
        XCTAssertEqual(AnimalSounds.playableIDs(from: nil), [])
        XCTAssertEqual(AnimalSounds.playableIDs(from: Data("not json".utf8)), [])
        XCTAssertEqual(AnimalSounds.playableIDs(from: Data("{\"sounds\":[1,2]}".utf8)), [])
        XCTAssertNil(AnimalSounds.resourceName(for: "koala-qld", among: AnimalSounds.playableIDs(from: nil)))
    }

    func testThePageSaysWhichAnimalCallsAndNothingElseIsKept() {
        let message: [String: Any] = ["type": "voice", "id": "koala-qld", "file": "../../somewhere/else.m4a", "seconds": 3.1]
        XCTAssertEqual(SceneMessage.parse(message), .voice("koala-qld"))
        XCTAssertEqual(SceneMessage.parse(["type": "voiceStop"]), .voiceStop)
        XCTAssertNil(SceneMessage.parse(["type": "voice"]))
        XCTAssertNil(SceneMessage.parse(["type": "voice", "id": ""]))
        XCTAssertNil(SceneMessage.parse(["type": "voice", "id": 7] as [String: Any]))
    }

    /// Stands in for a recording: counts what was asked of it.
    private final class FakeClip: AnimalSoundClip {
        var starts = 0
        var halts = 0
        var willStart = true
        func start() -> Bool { starts += 1; return willStart }
        func halt() { halts += 1 }
    }

    /// What a test player was asked to do.
    private final class Asked {
        var names: [String] = []
        var sessions = 0
        var clips: [FakeClip] = []
        var on = true
        var active = true
        var busy = false
        var clipsStart = true
    }

    @MainActor
    private func player(_ asked: Asked) -> AnimalSoundPlayer {
        AnimalSoundPlayer(playable: AnimalSounds.playableIDs(from: extras),
                          soundsOn: { asked.on },
                          appActive: { asked.active },
                          speechBusy: { asked.busy },
                          makeClip: { name in
                              asked.names.append(name)
                              let clip = FakeClip()
                              clip.willStart = asked.clipsStart
                              asked.clips.append(clip)
                              return clip
                          },
                          prepareSession: { asked.sessions += 1 },
                          watchesApp: false)
    }

    @MainActor
    func testThePlayerPlaysOneRecordingAtATime() {
        let asked = Asked()
        let player = player(asked)
        XCTAssertEqual(player.play(id: "koala-qld"), .played)
        XCTAssertEqual(asked.names, ["snd-koala-qld"])
        XCTAssertEqual(asked.sessions, 1, "the ambient session is set as the clip starts")
        XCTAssertEqual(asked.clips[0].starts, 1)
        XCTAssertEqual(player.currentID, "koala-qld")
        // A second call stops the first.
        XCTAssertEqual(player.play(id: "koala-vic"), .played)
        XCTAssertEqual(asked.clips[0].halts, 1)
        XCTAssertEqual(asked.clips[1].starts, 1)
        XCTAssertEqual(player.currentID, "koala-vic")
        player.stop()
        XCTAssertEqual(asked.clips[1].halts, 1)
        XCTAssertNil(player.currentID)
        player.stop()
        XCTAssertEqual(asked.clips[1].halts, 1, "stopping twice asks nothing more")
    }

    @MainActor
    func testThePlayerRefusesWhileSpeakingPracticeIsBusy() {
        let asked = Asked()
        let player = player(asked)
        asked.busy = true
        XCTAssertEqual(player.play(id: "koala-qld"), .speechBusy)
        XCTAssertTrue(asked.names.isEmpty, "no clip is even made")
        XCTAssertEqual(asked.sessions, 0, "the audio session is speaking practice's: it is not touched")
        XCTAssertNil(player.currentID)
        // A call already playing is stopped by the next request even when that one is refused.
        asked.busy = false
        XCTAssertEqual(player.play(id: "koala-qld"), .played)
        asked.busy = true
        XCTAssertEqual(player.play(id: "koala-vic"), .speechBusy)
        XCTAssertEqual(asked.clips[0].halts, 1)
        XCTAssertEqual(asked.clips.count, 1)
        XCTAssertEqual(asked.sessions, 1)
    }

    @MainActor
    func testThePlayerRefusesWhenSwitchedOffNotInFrontOrUnknown() {
        let asked = Asked()
        let player = player(asked)
        asked.on = false
        XCTAssertEqual(player.play(id: "koala-qld"), .switchedOff)
        asked.on = true
        asked.active = false
        XCTAssertEqual(player.play(id: "koala-qld"), .notActive)
        asked.active = true
        XCTAssertEqual(player.play(id: "koala-joey"), .unknown, "switched off in the index")
        XCTAssertEqual(player.play(id: "../koala-nsw"), .unknown)
        XCTAssertEqual(player.play(id: "sihek"), .unknown)
        XCTAssertTrue(asked.names.isEmpty && asked.sessions == 0)
        // A file that will not play is reported, and nothing is left "playing".
        asked.clipsStart = false
        XCTAssertEqual(player.play(id: "koala-qld"), .failed)
        XCTAssertNil(player.currentID)
        // With no index nothing plays at all.
        let empty = AnimalSoundPlayer(playable: AnimalSounds.playableIDs(from: nil), soundsOn: { true }, appActive: { true }, speechBusy: { false },
                                      makeClip: { _ in FakeClip() }, prepareSession: {}, watchesApp: false)
        XCTAssertEqual(empty.play(id: "koala-qld"), .unknown)
    }

    @MainActor
    func testASpeechCoachAtRestIsNotBusy() {
        let coach = SpeechCoach()
        XCTAssertFalse(coach.isBusy)
        XCTAssertFalse(SpeechCoach.anyBusy)
    }
}
