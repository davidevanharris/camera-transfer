import Foundation

// Best Photos: favour pictures of people who look at the camera. Pure and unit-tested.
//
// Two parts, both only on when a screen turns them on (`BestOfDaySettings.peopleBonus` and
// `peopleShareFloor` are 0 by default, so Best of the Day and burst culling are unchanged):
//
// 1. "Looking at the camera" (`LookingAtCamera`): a 0...1 score per face from what Apple Vision measured on
//    the device: head pose (yaw: turned left / right, pitch: up / down) and, when landmarks found them,
//    how centred the pupils are in the eyes. Faces of a photo are combined by size, ignoring tiny faces.
//    No face is recognised or compared; nothing about who someone is is stored.
// 2. A small bonus on the score (`BestPeopleBoost`): strength x how clearly people are visible x (a mix
//    of "people" and "looking"). The bonus is zero for a photo with closed eyes, soft focus or clipped
//    exposure, so a good photo without people still beats a flawed portrait. Eyes open and smiles stay in
//    the normal score (BestSignal.eyesOpen, .smiles); the bonus does not use them, only gates on eyes open.
//
// All numbers are first guesses (heuristics), not learned from data.

enum LookingAtCamera {
    /// Head turned (left / right) by up to this many degrees still counts as fully facing the camera.
    static let fullYawDegrees = 10.0
    /// Turned by this many degrees or more: not looking (profile).
    static let noneYawDegrees = 45.0
    /// Same for tilting the head up or down.
    static let fullPitchDegrees = 12.0
    static let nonePitchDegrees = 40.0
    /// Pupils this far off centre (0...1 of the half eye width) or less: centred.
    static let centredPupil = 0.15
    /// Pupils this far off centre or more: looking away.
    static let awayPupil = 0.6
    /// How much the pupils can take off a face that faces the camera (the head pose carries the rest).
    static let pupilShare = 0.5
    /// A face counts when it is a clear face and at least this share of the tallest face's height
    /// (tiny faces in the background are ignored).
    static let prominentShare = 0.5
    /// Score when nothing was measured (old saved analyses, no faces).
    static let neutral = 0.5

    /// 1 up to `full`, 0 from `none`, a smooth ramp between (smoothstep).
    static func fade(_ value: Double, full: Double, none: Double) -> Double {
        guard none > full else { return value <= full ? 1 : 0 }
        let t = min(1, max(0, (value - full) / (none - full)))
        return 1 - t * t * (3 - 2 * t)
    }

    /// 0...1 for one face, nil when neither head pose nor pupils were measured.
    static func score(_ face: CullFace) -> Double? {
        var pose: Double?
        if let yaw = face.yaw {
            var value = fade(abs(yaw) * 180 / Double.pi, full: fullYawDegrees, none: noneYawDegrees)
            if let pitch = face.pitch {
                value *= fade(abs(pitch) * 180 / Double.pi, full: fullPitchDegrees, none: nonePitchDegrees)
            }
            pose = value
        }
        var pupils: Double?
        if let offset = face.pupilOffset { pupils = fade(offset, full: centredPupil, none: awayPupil) }
        switch (pose, pupils) {
        case (nil, nil): return nil
        case (let pose?, nil): return pose
        case (nil, let pupils?): return pupils
        case (let pose?, let pupils?): return pose * ((1 - pupilShare) + pupilShare * pupils)
        }
    }

    /// The faces that count for a photo: clear faces that are not much smaller than the largest one.
    static func prominent(_ faces: [CullFace]) -> [CullFace] {
        let clear = faces.filter { BestPeople.isClearFace($0) }
        guard let tallest = clear.map({ $0.box.height }).max() else { return [] }
        return clear.filter { $0.box.height >= tallest * prominentShare }
    }

    /// 0...1 for a photo: the size-weighted share of prominent faces that look at the camera; faces
    /// without measurements are left out. nil when no prominent face has a measurement.
    static func photoScore(_ faces: [CullFace]) -> Double? {
        var total = 0.0
        var weights = 0.0
        for face in prominent(faces) {
            guard let value = score(face) else { continue }
            let weight = max(0.0001, face.box.area)
            total += value * weight
            weights += weight
        }
        return weights > 0 ? total / weights : nil
    }

    /// Height of the tallest clear face (0 when none).
    static func tallestFace(_ faces: [CullFace]) -> Double {
        faces.filter { BestPeople.isClearFace($0) }.map { $0.box.height }.max() ?? 0
    }
}

/// The people bonus on a candidate's score.
enum BestPeopleBoost {
    /// A face this tall (fraction of the frame height) or taller counts as fully visible people.
    static let fullFaceHeight = 0.12
    /// People seen only as a body (from behind, too small for a face) count this much as visible people.
    static let bodyOnlyPresence = 0.3
    /// Share of the bonus that depends on looking at the camera (the rest is for clearly visible people).
    static let lookingShare = 0.6
    /// Below this normalised sharpness (0 = the day's softest, 1 = its sharpest) a people photo gets no bonus.
    static let minSharpness = 0.35
    /// More than this share of clipped pixels: no bonus.
    static let maxClipped = 0.1

    /// 0 when the photo should not be helped (closed eyes, soft, badly exposed), else the bonus (0...strength).
    static func bonus(strength: Double, isPeople: Bool, facts: BestFacts, normalised: [BestSignal: Double]) -> Double {
        guard strength > 0, isPeople, facts.video == nil else { return 0 }
        if facts.eyesOpen == false { return 0 }
        if let sharpness = normalised[.sharpness], sharpness < minSharpness { return 0 }
        if let clipped = facts.clippedShare, clipped > maxClipped { return 0 }
        let presence = facts.tallestFace > 0 ? min(1, facts.tallestFace / fullFaceHeight) : bodyOnlyPresence
        let looking = facts.lookingAtCamera ?? LookingAtCamera.neutral
        return strength * presence * ((1 - lookingShare) + lookingShare * looking)
    }
}

/// What Best Photos asks for (the settings it switches on for its own run).
enum BestPhotosPeople {
    /// The strength of the people bonus: the most a photo of clearly visible people looking at the camera
    /// gains on the 0...1 score. One number to tune.
    static let strength = 0.12
    /// People take at least this share of the new suggestions when enough good people photos exist; more
    /// when more of the photos show people (BestPeopleQuality.peopleShare).
    static let minimumShare = 0.5
    /// ...but never more than this, so photos without people (wildlife, scenery) keep at least a quarter.
    static let maximumShare = 0.75
}
