import Foundation

// Group photos: when two or more people are in a photo, prefer the frame where everyone (or the largest
// share) is smiling, has their eyes open and looks at the camera. Pure and unit-tested.
//
// Per counted face, three facts, each yes / no / unknown (nil):
// - smiling: Core Image's smile flag (CIDetectorSmile) matched to the Vision face; nil when Core Image did
//   not find that face.
// - eyes open (both): `BestPeopleQuality.eyesOpen`: the Vision landmark eye opening (mean height / width of
//   the two eyes, thresholds `CullConfig.faceOpenAspect` / `faceClosedAspect`, shared with the rest of the
//   app) with Core Image's blink flag (either eye closed) as a second vote on large, frontal faces; when
//   they disagree: unknown.
// - looking at the camera: Vision's head pose (yaw: turned left / right, pitch: up / down) and, when the
//   landmarks found them, how far the pupils sit from the middle of the eyes. This is head direction plus
//   a coarse pupil position, not true eye tracking: a frontal head with eyes glancing aside is only caught
//   when the pupils are clearly off centre. Between the "looking" and "looking away" limits: unknown.
//
// Which faces count (`GroupPeople.counted`): at least `minFaceHeight` of the frame height, at least
// `minVisibleShare` of the face box inside the frame (not heavily cut off by an edge), and at least
// `bystanderShare` of the tallest such face's height (people far behind the group do not count).
//
// The group score of a frame (`GroupPeopleScore`), compared in this order: everyone fully good beats any
// partial share; then the share of people with all three facts yes; then how many have all three; then
// how many have their eyes open, then looking, then smiling (a blink is worse than a missing smile).
// An unknown fact never counts as yes, with one exception: when neither head pose nor pupils were measured
// at all for a face (an analysis saved before they were recorded and not yet refreshed by `GazeRefresh`),
// that face is judged on smiling and eyes only, and the words then do not claim "looking at the camera".
// Within a burst the share is out of the burst's stable people count
// (`stableCount`), so a frame where someone turned away or left does not win on 100% of fewer people.
// People beyond the stable count in a frame (a passer-by crossing a few frames) are left out of that
// frame's judgement (`withoutExtras`): they neither make the burst a group nor pull a frame down.
// A passer-by much closer to the camera than the group (`withoutPassersBy`): the people present in most
// frames of the burst are its subjects, whatever their size. A face seen in only a few frames that is
// more than 1 / `bystanderShare` times the height of the tallest such subject is left out of its frames,
// so it never turns the group into bystanders. Used only when the burst is a group without it; one-person
// and animal bursts are judged as before.
//
// Detection only: faces are counted and compared by position and measurements; nobody is recognised,
// identified or matched across photos. All numbers are first guesses (heuristics), not learned from data.

/// The limits for the group score. One place to tune.
struct GroupPeopleConfig: Hashable, Sendable {
    /// A face shorter than this share of the frame height is too small to judge (same as a clear face).
    var minFaceHeight = BestPeople.minFaceHeight
    /// At least this share of the face box must lie inside the frame (Vision boxes reach past the edge
    /// for faces cut off by it).
    var minVisibleShare = 0.75
    /// Faces shorter than this share of the tallest counted face are bystanders (same as
    /// `BestPeopleQuality.importantShare`, so "everyone" means the same in Best Photos' blink rule).
    var bystanderShare = BestPeopleQuality.importantShare
    /// Looking at the camera: head turned and tilted by at most these many degrees...
    var lookingMaxYawDegrees = 20.0
    var lookingMaxPitchDegrees = 20.0
    /// ...and pupils at most this far off centre (0 centred, 1 at the eye corner) when measured.
    var lookingMaxPupilOffset = 0.45
    /// Looking away: head turned or tilted by at least these many degrees, or pupils this far off centre.
    var awayMinYawDegrees = 30.0
    var awayMinPitchDegrees = 30.0
    var awayMinPupilOffset = 0.65
    /// A group needs at least this many counted people.
    var minPeople = 2

