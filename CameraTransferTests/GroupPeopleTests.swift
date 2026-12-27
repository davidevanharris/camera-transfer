import XCTest
@testable import CameraTransfer

/// Group photos (GroupPeople.swift): everyone smiling, eyes open and looking at the camera, in Cull (best of
/// a burst) and Best Photos. Synthetic face measurements only: no photos, no real faces, nobody identified.
final class GroupPeopleTests: XCTestCase {
    private let config = CullConfig()
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "group\(n)") }

    /// A face at `x` with the three facts set: eyes from the landmark opening and Core Image's flag, looking
    /// from the head pose (0 or 46 degrees), smiling from Core Image.
    private func person(_ x: Double, smile: Bool = true, eyes: Bool = true, looking: Bool = true,
                        height: Double = 0.15, quality: Double = 0.6) -> CullFace {
        var face = CullFace(box: NormRect(x: x, y: 0.3, width: height * 0.75, height: height), quality: quality,
                            smiling: smile, eyeClosed: !eyes, eyeAspect: eyes ? 0.3 : 0.05, sharpness: 1)
        face.yaw = looking ? 0 : 0.8
        face.pitch = 0
        return face
    }

    private func frame(_ faces: [CullFace], sharpness: Double = 1) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectSharpness = sharpness
        a.subjectMethod = .foregroundMask
        a.meanLuma = 0.45
        a.faces = faces
        a.faceCount = faces.count
        return a
    }

    private func rank(_ frames: [FrameAnalysis]) -> [CullContentID: FrameRank] {
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, analysis) in frames.enumerated() { analyses[id(index)] = analysis }
        return CullRanker.rank(frameIDs: frames.indices.map(id), analyses: analyses, config: config)
    }

    private func score(_ faces: [CullFace], reference: Int = 0) -> GroupPeopleScore {
        GroupPeople.score(faces, reference: reference, config: config)!
    }

    // MARK: Facts per face

    func testThreeFactsPerFace() {
        let good = GroupPeople.facts(person(0.1), config: config)
        XCTAssertEqual(good, GroupFaceFacts(smiling: true, eyesOpen: true, looking: true))
        XCTAssertTrue(good.allGood)
        XCTAssertEqual(GroupPeople.facts(person(0.1, eyes: false), config: config).eyesOpen, false)
        XCTAssertEqual(GroupPeople.facts(person(0.1, looking: false), config: config).looking, false)
        XCTAssertEqual(GroupPeople.facts(person(0.1, smile: false), config: config).smiling, false)

        // Looking: head pose bands (yes up to 20 degrees, no from 30, unknown between) and pupils.
        var face = person(0.1)
        face.yaw = 25 * Double.pi / 180
        XCTAssertNil(GroupPeople.looking(face), "between the limits: unknown")
        face.yaw = 10 * Double.pi / 180
        face.pitch = 35 * Double.pi / 180
        XCTAssertEqual(GroupPeople.looking(face), false, "head tilted far down")
        face.pitch = 0
        face.pupilOffset = 0.8
        XCTAssertEqual(GroupPeople.looking(face), false, "frontal head, eyes clearly to the side")
        face.pupilOffset = 0.2
        XCTAssertEqual(GroupPeople.looking(face), true)
        var pupilsOnly = CullFace(box: face.box, pupilOffset: 0.1)
        XCTAssertEqual(GroupPeople.looking(pupilsOnly), true, "no head pose: centred pupils")
        pupilsOnly.pupilOffset = nil
        XCTAssertNil(GroupPeople.looking(pupilsOnly), "nothing measured: unknown")

        // Unknown is never counted as yes.
        let unmeasured = CullFace(box: face.box, quality: 0.5)
        let facts = GroupPeople.facts(unmeasured, config: config)
        XCTAssertNil(facts.smiling)
        XCTAssertNil(facts.eyesOpen)
        XCTAssertNil(facts.looking)
        XCTAssertFalse(facts.allGood)

        // Head pose and pupils never measured (an older analysis): judged on smiling and eyes only...
        var old = person(0.1)
        old.yaw = nil
        old.pitch = nil
        XCTAssertTrue(GroupPeople.facts(old, config: config).allGood)
        // ...but measured and in between the limits: not counted as good.
        var between = person(0.1)
        between.yaw = 25 * Double.pi / 180
        XCTAssertFalse(GroupPeople.facts(between, config: config).allGood)
    }

    func testSmallCutOffAndBystanderFacesAreNotCounted() {
        let main = [person(0.1, height: 0.2), person(0.4, height: 0.18)]
        let tiny = person(0.7, height: 0.03)                     // below the clear-face height
        let bystander = person(0.8, eyes: false, height: 0.06)    // a third of the tallest face: behind the group
        var cut = person(0.9, height: 0.2)
        cut.box.x = 0.92                                          // 0.15 wide: about half outside the frame
        let counted = GroupPeople.counted(main + [tiny, bystander, cut])
        XCTAssertEqual(counted.count, 2)
        XCTAssertEqual(GroupPeople.visibleShare(cut.box), 0.08 / 0.15, accuracy: 1e-9)
        let result = score(main + [tiny, bystander, cut])
        XCTAssertTrue(result.everyone, "the blinking bystander does not spoil everyone")
        XCTAssertEqual(result.reference, 2)
        // Someone at the far end of a table (over a third of the tallest face) still counts.
        XCTAssertEqual(GroupPeople.counted(main + [person(0.7, height: 0.08)]).count, 3)
        // A face slightly over the edge still counts.
        var edge = person(0.0, height: 0.2)
        edge.box.x = -0.02
        XCTAssertEqual(GroupPeople.counted([edge, person(0.5)]).count, 2)
    }

    // MARK: Group score order

    func testEveryoneBeatsAnyPartialShare() {
        let everyone = score([person(0.1), person(0.3), person(0.5)])
        let partial = score([person(0.1), person(0.3), person(0.5, looking: false)])
        XCTAssertTrue(everyone.everyone)
        XCTAssertFalse(partial.everyone)
        XCTAssertTrue(everyone.isBetter(than: partial))
        XCTAssertGreaterThan(everyone.value, partial.value)
        XCTAssertGreaterThan(everyone.rankKey, partial.rankKey)
        // Two of two beats four of five.
        let pair = score([person(0.1), person(0.5)])
        let five = score([person(0.05), person(0.25), person(0.45), person(0.65), person(0.85, eyes: false)])
        XCTAssertTrue(pair.isBetter(than: five))
        XCTAssertGreaterThan(pair.rankKey, five.rankKey)
    }

    func testHigherShareWins() {
        let three = score([person(0.05), person(0.25), person(0.45), person(0.65, smile: false)])
        let two = score([person(0.05), person(0.25), person(0.45, smile: false), person(0.65, smile: false)])
        XCTAssertEqual(three.share, 0.75, accuracy: 1e-9)
        XCTAssertEqual(two.share, 0.5, accuracy: 1e-9)
        XCTAssertTrue(three.isBetter(than: two))
        XCTAssertGreaterThan(three.value, two.value)
        // A higher share beats better soft counts.
        let softBetter = score([person(0.05), person(0.25), person(0.45, smile: false), person(0.65, smile: false)])
        let shareBetter = score([person(0.05), person(0.25), person(0.45), person(0.65, smile: false, eyes: false, looking: false)])
        XCTAssertTrue(shareBetter.isBetter(than: softBetter))
        XCTAssertGreaterThan(shareBetter.value, softBetter.value)
        XCTAssertGreaterThan(shareBetter.rankKey, softBetter.rankKey)
    }

    func testBlinkIsWorseThanAMissingSmile() {
        let blink = score([person(0.1), person(0.3), person(0.5, eyes: false)])
        let noSmile = score([person(0.1), person(0.3), person(0.5, smile: false)])
        XCTAssertEqual(blink.share, noSmile.share, accuracy: 1e-9)
        XCTAssertTrue(noSmile.isBetter(than: blink))
        XCTAssertGreaterThan(noSmile.value, blink.value)
        XCTAssertGreaterThan(noSmile.rankKey, blink.rankKey)
        // Looking comes before smiling.
        let away = score([person(0.1), person(0.3), person(0.5, looking: false)])
        XCTAssertTrue(noSmile.isBetter(than: away))
        XCTAssertTrue(away.isBetter(than: blink))
    }

    func testValueAndRankKeyFollowTheOrderForManyCombinations() {
        // Every combination of facts for a group of three at a common reference: the numbers agree with isBetter.
        var all: [GroupPeopleScore] = []
        let options: [(Bool, Bool, Bool)] = [(true, true, true), (false, true, true), (true, false, true), (true, true, false), (false, false, false)]
        for a in options { for b in options { for c in options {
            all.append(score([person(0.1, smile: a.0, eyes: a.1, looking: a.2),
                              person(0.4, smile: b.0, eyes: b.1, looking: b.2),
                              person(0.7, smile: c.0, eyes: c.1, looking: c.2)]))
        } } }
        for x in all {
            for y in all where x.isBetter(than: y) {
                XCTAssertGreaterThan(x.value, y.value)
                XCTAssertGreaterThan(x.rankKey, y.rankKey)
            }
        }
    }

    // MARK: Missing person

    func testStableCount() {
        XCTAssertEqual(GroupPeople.stableCount([3, 3, 3, 2]), 3)
        XCTAssertEqual(GroupPeople.stableCount([3, 3, 3, 4]), 3, "one stray extra face does not raise it")
        XCTAssertEqual(GroupPeople.stableCount([3, 2]), 3, "two frames: the largest")
        XCTAssertEqual(GroupPeople.stableCount([1, 1, 1, 0]), 1)
        XCTAssertEqual(GroupPeople.stableCount([]), 0)
    }

    func testFrameWithSomeoneMissingDoesNotWinOnAFullShareOfFewerPeople() {
        // Three people in three frames; in frame 3 one of them turned away out of the face detector's reach.
        // Frame 3's two are perfect, but the third person is missing: it is judged out of three.
        let frames = [
            frame([person(0.1), person(0.4), person(0.7, smile: false)]),
            frame([person(0.1), person(0.4, eyes: false), person(0.7, smile: false)]),
            frame([person(0.1), person(0.4, smile: false), person(0.7, smile: false)]),
            frame([person(0.1), person(0.4)])
        ]
        let ranks = rank(frames)
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
        XCTAssertNotEqual(ranks[id(3)]?.suggestion, .best)
        let missing = ranks[id(3)]?.why.people?.group
        XCTAssertEqual(missing?.reference, 3)
        XCTAssertEqual(missing?.missing, 1)
        XCTAssertFalse(missing?.everyone ?? true)
        XCTAssertGreaterThan(ranks[id(0)]!.score, ranks[id(3)]!.score)
    }

    // MARK: Cull

    func testCullPicksTheFrameWhereEveryoneIsGoodAndSaysWhy() {
        let frames = [
            frame([person(0.05), person(0.3), person(0.55, eyes: false), person(0.8)]),
            frame([person(0.05), person(0.3), person(0.55), person(0.8)], sharpness: 0.97),
            frame([person(0.05), person(0.3, looking: false), person(0.55), person(0.8, smile: false)])
        ]
        let ranks = rank(frames)
        XCTAssertEqual(ranks[id(1)]?.suggestion, .best)
        let caption = CullExplainer.caption(why: ranks[id(1)]!.why, suggestion: .best, decision: .undecided) ?? ""
        XCTAssertTrue(caption.hasSuffix("All 4 smiling, eyes open and looking at the camera."), caption)
        XCTAssertTrue((1...2).contains(CullExplainer.sentenceCount(caption)), caption)
        let blinked = CullExplainer.caption(why: ranks[id(0)]!.why, suggestion: .soft, decision: .undecided)
        XCTAssertEqual(blinked, "Another frame has more people smiling, eyes open and looking at the camera (4 of 4; this one 3 of 4).")
    }

    func testBlurAndMissedFocusStillWinOverTheGroupScore() {
        // Everyone good but half as sharp: the sharp frame with a blink wins.
        let blurred = rank([
            frame([person(0.1), person(0.4), person(0.7)], sharpness: 0.5),
            frame([person(0.1), person(0.4, eyes: false), person(0.7, smile: false)])
        ])
        XCTAssertEqual(blurred[id(1)]?.suggestion, .best)
        XCTAssertNotEqual(blurred[id(0)]?.suggestion, .best)

        // Everyone good but focus on the background: never the pick.
        var missed = frame([person(0.1), person(0.4), person(0.7)])
        missed.subjectFocus = SubjectFocusMeasure(subject: 0.5, elsewhere: 1)
        var fine = frame([person(0.1), person(0.4, eyes: false), person(0.7, looking: false)], sharpness: 0.9)
        fine.subjectFocus = SubjectFocusMeasure(subject: 1, elsewhere: 0.9)
        let ranks = rank([missed, fine])
        XCTAssertTrue(ranks[id(0)]?.why.focusMissed ?? false)
        XCTAssertNotEqual(ranks[id(0)]?.suggestion, .best)
        XCTAssertEqual(ranks[id(1)]?.suggestion, .best)
    }

    /// The people bonus exactly as it was computed before group scoring (the reference for "unchanged").
    private func legacyBonuses(_ faces: [CullContentID: [CullFace]], frameCount: Int) -> [CullContentID: Double] {
        let withFaces = faces.filter { !$0.value.isEmpty }
        guard frameCount > 0, Double(withFaces.count) >= Double(frameCount) / 2 else { return [:] }
        let maxSharpness = withFaces.values.flatMap { $0 }.compactMap(\.sharpness).max() ?? 0
        var scores: [CullContentID: CullPeopleScoring.FrameScore] = [:]
        for (id, list) in withFaces {
            scores[id] = CullPeopleScoring.frameScore(list, maxFaceSharpness: maxSharpness, config: config)
        }
        let bestCount = scores.values.map(\.smilingEyesOpen).max() ?? 0
        return scores.mapValues { score in
            let group = bestCount > 0 ? Double(score.smilingEyesOpen) / Double(bestCount) : 0
            return config.peopleWeight * (config.peopleGroupShare * group + (1 - config.peopleGroupShare) * score.flattering)
                + 0.01 * score.meanQuality
        }
    }

    func testSinglePersonAndNoPeopleBurstsAreUnchanged() {
        let single: [CullContentID: [CullFace]] = [
            id(0): [person(0.4, smile: true)],
            id(1): [person(0.4, smile: false, quality: 0.8)],
            id(2): [person(0.4, eyes: false, looking: false)]
        ]
        // One main face and a small bystander: still a one-person burst.
        let withBystander: [CullContentID: [CullFace]] = [
            id(0): [person(0.4, height: 0.3), person(0.8, height: 0.05)],
            id(1): [person(0.4, smile: false, height: 0.3), person(0.8, eyes: false, height: 0.05)]
        ]
        for faces in [single, withBystander] {
            let now = CullPeopleScoring.bonuses(faces, frameCount: faces.count, config: config)
            let before = legacyBonuses(faces, frameCount: faces.count)
            XCTAssertEqual(Set(now.keys), Set(before.keys))
            for (key, value) in before {
                XCTAssertEqual(now[key]?.bonus ?? -1, value, accuracy: 1e-12)
                XCTAssertNil(now[key]?.why.group)
            }
        }
        XCTAssertTrue(CullPeopleScoring.bonuses([id(0): [], id(1): []], frameCount: 2, config: config).isEmpty)
        // Single-person sentence as before.
        let ranks = rank([frame([person(0.4)]), frame([person(0.4, smile: false)], sharpness: 0.99)])
        XCTAssertNil(ranks[id(0)]?.why.people?.group)
        // No people: no people facts at all.
        let wildlife = rank([frame([]), frame([], sharpness: 0.9)])
        XCTAssertNil(wildlife[id(0)]?.why.people)
        XCTAssertNil(wildlife[id(1)]?.why.people)
    }

    // MARK: Best Photos

    private func assess(_ analysis: FrameAnalysis) -> BestAssessment {
        OnDeviceSignalsAssessor().assess(BestFrameContext(id: id(99), analysis: analysis), config: config)
    }

    private func candidate(_ n: Int, _ analysis: FrameAnalysis, sharpness: Double) -> BestCandidate {
        var assessment = assess(analysis)
        assessment.signals[.sharpness] = sharpness
        return BestCandidate(id: id(n), time: nil, featurePrint: nil, assessment: assessment,
                             user: BestUserState(), isPeople: BestPeople.isPeople(analysis))
    }

    func testBestPhotosGroupSignalOnlyForTwoOrMorePeople() {
        let group = assess(frame([person(0.1), person(0.5)]))
        XCTAssertNotNil(group.signals[.group])
        XCTAssertEqual(group.facts.group?.everyone, true)
        XCTAssertNil(assess(frame([person(0.4)])).signals[.group])
        XCTAssertNil(assess(frame([person(0.4, height: 0.3), person(0.8, height: 0.05)])).signals[.group], "bystander")
        XCTAssertNil(assess(frame([])).signals[.group])
        var missed = frame([person(0.1), person(0.5)])
        missed.subjectFocus = SubjectFocusMeasure(subject: 0.5, elsewhere: 1)
        XCTAssertNil(assess(missed).signals[.group], "missed focus: the group score does not count")
    }

    func testBestPhotosSingleAndNoPeopleScoresDoNotChange() {
        let candidates = [
            candidate(0, frame([person(0.4)]), sharpness: 0.9),
            candidate(1, frame([person(0.4, smile: false)]), sharpness: 0.8),
            candidate(2, frame([]), sharpness: 0.7),
            candidate(3, frame([]), sharpness: 0.95),
            candidate(4, frame([person(0.1), person(0.5)]), sharpness: 0.85),
            candidate(5, frame([person(0.1), person(0.5, eyes: false)]), sharpness: 0.85)
        ]
        var off = BestOfDaySettings()
        off.groupWeight = 0
        let on = BestOfDaySettings()
        let before = Dictionary(uniqueKeysWithValues: BestOfDay.scored(candidates, settings: off).map { ($0.id, $0.score) })
        let after = Dictionary(uniqueKeysWithValues: BestOfDay.scored(candidates, settings: on).map { ($0.id, $0.score) })
        for n in 0...3 { XCTAssertEqual(after[id(n)]!, before[id(n)]!, accuracy: 1e-12) }
        // The group photos: everyone good now ranks above the one with a blink by more than before.
        XCTAssertGreaterThan(after[id(4)]! - after[id(5)]!, before[id(4)]! - before[id(5)]!)
    }

    func testBestPhotosEveryoneGoodBeatsPartialAndSaysWhy() {
        let candidates = [
            candidate(0, frame([person(0.05), person(0.3), person(0.55), person(0.8)]), sharpness: 0.8),
            candidate(1, frame([person(0.05), person(0.3), person(0.55), person(0.8, looking: false)]), sharpness: 0.8),
            candidate(2, frame([person(0.05), person(0.3), person(0.55, smile: false), person(0.8, eyes: false)]), sharpness: 0.8)
        ]
        let scored = BestOfDay.scored(candidates, settings: BestOfDaySettings())
        let byID = Dictionary(uniqueKeysWithValues: scored.map { ($0.id, $0) })
        XCTAssertGreaterThan(byID[id(0)]!.score, byID[id(1)]!.score)
        XCTAssertGreaterThan(byID[id(1)]!.score, byID[id(2)]!.score)
        let reason = BestOfDayExplainer.reason(byID[id(0)]!, settings: BestOfDaySettings())
        XCTAssertTrue(reason.hasPrefix("All 4 smiling, eyes open and looking at the camera."), reason)
        let partial = BestOfDayExplainer.reason(byID[id(2)]!, settings: BestOfDaySettings())
        XCTAssertTrue(partial.hasPrefix("2 of 4 smiling, eyes open and looking at the camera; 1 blinking."), partial)
    }

    func testBestPhotosGroupScoreDoesNotLiftASoftPhoto() {
        let candidates = [
            candidate(0, frame([person(0.1), person(0.5)]), sharpness: 0.1),
            candidate(1, frame([person(0.1), person(0.5, eyes: false)]), sharpness: 0.9),
            candidate(2, frame([person(0.1), person(0.5, smile: false)]), sharpness: 0.8)
        ]
        let scored = BestOfDay.scored(candidates, settings: BestOfDaySettings())
        let soft = scored.first { $0.id == id(0) }!
        XCTAssertNil(soft.normalised[.group], "softest photo of the day: the group score is left out")
        XCTAssertNotNil(scored.first { $0.id == id(1) }!.normalised[.group])
    }

    func testOldSettingsWithoutTheGroupWeightLoad() throws {
        let data = Data(#"{"facingWeight": 0.4}"#.utf8)
        let settings = try JSONDecoder().decode(BestOfDaySettings.self, from: data)
        XCTAssertEqual(settings.facingWeight, 0.4)
        XCTAssertEqual(settings.groupWeight, BestOfDaySettings().groupWeight)
    }

    // MARK: Old saved analyses

    func testOldCachedFacesWithoutGazeOrSmileDecodeAsUnknown() throws {
        let json = #"""
        [{"box": {"x": 0.1, "y": 0.3, "width": 0.1, "height": 0.15}, "quality": 0.5, "eyeAspect": 0.3},
         {"box": {"x": 0.5, "y": 0.3, "width": 0.1, "height": 0.15}, "quality": 0.6}]
        """#
        let faces = try JSONDecoder().decode([CullFace].self, from: Data(json.utf8))
        XCTAssertNil(faces[0].yaw)
        XCTAssertNil(faces[0].smiling)
        let result = try XCTUnwrap(GroupPeople.score(faces, config: config))
        XCTAssertEqual(result.reference, 2)
        XCTAssertEqual(result.allGood, 0, "an unknown smile never counts as yes")
        XCTAssertEqual(result.eyesOpen, 1)
        XCTAssertEqual(result.lookingMeasured, 0)
        XCTAssertEqual(GroupPeopleText.sentence(result), "1 of 2 with eyes open.")
        // Ranking a burst of such frames does not crash and gives each a group score.
        let ranks = rank([frame(faces), frame(faces, sharpness: 0.9)])
        XCTAssertNotNil(ranks[id(0)]?.why.people?.group)
    }

    // MARK: Words

    func testSentences() {
        func s(_ faces: [CullFace], reference: Int = 0) -> String? { GroupPeopleText.sentence(score(faces, reference: reference)) }
        XCTAssertEqual(s([person(0.1), person(0.4), person(0.7)]), "All 3 smiling, eyes open and looking at the camera.")
        XCTAssertEqual(s([person(0.05), person(0.3), person(0.55), person(0.8, eyes: false)]),
                       "3 of 4 smiling, eyes open and looking at the camera; 1 blinking.")
        XCTAssertEqual(s([person(0.1), person(0.4)], reference: 3),
                       "2 of 3 smiling, eyes open and looking at the camera; 1 not seen in this frame.")
        XCTAssertEqual(s([person(0.1, looking: false), person(0.4, looking: false)]),
                       "Both smiling with eyes open; 2 looking away.")
        XCTAssertEqual(s([person(0.1, smile: false, looking: false), person(0.4, smile: false)]),
                       "Everyone's eyes open; 1 looking away.")
        XCTAssertNil(s([person(0.1, eyes: false), person(0.4, eyes: false)]))
        // Looking not measured (older analysis): the words do not claim it.
        var a = person(0.1), b = person(0.4)
        a.yaw = nil
        b.yaw = nil
        XCTAssertEqual(s([a, b]), "Both smiling with eyes open.")
    }
}
