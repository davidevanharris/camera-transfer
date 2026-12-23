import Foundation

// Best of the day / Best Photos: judging photos of people fairly. Pure and unit-tested.
//
// Why this exists: every signal used to be ranked across the whole day at once, so an indoor family photo
// (higher ISO, softer light, a few clipped windows) was compared with daylight wildlife shot at 1/2000 s and
// sat near the bottom on sharpness, technical quality and exposure. Its score then fell under the quota
// floor, the people places went to wildlife, and the Best Photos people bonus was switched off by the same
// low sharpness rank. Now:
// 1. Peers (`BestPeerGroup`): photos of people are ranked against the day's other photos of people, and
//    photos without people against each other (when each side has enough photos to compare).
// 2. Faces that matter (`BestPeopleQuality.important`): clear faces not much smaller than the largest one;
//    tiny faces in the background do not decide "everyone's eyes are open".
// 3. Blinks: a group is judged by its worst important face. A frame where someone blinks loses a little
//    score, and is not suggested at all when a look-alike frame of the same moment has everyone's eyes open.
// 4. Per face: Vision capture quality (weighted by face size), eyes from the landmark eye opening with
//    Core Image's blink flag as a second vote on large frontal faces, Core Image's smile flag, head pose
//    (`LookingAtCamera`), and sharpness on the face (the head region is the face box). Apple's
//    aesthetics score only breaks ties for people photos.
// Only Apple Vision / Core Image face detection, landmarks and capture quality are used: nobody is
// recognised, compared or grouped by who they are. The weights are hand-set; `BestOfDay.score` is the one
// place a learned ranker over the same signals would replace them.
// All numbers are first guesses (heuristics), not learned from data.

/// Which photos a candidate's signals were ranked against.
enum BestPeerGroup: String, Hashable, Sendable {
    /// Every photo of the day (one side had too few photos to compare on its own; and videos).
    case all
    /// The day's photos of people.
    case people
    /// The day's photos without people.
    case others

    /// A side needs at least this many photos to be ranked on its own; fewer are ranked with all photos.
    static let minimumSize = 4

    /// "the day's", "the day's people photos", "the day's photos without people".
    var phrase: String {
        switch self {
        case .all: return "the day's"
        case .people: return "the day's people photos"
        case .others: return "the day's photos without people"
        }
    }
}

enum BestPeopleQuality {
    /// A clear face at least this share of the tallest face's height counts for "everyone" (a person at the
    /// far end of a table still counts; a stranger far behind does not).
    static let importantShare = 0.35
    /// Taken off the score of a photo of people where an important face has its eyes closed.
    static let blinkPenalty = 0.08

    /// The faces that decide eyes, smiles and face quality: clear faces not much smaller than the largest.
    /// When no face is clear (all tiny), every face counts, as before.
    static func important(_ faces: [CullFace]) -> [CullFace] {
        let clear = faces.filter { BestPeople.isClearFace($0) }
        guard let tallest = clear.map({ $0.box.height }).max() else { return faces }
        return clear.filter { $0.box.height >= tallest * importantShare }
    }

    /// Core Image's yes / no blink flag is trusted only on a face at least this tall (share of the frame)...
    static let blinkVoteMinHeight = 0.12
    /// ...that is turned by at most this many degrees (or whose head pose was not measured).
    static let blinkVoteMaxYawDegrees = 20.0

    /// Eyes of one face for Best Photos. The landmark eye opening (height / width) comes first; Core Image's
    /// blink flag is a second vote, and only on large, frontal faces (it has no confidence and misreads
    /// small or turned faces). They disagree: unknown. nil: nothing known.
    static func eyesOpen(_ face: CullFace, config: CullConfig) -> Bool? {
        var landmark: Bool?
        if let aspect = face.eyeAspect {
            if aspect >= config.faceOpenAspect { landmark = true } else if aspect <= config.faceClosedAspect { landmark = false }
        }
        let frontal = face.yaw.map { abs($0) * 180 / Double.pi <= blinkVoteMaxYawDegrees } ?? true
        let vote = face.box.height >= blinkVoteMinHeight && frontal ? face.eyeClosed.map { !$0 } : nil
        switch (landmark, vote) {
        case (let l?, let v?): return l == v ? l : nil
        case (let l?, nil): return l
        case (nil, let v?): return v
        case (nil, nil): return face.eyeClosed == false ? true : nil
        }
    }

    /// Eyes of a group by its worst important face: 0 when anyone's eyes are closed, 1 when every face
    /// with a known state is open, nil when no state is known.
    static func eyesSignal(_ faces: [CullFace], config: CullConfig) -> Double? {
        let known = important(faces).compactMap { eyesOpen($0, config: config) }
        guard !known.isEmpty else { return nil }
        return known.contains(false) ? 0 : 1
    }

    /// Someone who matters has their eyes closed.
    static func hasBlink(_ faces: [CullFace], config: CullConfig) -> Bool {
        important(faces).contains { eyesOpen($0, config: config) == false }
    }

    /// Smiling with eyes open (Core Image's smile flag; eyes as above).
    static func smilingWithEyesOpen(_ face: CullFace, config: CullConfig) -> Bool {
        face.smiling == true && eyesOpen(face, config: config) == true
    }

    /// Vision's capture quality of the important faces, weighted by face area (the foreground counts more).
    static func faceQuality(_ faces: [CullFace]) -> Double? {
        var total = 0.0, weights = 0.0
        for face in important(faces) {
            guard let quality = face.quality else { continue }
            let weight = max(0.0001, face.box.area)
            total += quality * weight
            weights += weight
        }
        return weights > 0 ? total / weights : nil
    }

    /// Photos of people: Apple's whole-image aesthetics score is only a tie-breaker (it knows nothing about
    /// blinks or faces), so it gets this share of its usual weight.
    static let aestheticsShare = 0.25

    /// The share of places for photos of people. Best of the Day: the "People in the list" setting.
    /// Best Photos (`minimum` > 0): proportional to the people photos among the candidates, never below
    /// `minimum` and never above `maximum` (so neither side crowds out the other), and never below the
    /// setting.
    static func peopleShare(setting: Double, minimum: Double, maximum: Double, peopleCandidates: Int, total: Int) -> Double {
        guard minimum > 0, total > 0 else { return setting }
        let shot = Double(peopleCandidates) / Double(total)
        let proportional = min(max(shot, minimum), max(minimum, maximum))
        return max(setting, proportional)
    }
}
