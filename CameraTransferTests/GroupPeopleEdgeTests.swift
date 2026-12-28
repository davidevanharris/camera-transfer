import XCTest
@testable import CameraTransfer

/// Odd group-photo cases for GroupPeople.swift and the group term in CullPeople.swift: faces at the frame
/// edge, twenty people, a second person in only a few frames, nothing known, bystanders. Synthetic face
/// measurements only: no photos, no real faces, nobody identified.
final class GroupPeopleEdgeTests: XCTestCase {
    private let config = CullConfig()
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "edge\(n)") }

    private func person(_ x: Double, y: Double = 0.3, smile: Bool? = true, eyes: Bool = true, looking: Bool = true,
                        height: Double = 0.15, quality: Double = 0.6, sharpness: Double = 1) -> CullFace {
        var face = CullFace(box: NormRect(x: x, y: y, width: height * 0.75, height: height), quality: quality,
                            smiling: smile, eyeClosed: !eyes, eyeAspect: eyes ? 0.3 : 0.05, sharpness: sharpness)
        face.yaw = looking ? 0 : 0.8
        face.pitch = 0
        return face
    }

    /// A face of which nothing is known (no smile flag, no eye measures, no head pose, no pupils).
    private func unknown(_ x: Double, height: Double = 0.15) -> CullFace {
        CullFace(box: NormRect(x: x, y: 0.3, width: height * 0.75, height: height), quality: nil, smiling: nil,
                 eyeClosed: nil, eyeAspect: nil, sharpness: nil)
    }

    // MARK: Faces at the frame edge

    func testFacesAtTheFrameEdge() {
        // Mostly outside on the left (a quarter visible): not counted. Just touching the right edge with
        // most of it inside: counted. Hanging over the top by a little: counted.
        let cutOff = person(-0.08, height: 0.15)  // width 0.1125: 0.0325 visible = 29%
        let touching = person(0.9, height: 0.15)  // 0.9 ... 1.0125: 89% visible
        let overTop = person(0.4, y: -0.02, height: 0.15)  // 87% visible
        XCTAssertLessThan(GroupPeople.visibleShare(cutOff.box), 0.75)
        let counted = GroupPeople.counted([cutOff, touching, overTop])
        XCTAssertEqual(counted.count, 2)
        XCTAssertFalse(counted.contains(cutOff))
        // A box wholly outside the frame and an empty box: nothing visible, never a crash.
        XCTAssertEqual(GroupPeople.visibleShare(NormRect(x: 1.2, y: 0.2, width: 0.1, height: 0.1)), 0)
        XCTAssertEqual(GroupPeople.visibleShare(NormRect(x: 0.2, y: 0.2, width: 0, height: 0.1)), 0)
        XCTAssertNil(GroupPeople.score([cutOff, person(0.3)], config: config), "one counted person is not a group")
    }

    // MARK: Twenty people

    func testTwentyPeople() {
        let everyone = (0..<20).map { person(Double($0) * 0.045, height: 0.08) }
        let all = GroupPeople.score(everyone, config: config)!
        XCTAssertEqual(all.counted, 20)
        XCTAssertTrue(all.everyone)
        XCTAssertEqual(all.share, 1)
        var oneBlink = everyone
        oneBlink[7] = person(7 * 0.045, eyes: false, height: 0.08)
        let blink = GroupPeople.score(oneBlink, config: config)!
        XCTAssertFalse(blink.everyone)
        XCTAssertEqual(blink.allGood, 19)
        XCTAssertTrue(all.isBetter(than: blink))
        XCTAssertGreaterThan(all.rankKey, blink.rankKey)
        XCTAssertGreaterThan(all.value, blink.value)
        XCTAssertTrue(all.value.isFinite && all.value <= 1.0 + 1e-9)
        XCTAssertTrue(all.rankKey.isFinite)
        // Fewer good people is lower, all the way down (the order and the numbers agree).
        var previous = all
        for bad in 1...20 {
            var faces = everyone
            for index in 0..<bad { faces[index] = person(Double(index) * 0.045, smile: false, height: 0.08) }
            let next = GroupPeople.score(faces, config: config)!
            XCTAssertTrue(previous.isBetter(than: next), "\(bad) not smiling")
            XCTAssertGreaterThan(previous.rankKey, next.rankKey, "\(bad) not smiling")
            XCTAssertGreaterThan(previous.value, next.value, "\(bad) not smiling")
            previous = next
        }
        XCTAssertNotNil(GroupPeopleText.sentence(all))
    }

    // MARK: One person in most frames, two in a few

    func testOneStrayFrameWithASecondPersonDoesNotMakeAGroup() {
        var faces: [CullContentID: [CullFace]] = [:]
        for n in 0..<9 { faces[id(n)] = [person(0.3)] }
        faces[id(9)] = [person(0.3), person(0.6)]
        XCTAssertEqual(GroupPeople.stableCount(faces.values.map { GroupPeople.counted($0).count }), 1)
        XCTAssertNil(GroupPeople.burst(faces, config: config), "single-person rules apply")
        let bonuses = CullPeopleScoring.bonuses(faces, frameCount: 10, config: config)
        XCTAssertEqual(bonuses.count, 10)
        XCTAssertTrue(bonuses.values.allSatisfy { $0.why.group == nil })
    }

    func testASecondPersonInAFewFramesIsJudgedWithoutACrashAndEveryFrameGetsAScore() {
        var faces: [CullContentID: [CullFace]] = [:]
        for n in 0..<8 { faces[id(n)] = [person(0.3)] }
        faces[id(8)] = [person(0.3), person(0.6)]
        faces[id(9)] = [person(0.3), person(0.6, eyes: false)]
        let bonuses = CullPeopleScoring.bonuses(faces, frameCount: 10, config: config)
        XCTAssertEqual(bonuses.count, 10)
        let most = config.groupEveryoneWeight + config.groupShareWeight + config.groupSoftWeight + config.peopleWeight + 0.01
        for (_, entry) in bonuses {
            XCTAssertTrue(entry.bonus.isFinite)
            XCTAssertGreaterThanOrEqual(entry.bonus, 0)
            XCTAssertLessThanOrEqual(entry.bonus, most + 1e-9)
            XCTAssertNil(entry.why.group, "two frames of ten with a second person: not a group")
        }
        // The second person, seen in two frames of ten, is left out of them: whether they blink changes
        // nothing, and those frames score like the others.
        XCTAssertEqual(bonuses[id(8)]!.bonus, bonuses[id(9)]!.bonus, accuracy: 1e-12)
        XCTAssertEqual(bonuses[id(8)]!.bonus, bonuses[id(0)]!.bonus, accuracy: 1e-12)
    }

    // MARK: Nothing known

    func testAllUnknownGivesNoGroupPreferenceAndNoWords() {
        var faces: [CullContentID: [CullFace]] = [:]
        for n in 0..<4 { faces[id(n)] = [unknown(0.2), unknown(0.5), unknown(0.7)] }
        let groups = GroupPeople.burst(faces, config: config)!
        XCTAssertEqual(groups.count, 4)
        for score in groups.values {
            XCTAssertEqual(score.allGood, 0)
            XCTAssertEqual(score.blinking, 0, "unknown is never a blink")
            XCTAssertEqual(score.lookingAway, 0, "unknown is never looking away")
            XCTAssertFalse(score.lookingKnown)
            XCTAssertNil(GroupPeopleText.sentence(score), "nothing measured: nothing said")
        }
        let bonuses = CullPeopleScoring.bonuses(faces, frameCount: 4, config: config)
        let values = Set(bonuses.values.map { ($0.bonus * 1e9).rounded() })
        XCTAssertEqual(values.count, 1, "every frame the same: no frame is preferred on unknowns")
        XCTAssertTrue(bonuses.values.allSatisfy { $0.bonus.isFinite })
    }

    // MARK: Bystanders

    func testABystanderFarBehindTheGroupDoesNotPullAFrameDown() {
        // The same two people, equally good in both frames; frame 1 also has a small, soft face far behind them.
        let a = person(0.2, quality: 0.7, sharpness: 1)
        let b = person(0.6, quality: 0.7, sharpness: 1)
        let bystander = person(0.85, smile: false, eyes: false, looking: false, height: 0.05, quality: 0.1, sharpness: 0.1)
        XCTAssertEqual(GroupPeople.counted([a, b, bystander]).count, 2, "the bystander is not counted")
        let faces: [CullContentID: [CullFace]] = [id(0): [a, b], id(1): [a, b, bystander]]
        let bonuses = CullPeopleScoring.bonuses(faces, frameCount: 2, config: config)
        XCTAssertEqual(bonuses[id(0)]!.bonus, bonuses[id(1)]!.bonus, accuracy: 1e-9,
                       "the people who count are the same, so is the score")
    }

    // MARK: One closed eye

    func testOneClosedEyeOnALargeFrontalFaceReadsAsClosed() {
        // The saved data has the two eyes' mean opening and Core Image's "either eye closed" flag: with one
        // eye shut the mean falls between the limits and the flag decides, on a face large enough to trust it.
        var face = person(0.3, height: 0.2)
        face.eyeAspect = (0.05 + 0.28) / 2
        face.eyeClosed = true
        XCTAssertEqual(BestPeopleQuality.eyesOpen(face, config: config), false)
        XCTAssertEqual(GroupPeople.facts(face, config: config).eyesOpen, false)
    }
}
