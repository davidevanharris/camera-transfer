import XCTest
@testable import CameraTransfer

/// What a photographer would obviously want from a burst with people, as synthetic cases run through the
/// whole Cull ranking (CullRanker): the people score has to agree with all of them. Synthetic face
/// measurements only: no photos, no real faces, nobody identified.
///
/// - A passer-by in 2 of 10 frames does not turn a portrait burst into a group, and does not move a frame
///   up or down.
/// - Everyone with eyes open and smiling beats a frame with one blink that is up to about 10% sharper
///   (normal focus variation within a burst), for 2 to 20 people.
/// - A clearly softer frame (25% softer or worse) still loses, however good the expressions.
/// - Single-person and animal bursts score exactly as before.
final class GroupPhotographerCasesTests: XCTestCase {
    private let config = CullConfig()
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "case\(n)") }

    private func person(_ x: Double, smile: Bool = true, eyes: Bool = true, looking: Bool = true,
                        height: Double = 0.12, sharpness: Double = 1) -> CullFace {
        var face = CullFace(box: NormRect(x: x, y: 0.3, width: height * 0.75, height: height), quality: 0.6,
                            smiling: smile, eyeClosed: !eyes, eyeAspect: eyes ? 0.3 : 0.05, sharpness: sharpness)
        face.yaw = looking ? 0 : 0.8
        face.pitch = 0
        return face
    }

    /// `count` people in a row; `blinking` of them (from the left) with eyes closed. Face sharpness follows
    /// the frame's, as it does in a real frame.
    private func group(_ count: Int, blinking: Int = 0, sharpness: Double) -> FrameAnalysis {
        let spacing = 0.9 / Double(max(count, 1))
        let height = min(0.12, spacing * 0.9 / 0.75)
        let faces = (0..<count).map { index in
            person(0.05 + Double(index) * spacing, eyes: index >= blinking, height: height, sharpness: sharpness)
        }
        return frame(faces, sharpness: sharpness)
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

    private func rank(_ frames: [FrameAnalysis], kind: SubjectKind? = nil) -> [CullContentID: FrameRank] {
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, analysis) in frames.enumerated() { analyses[id(index)] = analysis }
        return CullRanker.rank(frameIDs: frames.indices.map(id), analyses: analyses, kindOverride: kind, config: config)
    }

    // MARK: A passer-by

    func testAPasserByInTwoOfTenFramesDoesNotMakeAGroupOrMoveAFrame() {
        let main = person(0.35, height: 0.2)
        for passerBy in [person(0.7, smile: false, looking: false, height: 0.18), person(0.7, height: 0.18)] {
            var frames = (0..<10).map { _ in frame([main]) }
            frames[3] = frame([main, passerBy])
            frames[4] = frame([main, passerBy])
            let ranks = rank(frames)
            for n in 0..<10 { XCTAssertNil(ranks[id(n)]?.why.people?.group, "frame \(n): not a group") }
            // Same person, same sharpness: the passer-by neither helps nor hurts.
            XCTAssertEqual(ranks[id(3)]!.score, ranks[id(0)]!.score, accuracy: 1e-9)
            XCTAssertEqual(ranks[id(4)]!.score, ranks[id(1)]!.score, accuracy: 1e-9)
        }
        // A smiling passer-by does not rescue a frame where the person blinks.
        var frames = (0..<10).map { _ in frame([main]) }
        frames[3] = frame([person(0.35, eyes: false, height: 0.2), person(0.7, height: 0.18)])
        frames[4] = frame([main, person(0.7, height: 0.18)])
        let ranks = rank(frames)
        XCTAssertLessThan(ranks[id(3)]!.score, ranks[id(0)]!.score)
        XCTAssertEqual(GroupPeople.stableCount([1, 1, 1, 2, 2, 1, 1, 1, 1, 1]), 1)
        XCTAssertEqual(GroupPeople.stableCount([1, 1, 1, 2, 2, 2, 1, 1, 1, 1]), 1, "three of ten neither")
        XCTAssertEqual(GroupPeople.stableCount([1, 1, 2, 2, 2, 2, 1, 1, 1, 1]), 2, "four of ten is a second person")
    }

    func testAPasserByInAGroupBurstDoesNotPullTheGroupDown() {
        var frames = (0..<10).map { _ in group(3, sharpness: 1) }
        frames[0] = group(3, sharpness: 0.98)
        var crossed = group(3, sharpness: 1)
        crossed.faces?.append(person(0.8, smile: false, looking: false, height: 0.11))
        frames[5] = crossed
        let ranks = rank(frames)
        XCTAssertEqual(ranks[id(5)]?.why.people?.group?.reference, 3)
        XCTAssertTrue(ranks[id(5)]?.why.people?.group?.everyone ?? false)
        XCTAssertEqual(ranks[id(5)]!.score, ranks[id(1)]!.score, accuracy: 1e-9)
    }

    // MARK: Expressions against focus

    func testEveryoneGoodBeatsAMarginallySharperFrameWithABlink() {
        for people in [2, 3, 4, 6, 10, 20] {
            for softer in [0.95, 0.9] {
                let ranks = rank([group(people, sharpness: softer), group(people, blinking: 1, sharpness: 1)])
                XCTAssertEqual(ranks[id(0)]?.suggestion, .best, "\(people) people, everyone good at \(softer) of the sharpness")
                XCTAssertGreaterThan(ranks[id(0)]!.score, ranks[id(1)]!.score, "\(people) people at \(softer)")
            }
        }
    }

    func testAClearlySofterFrameStillLoses() {
        for people in [2, 3, 4, 6, 10, 20] {
            for softer in [0.75, 0.6, 0.5] {
                let ranks = rank([group(people, sharpness: softer), group(people, blinking: 1, sharpness: 1)])
                XCTAssertEqual(ranks[id(1)]?.suggestion, .best, "\(people) people, everyone good at only \(softer) of the sharpness")
                XCTAssertGreaterThan(ranks[id(1)]!.score, ranks[id(0)]!.score, "\(people) people at \(softer)")
            }
        }
    }

    func testFewerBlinksStillWinsAtEqualSharpness() {
        let ranks = rank([group(4, blinking: 2, sharpness: 1), group(4, blinking: 1, sharpness: 1), group(4, blinking: 3, sharpness: 1)])
        XCTAssertGreaterThan(ranks[id(1)]!.score, ranks[id(0)]!.score)
        XCTAssertGreaterThan(ranks[id(0)]!.score, ranks[id(2)]!.score)
    }

    // MARK: Unchanged

    /// The people bonus as computed before group scoring (the reference for "unchanged").
    private func legacyBonuses(_ faces: [CullContentID: [CullFace]], frameCount: Int) -> [CullContentID: Double] {
        let withFaces = faces.filter { !$0.value.isEmpty }
        guard frameCount > 0, Double(withFaces.count) >= Double(frameCount) / 2 else { return [:] }
        let maxSharpness = withFaces.values.flatMap { $0 }.compactMap(\.sharpness).max() ?? 0
        var scores: [CullContentID: CullPeopleScoring.FrameScore] = [:]
        for (id, list) in withFaces { scores[id] = CullPeopleScoring.frameScore(list, maxFaceSharpness: maxSharpness, config: config) }
        let bestCount = scores.values.map(\.smilingEyesOpen).max() ?? 0
        return scores.mapValues { score in
            let group = bestCount > 0 ? Double(score.smilingEyesOpen) / Double(bestCount) : 0
            return config.peopleWeight * (config.peopleGroupShare * group + (1 - config.peopleGroupShare) * score.flattering)
                + 0.01 * score.meanQuality
        }
    }

    func testSinglePersonAndAnimalBurstsScoreExactlyAsBefore() {
        let single: [CullContentID: [CullFace]] = [
            id(0): [person(0.4, height: 0.25)],
            id(1): [person(0.4, smile: false, height: 0.25, sharpness: 0.8)],
            id(2): [person(0.4, eyes: false, height: 0.25)],
            id(3): [person(0.4, height: 0.25), person(0.85, eyes: false, height: 0.04)]  // a tiny face far behind
        ]
        // Faces on animals (Vision sometimes answers on pets): never group rules, never a passer-by rule.
        let animal: [CullContentID: [CullFace]] = [
            id(0): [person(0.2), person(0.6)], id(1): [person(0.2, eyes: false), person(0.6)], id(2): [person(0.2), person(0.6), person(0.8)]
        ]
        for (faces, allowGroup) in [(single, true), (single, false), (animal, false)] {
            let now = CullPeopleScoring.bonuses(faces, frameCount: faces.count, config: config, allowGroup: allowGroup)
            let before = legacyBonuses(faces, frameCount: faces.count)
            XCTAssertEqual(Set(now.keys), Set(before.keys))
            for (key, value) in before { XCTAssertEqual(now[key]?.bonus ?? -1, value, accuracy: 1e-12) }
        }
    }
}
