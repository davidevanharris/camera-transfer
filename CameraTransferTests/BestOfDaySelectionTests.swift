import XCTest
@testable import CameraTransfer

/// Best of the day, list selection: one per burst, look-alike cap, people / not-people quota with
/// shortfall, time and camera spread, video cap, determinism, settings migration and reasons.
/// Synthetic ids and feature prints only.
final class BestOfDaySelectionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: name) }

    /// A unit feature print along `axis` with a little of the next axis (`mix`): same axis and mix =
    /// distance 0; different axes = distance about 1.4.
    private func print(_ axis: Int, mix: Float = 0) -> Data {
        var values = [Float](repeating: 0, count: 64)
        values[axis % 64] = 1
        values[(axis + 1) % 64] = mix
        return FeaturePrintMath.quantize(values)
    }

    private func entry(_ name: String, score: Double, people: Bool = false, minutes: Double = 0, scene: Int? = nil,
                       kind: BestMediaKind = .photo, camera: String? = nil, pinned: Bool = false,
                       members: [String] = []) -> BestScored {
        var user = BestUserState()
        user.favorite = pinned
        let candidate = BestCandidate(id: id(name), time: t0.addingTimeInterval(minutes * 60), featurePrint: scene.map { print($0) },
                                      assessment: BestAssessment(), user: user, kind: kind, isPeople: people, camera: camera,
                                      groupMembers: members.map(id))
        return BestScored(candidate: candidate, normalised: [:], score: score)
    }

    private func settings(length: Int, balance: BestPeopleBalance = .balanced, variety: BestVariety = .normal) -> BestOfDaySettings {
        var settings = BestOfDaySettings()
        settings.listLength = length
        settings.peopleBalance = balance
        settings.apply(variety)
        settings.spreadPenalty = 0
        return settings
    }

    // MARK: Defaults

    func testDefaults() {
        let settings = BestOfDaySettings()
        XCTAssertEqual(settings.listLength, 100)
        XCTAssertEqual(BestOfDaySettings.listLengthChoices, [20, 50, 100, 200])
        XCTAssertEqual(settings.peopleBalance, .balanced)
        XCTAssertEqual(settings.peopleBalance.share, 0.5)
        XCTAssertEqual(settings.variety, .normal)
        XCTAssertEqual(settings.maxVideos, 10)
    }

    func testOldSettingsLoadWithNewDefaults() throws {
        let old = #"{"aestheticsWeight":1.5,"sharpnessWeight":1,"eyesWeight":0.6,"peopleWeight":0.5,"subjectWeight":0.4,"exposureWeight":0.3,"otherWeight":0.5,"editedBoost":0.03,"listLength":20,"perSceneCap":2,"sceneDistance":0.4,"spreadPenalty":0.08}"#
        let decoded = try JSONDecoder().decode(BestOfDaySettings.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.aestheticsWeight, 1.5, "saved weights are kept")
        XCTAssertEqual(decoded.listLength, 100, "the old default length becomes the new default")
        XCTAssertEqual(decoded.variety, .normal)
        XCTAssertEqual(decoded.spreadPenalty, BestVariety.normal.spreadPenalty)
        var changed = BestOfDaySettings()
        changed.listLength = 50
        changed.peopleBalance = .more
        changed.gridLayout = true
        let round = try JSONDecoder().decode(BestOfDaySettings.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(round, changed, "choices are remembered")
    }

    // MARK: People

    func testPeopleClassification() {
        var analysis = FrameAnalysis()
        XCTAssertFalse(BestPeople.isPeople(analysis), "nothing found: not people")
        XCTAssertFalse(BestPeople.isPeople(nil))
        analysis.faces = [CullFace(box: NormRect(x: 0.5, y: 0.5, width: 0.02, height: 0.02))]
        XCTAssertFalse(BestPeople.isPeople(analysis), "a tiny face is uncertain: not people")
        analysis.faces = [CullFace(box: NormRect(x: 0.4, y: 0.2, width: 0.1, height: 0.12))]
        XCTAssertTrue(BestPeople.isPeople(analysis))
        analysis.subjectMethod = .animalPose
        analysis.faces = [CullFace(box: NormRect(x: 0.4, y: 0.2, width: 0.05, height: 0.06))]
        XCTAssertFalse(BestPeople.isPeople(analysis), "a small 'face' on a cat or dog is not a person")
        analysis.faces = []
        analysis.humanBodies = [CullBody(box: NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.5), confidence: 0.9)]
        XCTAssertTrue(BestPeople.isPeople(analysis), "a person seen from behind")
        analysis.humanBodies = [CullBody(box: NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.5), confidence: 0.3)]
        XCTAssertFalse(BestPeople.isPeople(analysis), "an unsure body leans not people")
    }

    func testCandidatesCarryPeopleCameraAndGroup() {
        var face = FrameAnalysis()
        face.subjectMethod = .foregroundMask
        face.faces = [CullFace(box: NormRect(x: 0.3, y: 0.2, width: 0.2, height: 0.25), quality: 0.6, smiling: true, eyeClosed: false)]
        let rank = FrameRank(score: 1, relativeSharpness: 1, sharpnessRank: 1, suggestion: .best)
        let groups = [BestGroup(frameIDs: [id("a"), id("b"), id("c")], bestID: id("b"), isSimilarShots: true,
                                ranks: [id("a"): rank, id("b"): rank, id("c"): rank])]
        let built = BestOfDay.candidates(groups: groups, analyses: [id("a"): face, id("b"): face, id("c"): face],
                                         users: [:], dates: [:], assessors: [OnDeviceSignalsAssessor()], config: CullConfig(),
                                         cameras: [id("b"): "OM-3"])
        XCTAssertEqual(built.candidates.map(\.id), [id("b")], "one pick per burst: the group's best")
        XCTAssertEqual(built.candidates.first?.groupMembers, [id("a"), id("c")])
        XCTAssertEqual(built.candidates.first?.isPeople, true)
        XCTAssertEqual(built.candidates.first?.camera, "OM-3")
        XCTAssertEqual(built.candidates.first?.assessment.signals[.framing], 1, "the face is whole in the frame")
    }

    // MARK: Look-alikes

    func testOnePerGroupAlternativesAreOffered() {
        let picks = BestOfDay.run([BestCandidate(id: id("best"), time: t0, featurePrint: print(1), assessment: BestAssessment(),
                                                 user: BestUserState(), groupSize: 7, isSimilarShots: true,
                                                 groupMembers: ["f1", "f2", "f3", "f4", "f5", "f6"].map(id))],
                                  settings: settings(length: 10)).suggestions
        XCTAssertEqual(picks.count, 1)
        XCTAssertEqual(picks[0].similar.count, 6, "+6 similar")
    }

    func testSimilarityCapAcrossGroups() {
        // Four near-identical scenes (same bird, same branch, minutes apart) and two different scenes.
        let list = [
            entry("bird1", score: 0.95, minutes: 0, scene: 1),
            entry("bird2", score: 0.94, minutes: 5, scene: 1),
            entry("bird3", score: 0.93, minutes: 10, scene: 1),
            entry("bird4", score: 0.92, minutes: 15, scene: 1),
            entry("lake", score: 0.5, minutes: 60, scene: 5),
            entry("hill", score: 0.4, minutes: 120, scene: 9)
        ]
        let normal = BestSelector.select(list, settings: settings(length: 6))
        XCTAssertEqual(normal.picks.filter { $0.id.rawValue.hasPrefix("bird") }.count, 2, "Normal: at most two of one scene")
        let more = BestSelector.select(list, settings: settings(length: 6, variety: .more))
        XCTAssertEqual(more.picks.map(\.id.rawValue), ["bird1", "lake", "hill"], "More variety: one per scene")
        XCTAssertEqual(more.heldBack[id("bird1")], [id("bird2"), id("bird3"), id("bird4")], "held back under the pick, best first")
        XCTAssertTrue(more.notes.contains { $0.contains("3 more look too much like") })
    }

    func testRedundancyPenaltyPrefersADifferentSceneOfSimilarScore() {
        var settings = settings(length: 2, variety: .normal)
        settings.perSceneCap = 5
        let list = [
            entry("a", score: 0.9, scene: 1),
            entry("a2", score: 0.85, minutes: 3, scene: 1),
            entry("b", score: 0.8, minutes: 6, scene: 7)
        ]
        XCTAssertEqual(BestSelector.select(list, settings: settings).picks.map(\.id.rawValue), ["a", "b"])
    }

    // MARK: Quota

    func testBalancedQuotaKeepsPrefixesMixed() {
        var list: [BestScored] = []
        for index in 0..<20 {
            // Non-people score higher than people, so without the quota the list would be all scenery.
            list.append(entry("o\(index)", score: 0.95 - Double(index) * 0.01, scene: index))
            list.append(entry("p\(index)", score: 0.7 - Double(index) * 0.01, people: true, scene: index + 32))
        }
        let selection = BestSelector.select(list, settings: settings(length: 20))
        XCTAssertEqual(selection.picks.count, 20)
        XCTAssertEqual(selection.peoplePicked, 10)
        XCTAssertEqual(selection.othersPicked, 10)
        let firstTen = selection.picks.prefix(10).filter(\.candidate.isPeople).count
        XCTAssertGreaterThanOrEqual(firstTen, 3, "people appear early, not only at the end")
        XCTAssertTrue(selection.notes.isEmpty)
        let more = BestSelector.select(list, settings: settings(length: 20, balance: .more))
        XCTAssertEqual(more.peoplePicked, 14)
        let fewer = BestSelector.select(list, settings: settings(length: 20, balance: .fewer))
        XCTAssertEqual(fewer.peoplePicked, 6)
    }

    func testQuotaShortfallGivesPlacesToTheOtherSide() {
        var list: [BestScored] = []
        for index in 0..<3 { list.append(entry("p\(index)", score: 0.8, people: true, scene: index)) }
        for index in 0..<20 { list.append(entry("o\(index)", score: 0.7 - Double(index) * 0.01, scene: index + 10)) }
        let selection = BestSelector.select(list, settings: settings(length: 10))
        XCTAssertEqual(selection.picks.count, 10)
        XCTAssertEqual(selection.peoplePicked, 3)
        XCTAssertEqual(selection.notes.first, "Only 3 people photos scored well enough; the rest are scenery and wildlife.")
    }

    func testWeakPeoplePhotosDoNotFillTheQuota() {
        var list: [BestScored] = []
        for index in 0..<10 { list.append(entry("p\(index)", score: index < 2 ? 0.8 : 0.1, people: true, scene: index)) }
        for index in 0..<10 { list.append(entry("o\(index)", score: 0.75, scene: index + 10)) }
        let selection = BestSelector.select(list, settings: settings(length: 10))
        XCTAssertEqual(selection.peoplePicked, 2, "people photos under the floor are not added just to fill the quota")
        XCTAssertEqual(selection.othersPicked, 8)
        XCTAssertEqual(selection.notes.first, "Only 2 people photos scored well enough; the rest are scenery and wildlife.")
    }

    func testPinnedComeFirstAndDoNotCount() {
        let list = [entry("o1", score: 0.9, scene: 1), entry("mine", score: 0.1, scene: 2, pinned: true), entry("o2", score: 0.8, scene: 3)]
        let picks = BestSelector.select(list, settings: settings(length: 2)).picks.map(\.id.rawValue)
        XCTAssertEqual(picks, ["mine", "o1", "o2"])
    }

    // MARK: Spread

    func testTimeSpreadOverTheDay() {
        var settings = settings(length: 4)
        settings.spreadPenalty = 0.1
        var list: [BestScored] = []
        for index in 0..<6 { list.append(entry("m\(index)", score: 0.9 - Double(index) * 0.01, minutes: Double(index), scene: index)) }
        list.append(entry("evening", score: 0.82, minutes: 600, scene: 20))
        let picks = BestSelector.select(list, settings: settings).picks.map(\.id.rawValue)
        XCTAssertTrue(picks.contains("evening"), "a slightly weaker photo from another time of day gets in")
        XCTAssertEqual(picks.first, "m0")
    }

    func testCameraSpread() {
        var settings = settings(length: 8)
        settings.cameraSpreadWeight = 0.5
        var list: [BestScored] = []
        for index in 0..<8 { list.append(entry("a\(index)", score: 0.9 - Double(index) * 0.001, scene: index, camera: "A")) }
        for index in 0..<8 { list.append(entry("b\(index)", score: 0.85 - Double(index) * 0.001, scene: index + 10, camera: "B")) }
        let picks = BestSelector.select(list, settings: settings).picks
        XCTAssertGreaterThanOrEqual(picks.filter { $0.candidate.camera == "B" }.count, 3, "the second camera gets places")
    }

    func testVideoCap() {
        var settings = settings(length: 10)
        settings.videoShare = .some
        var list: [BestScored] = []
        for index in 0..<5 { list.append(entry("v\(index)", score: 0.99, scene: index, kind: .video)) }
        for index in 0..<20 { list.append(entry("o\(index)", score: 0.5, scene: index + 10)) }
        let selection = BestSelector.select(list, settings: settings)
        XCTAssertEqual(selection.videosPicked, 1, "10% of 10")
        settings.videoShare = .none
        XCTAssertEqual(BestSelector.select(list, settings: settings).videosPicked, 0)
    }

    func testDeterministic() {
        var list: [BestScored] = []
        for index in 0..<30 {
            list.append(entry("x\(index)", score: Double(index % 7) / 10, people: index % 3 == 0, minutes: Double(index * 7),
                              scene: index % 5, camera: index % 2 == 0 ? "A" : "B"))
        }
        var reversed = Array(list.reversed())
        reversed.swapAt(0, 10)
        let s = settings(length: 12)
        XCTAssertEqual(BestSelector.select(list, settings: s).picks.map(\.id), BestSelector.select(reversed, settings: s).picks.map(\.id))
    }

    // MARK: Reasons

    func testPeopleReason() {
        var facts = BestFacts()
        facts.faces = 4
        facts.smilingEyesOpen = 3
        facts.eyesOpen = true
        let candidate = BestCandidate(id: id("g"), time: t0, featurePrint: nil, assessment: BestAssessment(signals: [:], exclusion: nil, facts: facts),
                                      user: BestUserState(), groupSize: 14, isSimilarShots: true, isPeople: true)
        let text = BestOfDayExplainer.reason(BestScored(candidate: candidate, normalised: [.aesthetics: 0.9], score: 0.9), settings: BestOfDaySettings())
        XCTAssertEqual(text, "Everyone's eyes are open and 3 of 4 are smiling. Best of 14 similar shots.")
        facts.smilingEyesOpen = 1
        facts.faces = 1
        XCTAssertEqual(BestOfDayExplainer.peopleSentence(facts), "Smiling with eyes open.")
    }
}