    static let standard = GroupPeopleConfig()
}

/// The three facts for one counted face. nil: not known.
struct GroupFaceFacts: Hashable, Sendable {
    var smiling: Bool?
    var eyesOpen: Bool?
    var looking: Bool?
    /// Head pose or pupils were measured (false: an older analysis without them).
    var lookingMeasured = true

    /// Smiling, eyes open and looking at the camera, all measured as yes (looking is left out only when it
    /// was not measured at all).
    var allGood: Bool { smiling == true && eyesOpen == true && (looking == true || (looking == nil && !lookingMeasured)) }
}

/// How a frame with two or more counted people does.
struct GroupPeopleScore: Hashable, Sendable {
    /// People counted in this frame.
    var counted: Int
    /// People it is judged against: the burst's stable count when larger (someone missing), else `counted`.
    var reference: Int
    /// People with all three facts yes.
    var allGood: Int
    var eyesOpen: Int
    var looking: Int
    var smiling: Int
    /// Smiling with eyes open (looking not required), for when looking was not measured.
    var smilingEyesOpen: Int
    /// Measured "no" facts.
    var blinking: Int
    var lookingAway: Int
    /// Faces whose head pose or pupils were measured.
    var lookingMeasured: Int

    /// People seen in the other frames of the burst but not counted in this one.
    var missing: Int { max(0, reference - counted) }
    /// Share of the reference people with all three facts yes.
    var share: Double { reference > 0 ? Double(allGood) / Double(reference) : 0 }
    var everyone: Bool { reference >= GroupPeopleConfig.standard.minPeople && allGood >= reference }
    /// Looking at the camera was measured for every counted face, so the words may speak of it.
    var lookingKnown: Bool { counted > 0 && lookingMeasured >= counted }

    /// Strict order: everyone, share, count fully good, eyes open, looking, smiling.
    func isBetter(than other: GroupPeopleScore) -> Bool {
        if everyone != other.everyone { return everyone }
        if abs(share - other.share) > 1e-9 { return share > other.share }
        if allGood != other.allGood { return allGood > other.allGood }
        if eyesOpen != other.eyesOpen { return eyesOpen > other.eyesOpen }
        if looking != other.looking { return looking > other.looking }
        return smiling > other.smiling
    }

    /// One number with exactly the order of `isBetter` (for rank-based normalisation in Best Photos).
    var rankKey: Double {
        let base = 13.0  // more than the 12 faces an analysis keeps
        let soft = Double(min(12, allGood)) * base * base * base + Double(min(12, eyesOpen)) * base * base
            + Double(min(12, looking)) * base + Double(min(12, smiling))
        let shareSteps = (share * 10_000).rounded()
        return (everyone ? 1e13 : 0) + shareSteps * pow(base, 4) + soft
    }

    /// 0...1: eyes open, then looking, then smiling, out of the reference people (the soft counts of
    /// `isBetter`), weighted so one more open pair of eyes outweighs any number of looks and smiles.
    var softShare: Double {
        guard reference > 0 else { return 0 }
        let base = 13.0
        return min(1, (Double(eyesOpen) * base * base + Double(looking) * base + Double(smiling))
            / (Double(reference) * (base * base + base + 1)))
    }

    /// 0...1 for the score of a frame within a burst (where frames share the reference count): the share
    /// counts most (0.85), everyone adds 0.1, and the soft counts (eyes, then looking, then smiling) at
    /// most 0.05, less than one step of share, so the order is that of `isBetter`.
    var value: Double {
        guard reference > 0 else { return 0 }
        let base = 13.0
        let soft = (Double(eyesOpen) * base * base + Double(looking) * base + Double(smiling))
            / (Double(reference) * (base * base + base + 1))
        return 0.85 * share + (everyone ? 0.1 : 0) + 0.05 * min(1, soft)
    }
}

