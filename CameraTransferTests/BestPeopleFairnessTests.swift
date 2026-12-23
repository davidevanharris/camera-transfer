import XCTest
@testable import CameraTransfer

/// Best Photos / Best of the day: photos of people are judged against photos of people, a group by its worst
/// important face, blinks lose to the open-eyes frame of the same moment, and a mixed day gives a balanced
/// list. Synthetic signal values and feature prints only (no photos, no real faces).
final class BestPeopleFairnessTests: XCTestCase {
    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: name) }

    /// A unit feature print along `axis`: same axis = distance 0; different axes = distance about 1.4.
    private func print(_ axis: Int) -> Data {
        var values = [Float](repeating: 0, count: 64)
        values[axis % 64] = 1
        return FeaturePrintMath.quantize(values)
    }

    private func face(_ height: Double, closed: Bool = false, smiling: Bool = false) -> CullFace {
        CullFace(box: NormRect(x: 0.3, y: 0.3, width: height * 0.8, height: height), quality: 0.6, smiling: smiling,
                 eyeClosed: closed)
    }

    private func personFacts(eyesOpen: Bool = true, blink: Bool = false, sharpOnFace: Bool = false) -> BestFacts {
        var facts = BestFacts()
        facts.kind = .person
        facts.faces = 1
        facts.clearFaces = 1
        facts.tallestFace = 0.2
        facts.lookingAtCamera = 1
        facts.eyesOpen = eyesOpen
        facts.blink = blink
        facts.headMeasured = sharpOnFace
        facts.sharpnessOnFace = sharpOnFace
        return facts
    }

    private func candidate(_ name: String, _ signals: [BestSignal: Double], people: Bool, facts: BestFacts = BestFacts(),
                           scene: Int) -> BestCandidate {
        var assessment = BestAssessment()
        assessment.signals = signals
        assessment.facts = facts
        return BestCandidate(id: id(name), time: nil, featurePrint: print(scene), assessment: assessment,
                             user: BestUserState(), isPeople: people)
    }

    /// What Best Photos switches on for its run.
    private func bestPhotosSettings(length: Int) -> BestOfDaySettings {
        var settings = BestOfDaySettings()
        settings.listLength = length
        settings.spreadPenalty = 0
        settings.peopleBonus = BestPhotosPeople.strength
        settings.peopleShareFloor = BestPhotosPeople.minimumShare
        return settings
    }

    // MARK: Faces that matter, worst face

    func testStrangerFarBehindDoesNotDecideEveryonesEyes() {
        let config = CullConfig()
        let faces = [face(0.3), face(0.12), face(0.05, closed: true)]
        XCTAssertEqual(BestPeopleQuality.important(faces).count, 2, "the small face far behind is left out")
        XCTAssertEqual(BestPeopleQuality.eyesSignal(faces, config: config), 1)
        XCTAssertFalse(BestPeopleQuality.hasBlink(faces, config: config))
        let tiny = [face(0.02), face(0.03)]
        XCTAssertEqual(BestPeopleQuality.important(tiny).count, 2, "no clear face: every face counts, as before")
    }

    func testOneBlinkInAGroupMakesTheEyesSignalZero() {
        var analysis = FrameAnalysis()
        analysis.subjectMethod = .foregroundMask
        analysis.faces = [face(0.2, smiling: true), face(0.18, smiling: true), face(0.19, closed: true)]
        let assessed = OnDeviceSignalsAssessor().assess(BestFrameContext(id: id("g"), analysis: analysis), config: CullConfig())
        XCTAssertEqual(assessed.signals[.eyesOpen], 0, "judged by the worst important face")
        XCTAssertEqual(assessed.facts.eyesOpen, false)
        XCTAssertTrue(assessed.facts.blink)
        XCTAssertEqual(assessed.facts.faces, 3)
        XCTAssertEqual(assessed.facts.smilingEyesOpen, 2)

        analysis.faces = [face(0.2, smiling: true), face(0.18), face(0.19)]
        let open = OnDeviceSignalsAssessor().assess(BestFrameContext(id: id("o"), analysis: analysis), config: CullConfig())
        XCTAssertEqual(open.signals[.eyesOpen], 1)
        XCTAssertEqual(open.facts.eyesOpen, true)
        XCTAssertFalse(open.facts.blink)
    }

    func testCoreImageBlinkIsOnlyASecondVoteOnLargeFrontalFaces() {
        let config = CullConfig()
        var small = face(0.06, closed: true)
        XCTAssertNil(BestPeopleQuality.eyesOpen(small, config: config), "a small face's blink flag alone is not trusted")
        small.eyeAspect = 0.3
        XCTAssertEqual(BestPeopleQuality.eyesOpen(small, config: config), true, "the landmark eye opening decides")
        var large = face(0.2, closed: true)
        XCTAssertEqual(BestPeopleQuality.eyesOpen(large, config: config), false)
        large.eyeAspect = 0.3
        XCTAssertNil(BestPeopleQuality.eyesOpen(large, config: config), "landmarks and the flag disagree: unknown")
        large.eyeAspect = 0.05
        XCTAssertEqual(BestPeopleQuality.eyesOpen(large, config: config), false)
        var turned = face(0.2, closed: true)
        turned.yaw = 40 * Double.pi / 180
        XCTAssertNil(BestPeopleQuality.eyesOpen(turned, config: config), "a turned face's blink flag is not trusted")
    }

    func testFaceQualityWeighsTheForegroundMore() {
        var near = face(0.3)
        near.quality = 0.9
        var far = face(0.12)
        far.quality = 0.3
        let quality = BestPeopleQuality.faceQuality([near, far]) ?? 0
        XCTAssertGreaterThan(quality, 0.75, "the large face near the camera counts most")
        XCTAssertLessThan(quality, 0.9)
    }

    func testAestheticsOnlyBreaksTiesForPeople() {
        let settings = BestOfDaySettings()
        XCTAssertEqual(settings.weight(.aesthetics, kind: .person, isPeople: true), settings.aestheticsWeight * 0.25, accuracy: 1e-9)
        XCTAssertEqual(settings.weight(.aesthetics, kind: .animal, isPeople: false), settings.aestheticsWeight)
        XCTAssertGreaterThan(settings.weight(.eyesOpen), settings.weight(.aesthetics, kind: .person, isPeople: true))
    }

    // MARK: Ranked against their own kind

    func testIndoorPeoplePhotosAreRankedAgainstPeoplePhotos() {
        // Daylight wildlife: sharper and cleaner on every raw measure than any indoor people photo.
        var list: [BestCandidate] = []
        for n in 0..<6 {
            list.append(candidate("w\(n)", [.sharpness: 0.8 + Double(n) * 0.02, .aesthetics: 0.4 + Double(n) * 0.02,
                                           .learnedTechnical: 0.8, .exposure: 0.99], people: false, scene: n))
        }
        for n in 0..<6 {
            list.append(candidate("p\(n)", [.sharpness: 0.2 + Double(n) * 0.02, .aesthetics: Double(n) * 0.02,
                                           .learnedTechnical: 0.3 + Double(n) * 0.01, .exposure: 0.9],
                                  people: true, facts: personFacts(), scene: 20 + n))
        }
        let scored = Dictionary(uniqueKeysWithValues: BestOfDay.scored(list, settings: BestOfDaySettings()).map { ($0.id, $0) })
        let best = scored[id("p5")]!
        XCTAssertEqual(best.peers, .people)
        XCTAssertEqual(scored[id("w0")]?.peers, .others)
        XCTAssertEqual(best.normalised[.sharpness], 1, "the sharpest of the day's people photos")
        XCTAssertGreaterThanOrEqual(best.floorScore, BestOfDaySettings().quotaFloor, "not dropped by the quota floor")
    }

    func testFewPeoplePhotosAreRankedWithAllPhotos() {
        var list = (0..<6).map { candidate("w\($0)", [.sharpness: Double($0)], people: false, scene: $0) }
        list += (0..<2).map { candidate("p\($0)", [.sharpness: Double($0) + 0.5], people: true, scene: 20 + $0) }
        let normalised = BestOfDay.normaliseByPeers(list)
        XCTAssertTrue(normalised.peers.values.allSatisfy { $0 == .all }, "two people photos are too few to rank alone")
    }

    func testSharpFaceIndoorPhotoIsNotBeatenByAMerelySharperLandscape() {
        var landscape = BestFacts()
        landscape.kind = .landscape
        let list = [
            candidate("face", [.sharpness: 0.30, .aesthetics: 0.20, .exposure: 0.90], people: true,
                      facts: personFacts(sharpOnFace: true), scene: 1),
            candidate("p2", [.sharpness: 0.20, .aesthetics: 0.10, .exposure: 0.85], people: true, facts: personFacts(), scene: 2),
            candidate("p3", [.sharpness: 0.15, .aesthetics: 0.05, .exposure: 0.80], people: true, facts: personFacts(), scene: 3),
            candidate("p4", [.sharpness: 0.10, .aesthetics: 0.00, .exposure: 0.70], people: true, facts: personFacts(), scene: 4),
            candidate("sharper", [.sharpness: 0.60, .aesthetics: 0.25, .exposure: 0.95], people: false, facts: landscape, scene: 10),
            candidate("l2", [.sharpness: 0.50, .aesthetics: 0.10, .exposure: 0.93], people: false, facts: landscape, scene: 11),
            candidate("l3", [.sharpness: 0.80, .aesthetics: 0.50, .exposure: 0.97], people: false, facts: landscape, scene: 12),
            candidate("l4", [.sharpness: 0.90, .aesthetics: 0.60, .exposure: 0.99], people: false, facts: landscape, scene: 13)
        ]
        let settings = bestPhotosSettings(length: 2)
        let scored = Dictionary(uniqueKeysWithValues: BestOfDay.scored(list, settings: settings).map { ($0.id, $0) })
        XCTAssertGreaterThan(scored[id("face")]!.score, scored[id("sharper")]!.score)
        let run = BestOfDay.run(list, settings: settings)
        XCTAssertTrue(run.suggestions.contains { $0.id == id("face") })
        XCTAssertFalse(run.suggestions.contains { $0.id == id("sharper") })
        let reason = run.suggestions.first { $0.id == id("face") }?.reason
        XCTAssertEqual(reason, "Sharp face, eyes open. Vision's aesthetics score is the best of the day's people photos.")
    }

    // MARK: Blinks

    func testBlinkFrameLosesToTheOpenEyesFrameOfTheSameMoment() {
        var list = [
            // Same moment (same feature print): the blink frame is sharper and scores higher on aesthetics.
            candidate("blink", [.sharpness: 0.9, .aesthetics: 0.9, .eyesOpen: 0], people: true,
                      facts: personFacts(eyesOpen: false, blink: true), scene: 1),
            candidate("open", [.sharpness: 0.7, .aesthetics: 0.7, .eyesOpen: 1], people: true, facts: personFacts(), scene: 1)
        ]
        for n in 0..<4 {
            list.append(candidate("p\(n)", [.sharpness: 0.3, .aesthetics: 0.3, .eyesOpen: 1], people: true,
                                  facts: personFacts(), scene: 10 + n))
            list.append(candidate("w\(n)", [.sharpness: 0.5 + Double(n) * 0.1, .aesthetics: 0.5], people: false, scene: 30 + n))
        }
        let run = BestOfDay.run(list, settings: bestPhotosSettings(length: 10))
        let ids = run.suggestions.map(\.id)
        XCTAssertTrue(ids.contains(id("open")))
        XCTAssertFalse(ids.contains(id("blink")), "never suggested while the open-eyes frame of the moment exists")
        XCTAssertTrue(run.suggestions.first { $0.id == id("open") }?.similar.contains(id("blink")) == true,
                      "offered as a look-alike under the open-eyes frame")
    }

    func testBlinkFrameWithoutAnOpenEyesTwinCanStillBeSuggested() {
        let list = [
            candidate("blink", [.sharpness: 0.9], people: true, facts: personFacts(eyesOpen: false, blink: true), scene: 1),
            candidate("w", [.sharpness: 0.5], people: false, scene: 2)
        ]
        let ids = BestOfDay.run(list, settings: bestPhotosSettings(length: 5)).suggestions.map(\.id)
        XCTAssertTrue(ids.contains(id("blink")), "the only frame of its moment")
    }

    // MARK: Balance

    func testMixedDayOfWildlifeAndPeopleGivesABalancedList() {
        // Mostly wildlife (12) and some people (8), all different scenes. Wildlife is sharper on raw values.
        var list: [BestCandidate] = []
        for n in 0..<12 {
            list.append(candidate("w\(n)", [.sharpness: 0.6 + Double(n) * 0.03, .aesthetics: 0.3 + Double(n) * 0.03],
                                  people: false, scene: n))
        }
        for n in 0..<8 {
            list.append(candidate("p\(n)", [.sharpness: 0.1 + Double(n) * 0.03, .aesthetics: Double(n) * 0.02],
                                  people: true, facts: personFacts(), scene: 20 + n))
        }
        let settings = bestPhotosSettings(length: 10)
        let selection = BestSelector.select(BestOfDay.scored(list, settings: settings), settings: settings)
        XCTAssertEqual(selection.picks.count, 10)
        XCTAssertEqual(selection.peoplePicked, 5, "half: the people share's minimum, though only 40% show people")
        XCTAssertEqual(selection.othersPicked, 5)
        XCTAssertTrue(selection.notes.isEmpty)
    }

    func testPeopleShareFollowsWhatWasShotWithinLimits() {
        let share = { (people: Int) in
            BestPeopleQuality.peopleShare(setting: 0.5, minimum: BestPhotosPeople.minimumShare,
                                          maximum: BestPhotosPeople.maximumShare, peopleCandidates: people, total: 100)
        }
        XCTAssertEqual(share(10), 0.5, accuracy: 1e-9, "few people photos: still at least half the places")
        XCTAssertEqual(share(60), 0.6, accuracy: 1e-9, "proportional in between")
        XCTAssertEqual(share(95), 0.75, accuracy: 1e-9, "wildlife and scenery keep a quarter")
        XCTAssertEqual(BestPeopleQuality.peopleShare(setting: 0.3, minimum: 0, maximum: 0.75, peopleCandidates: 90, total: 100),
                       0.3, "Best of the Day: the setting alone")
        XCTAssertEqual(BestPeopleQuality.peopleShare(setting: 0.7, minimum: 0.5, maximum: 0.75, peopleCandidates: 10, total: 100),
                       0.7, accuracy: 1e-9, "never below the setting")
    }

    // MARK: Words

    func testStandingNamesWhatItWasComparedWith() {
        XCTAssertEqual(BestOfDayExplainer.standing(1), "the best of the day")
        XCTAssertEqual(BestOfDayExplainer.standing(0.85), "in the day's top 15%")
        XCTAssertEqual(BestOfDayExplainer.standing(1, peers: .people), "the best of the day's people photos")
        XCTAssertEqual(BestOfDayExplainer.standing(0.85, peers: .others), "in the top 15% of the day's photos without people")
        var facts = personFacts(sharpOnFace: true)
        XCTAssertEqual(BestOfDayExplainer.signalSentence(.sharpness, value: 0.9, facts: facts, peers: .people),
                       "Face sharpness is in the top 10% of the day's people photos.")
        XCTAssertEqual(BestOfDayExplainer.peopleSentence(facts, sharpFace: true), "Sharp face, eyes open.")
        facts.smilingEyesOpen = 1
        XCTAssertEqual(BestOfDayExplainer.peopleSentence(facts, sharpFace: true), "Sharp face, smiling with eyes open.")
        facts.eyesOpen = false
        facts.smilingEyesOpen = 0
        XCTAssertEqual(BestOfDayExplainer.peopleSentence(facts, sharpFace: true), "Sharp face.")
        XCTAssertNil(BestOfDayExplainer.peopleSentence(facts), "nothing measured to praise")
    }
}