enum GroupPeople {
    /// Share of a box that lies inside the frame (0...1).
    static func visibleShare(_ box: NormRect) -> Double {
        guard box.area > 0 else { return 0 }
        let w = max(0, min(1, box.x + box.width) - max(0, box.x))
        let h = max(0, min(1, box.y + box.height) - max(0, box.y))
        return min(1, w * h / box.area)
    }

    /// The faces that count as people in the group (see the file comment).
    static func counted(_ faces: [CullFace], group: GroupPeopleConfig = .standard) -> [CullFace] {
        let judged = faces.filter { $0.box.height >= group.minFaceHeight && visibleShare($0.box) >= group.minVisibleShare }
        guard let tallest = judged.map(\.box.height).max() else { return [] }
        return judged.filter { $0.box.height >= tallest * group.bystanderShare }
    }

    /// Looking at the camera from head pose and pupils; nil when neither was measured or the face is
    /// between the limits.
    static func looking(_ face: CullFace, group: GroupPeopleConfig = .standard) -> Bool? {
        var pose: Bool?
        if let yaw = face.yaw {
            let yawDegrees = abs(yaw) * 180 / Double.pi
            let pitchDegrees = face.pitch.map { abs($0) * 180 / Double.pi }
            if yawDegrees >= group.awayMinYawDegrees || (pitchDegrees ?? 0) >= group.awayMinPitchDegrees {
                pose = false
            } else if yawDegrees <= group.lookingMaxYawDegrees && (pitchDegrees ?? 0) <= group.lookingMaxPitchDegrees {
                pose = true
            }
        }
        var pupils: Bool?
        if let offset = face.pupilOffset {
            if offset <= group.lookingMaxPupilOffset { pupils = true } else if offset >= group.awayMinPupilOffset { pupils = false }
        }
        if pose == false || pupils == false { return false }
        if pose == true { return true }
        // No usable head pose: centred pupils alone count only when the head pose was not measured at all.
        if face.yaw == nil, pupils == true { return true }
        return nil
    }

    static func facts(_ face: CullFace, config: CullConfig, group: GroupPeopleConfig = .standard) -> GroupFaceFacts {
        GroupFaceFacts(smiling: face.smiling, eyesOpen: BestPeopleQuality.eyesOpen(face, config: config),
                       looking: looking(face, group: group), lookingMeasured: face.yaw != nil || face.pupilOffset != nil)
    }

    /// The group score of one frame, judged against `reference` people (at least its own count). nil
    /// when fewer than `minPeople` are counted and the reference is not a group either.
    static func score(_ faces: [CullFace], reference: Int = 0, config: CullConfig,
                      group: GroupPeopleConfig = .standard) -> GroupPeopleScore? {
        let people = counted(faces, group: group)
        let judgedAgainst = max(people.count, reference)
        guard judgedAgainst >= group.minPeople else { return nil }
        let all = people.map { facts($0, config: config, group: group) }
        return GroupPeopleScore(counted: people.count,
                                reference: judgedAgainst,
                                allGood: all.filter(\.allGood).count,
                                eyesOpen: all.filter { $0.eyesOpen == true }.count,
                                looking: all.filter { $0.looking == true }.count,
                                smiling: all.filter { $0.smiling == true }.count,
                                smilingEyesOpen: all.filter { $0.smiling == true && $0.eyesOpen == true }.count,
                                blinking: all.filter { $0.eyesOpen == false }.count,
                                lookingAway: all.filter { $0.looking == false }.count,
                                lookingMeasured: all.filter(\.lookingMeasured).count)
    }

    /// The burst's stable people count: the largest count reached by at least a third of the frames with
    /// counted people, and at least two of them (one stray detection, or a passer-by crossing two or three
    /// frames of ten, does not raise it); with two frames or fewer, the largest.
    static func stableCount(_ counts: [Int]) -> Int {
        let present = counts.filter { $0 > 0 }
        guard let maximum = present.max() else { return 0 }
        if present.count <= 2 { return maximum }
        let needed = max(2, Int((Double(present.count) / 3).rounded(.up)))
        for n in stride(from: maximum, to: 0, by: -1) where present.filter({ $0 >= n }).count >= needed {
            return n
        }
        return maximum
    }

    /// A face is present in most frames when, in at least this share of the burst's frames with faces, a face
    /// of similar size (within `presentSizeRatio`) sits within one face height of it (position only).
    static let presentShare = 0.5
    static let presentSizeRatio = 0.6

    /// The faces of a burst without passers-by much closer to the camera than its subjects (see the file
    /// comment). Unchanged with two frames or fewer, or when no face is present in most frames.
    static func withoutPassersBy(_ faces: [CullContentID: [CullFace]], group: GroupPeopleConfig = .standard) -> [CullContentID: [CullFace]] {
        let judged = faces.mapValues { list in
            list.filter { $0.box.height >= group.minFaceHeight && visibleShare($0.box) >= group.minVisibleShare }
        }
        let frames = judged.filter { !$0.value.isEmpty }
        guard frames.count > 2, group.bystanderShare > 0 else { return faces }
        func centre(_ face: CullFace) -> (x: Double, y: Double) { (face.box.x + face.box.width / 2, face.box.y + face.box.height / 2) }
        func near(_ a: CullFace, _ b: CullFace) -> Bool {
            let small = min(a.box.height, b.box.height), large = max(a.box.height, b.box.height)
            guard large > 0, small / large >= presentSizeRatio else { return false }
            let (ca, cb) = (centre(a), centre(b))
            let dx = ca.x - cb.x, dy = ca.y - cb.y
            return dx * dx + dy * dy <= large * large
        }
        let needed = Int((Double(frames.count) * presentShare).rounded(.up))
        func present(_ face: CullFace, in id: CullContentID) -> Bool {
            var seen = 1
            for (other, list) in frames where other != id && list.contains(where: { near(face, $0) }) { seen += 1 }
            return seen >= needed
        }
        var result = faces
        for (id, list) in frames {
            let subjects = list.filter { present($0, in: id) }
            guard let tallest = subjects.map(\.box.height).max(), tallest > 0 else { continue }
            let limit = tallest / group.bystanderShare
            let passersBy = list.filter { $0.box.height > limit && !subjects.contains($0) }
            guard !passersBy.isEmpty else { continue }
            result[id] = faces[id]?.filter { !passersBy.contains($0) }
        }
        return result
    }

    /// The faces of a burst with, in frames that count more people than the burst's stable count, the extra
    /// ones left out: the counted faces kept are those nearest to where people are in the frames with exactly
    /// the stable count (position only; nobody is recognised). Faces that are not counted at all (small,
    /// cut off) stay as they are. Unchanged when no frame has more people than the stable count.
    static func withoutExtras(_ faces: [CullContentID: [CullFace]], group: GroupPeopleConfig = .standard) -> [CullContentID: [CullFace]] {
        let people = faces.mapValues { counted($0, group: group) }
        let stable = stableCount(Array(people.values.map(\.count)))
        guard stable > 0, people.values.contains(where: { $0.count > stable }) else { return faces }
        func centre(_ face: CullFace) -> (Double, Double) { (face.box.x + face.box.width / 2, face.box.y + face.box.height / 2) }
        let anchors = people.values.filter { $0.count == stable }.flatMap { $0.map(centre) }
        guard !anchors.isEmpty else { return faces }
        func distance(_ face: CullFace) -> Double {
            let (x, y) = centre(face)
            return anchors.map { ($0.0 - x) * ($0.0 - x) + ($0.1 - y) * ($0.1 - y) }.min() ?? 0
        }
        var result = faces
        for (id, list) in people where list.count > stable {
            let ranked = list.sorted { a, b in
                let da = distance(a), db = distance(b)
                return da != db ? da < db : centre(a) < centre(b)
            }
            let extras = Set(ranked.dropFirst(stable))
            result[id] = faces[id]?.filter { !extras.contains($0) }
        }
        return result
    }

    /// Group scores for the frames of a burst, each judged against the burst's stable people count. nil
    /// when the burst is not a group (stable count below `minPeople`): existing rules apply unchanged.
    static func burst(_ faces: [CullContentID: [CullFace]], config: CullConfig,
                      group: GroupPeopleConfig = .standard) -> [CullContentID: GroupPeopleScore]? {
        let counts = faces.mapValues { counted($0, group: group).count }
        let stable = stableCount(Array(counts.values))
        guard stable >= group.minPeople else { return nil }
        var result: [CullContentID: GroupPeopleScore] = [:]
        for (id, list) in faces {
            if let score = score(list, reference: stable, config: config, group: group) { result[id] = score }
        }
        return result
    }
}

/// Plain sentences about a group, from measured facts only.
enum GroupPeopleText {
    /// "All 4 smiling, eyes open and looking at the camera." / "3 of 4 smiling, eyes open and looking at the
    /// camera; 1 blinking." nil when nothing good was measured.
    static func sentence(_ score: GroupPeopleScore) -> String? {
        guard let lead = lead(score) else { return nil }
        let problems = issues(score)
        return problems.isEmpty ? lead + "." : lead + "; " + problems.joined(separator: ", ") + "."
    }

    static func lead(_ score: GroupPeopleScore) -> String? {
        let r = score.reference
        let all = r == 2 ? "Both" : "All \(r)"
        if score.lookingKnown {
            if score.everyone { return "\(all) smiling, eyes open and looking at the camera" }
            if score.allGood > 0 { return "\(score.allGood) of \(r) smiling, eyes open and looking at the camera" }
        }
        if score.smilingEyesOpen > 0 {
            return score.smilingEyesOpen == r ? "\(all) smiling with eyes open" : "\(score.smilingEyesOpen) of \(r) smiling with eyes open"
        }
        if score.eyesOpen > 0 { return score.eyesOpen == r ? "Everyone's eyes open" : "\(score.eyesOpen) of \(r) with eyes open" }
        return nil
    }

    /// Measured problems, worst first, at most two: blinking, someone missing, looking away.
    static func issues(_ score: GroupPeopleScore) -> [String] {
        var result: [String] = []
        if score.blinking > 0 { result.append("\(score.blinking) blinking") }
        if score.missing > 0 { result.append("\(score.missing) not seen in this frame") }
        if score.lookingAway > 0 { result.append("\(score.lookingAway) looking away") }
        return Array(result.prefix(2))
    }

    /// Why a frame of a group burst was set aside, when another frame of the burst does better on the
    /// group. nil when it does not.
    static func rejectReason(_ score: GroupPeopleScore, best: GroupPeopleScore) -> String? {
        guard best.isBetter(than: score) else { return nil }
        if best.allGood > score.allGood, best.lookingKnown, score.lookingKnown {
            return "Another frame has more people smiling, eyes open and looking at the camera (\(best.allGood) of \(best.reference); this one \(score.allGood) of \(score.reference))."
        }
        if score.missing > 0 {
            return score.missing == 1 ? "1 person seen in the other frames is not in this one." : "\(score.missing) people seen in the other frames are not in this one."
        }
        if score.blinking > best.blinking {
            return score.blinking == 1 ? "1 person blinking; another frame has fewer." : "\(score.blinking) people blinking; another frame has fewer."
        }
        if best.smilingEyesOpen > score.smilingEyesOpen {
            return "Another frame has more people smiling with eyes open (\(best.smilingEyesOpen) of \(best.reference); this one \(score.smilingEyesOpen) of \(score.reference))."
        }
        if score.lookingAway > best.lookingAway {
            return score.lookingAway == 1 ? "1 person looking away; another frame has fewer." : "\(score.lookingAway) people looking away; another frame has fewer."
        }
        return nil
    }
}
