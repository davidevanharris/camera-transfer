import Foundation

// People in a burst: smiles, eyes and how flattering each face looks. Inputs are real on-device signals:
// Vision face rectangles, landmarks (eye openness) and face capture quality, and Core Image's face
// features (hasSmile, leftEyeClosed / rightEyeClosed). "Most flattering" has no API: it is defined here as
// a weighted mix of face capture quality, eyes open, smile and face sharpness, and called exactly that.
// These factors only apply when faces are found (Vision's face detector finds human faces), so they never
// affect wildlife bursts. Bursts of two or more people use the group score (GroupPeople.swift) for the
// group term: the share of people smiling, with eyes open and looking at the camera.

/// One face in a frame.
struct CullFace: Codable, Hashable, Sendable {
    /// Frame coordinates, top-left origin.
    var box: NormRect
    /// Vision face capture quality (0...1).
    var quality: Double?
    /// Core Image: a smile was detected.
    var smiling: Bool?
    /// Core Image: either eye detected closed.
    var eyeClosed: Bool?
    /// Vision landmarks: mean eye height / width.
    var eyeAspect: Double?
    /// Gradient sharpness inside the face box (compare only within a burst).
    var sharpness: Double?
    /// Vision head pose, radians (Vision face observation yaw / pitch): 0 = the head faces the camera.
    /// nil in analyses saved before these were recorded (they get a neutral "looking at the camera" score).
    var yaw: Double?
    var pitch: Double?
    /// Landmarks: how far the pupils sit from the middle of the eye openings, 0 = centred, 1 = at the
    /// corner (mean over the eyes found). nil when no pupil points were found.
    var pupilOffset: Double?
    /// Set by the faces-only refresh (`GazeRefresh`) once a photo analysed before the gaze fields existed was
    /// looked at again, so it is not looked at on every run when Vision found no head pose either.
    var gazeChecked: Bool?
}

/// People facts for the explanation.
struct CullPeopleWhy: Hashable, Sendable {
    var faces: Int
    var smilingEyesOpen: Int
    /// The most people smiling with eyes open in this burst.
    var bestInBurst: Int
    /// This frame has the highest "most flattering" score in the burst (one-person bursts).
    var mostFlattering: Bool
    /// Group bursts (two or more counted people, GroupPeople.swift): this frame's group score and the best
    /// one in the burst. nil otherwise.
    var group: GroupPeopleScore? = nil
    var bestGroup: GroupPeopleScore? = nil
}

enum CullPeopleScoring {
    /// Eyes open: Core Image's blink flag wins when it says closed; otherwise the landmark eye aspect.
    static func eyesOpen(_ face: CullFace, config: CullConfig) -> Bool? {
        if face.eyeClosed == true { return false }
        if let aspect = face.eyeAspect {
            if aspect >= config.faceOpenAspect { return true }
            if aspect <= config.faceClosedAspect { return false }
        }
        return face.eyeClosed == false ? true : nil
    }

    static func smilingWithEyesOpen(_ face: CullFace, config: CullConfig) -> Bool {
        face.smiling == true && eyesOpen(face, config: config) == true
    }

    /// 0...1: the weighted mix of capture quality, eyes open, smile and face sharpness (relative to the
    /// sharpest face of this person's position in the burst, passed in as `relativeSharpness`).
    static func flattering(_ face: CullFace, relativeSharpness: Double, config: CullConfig) -> Double {
        let weights = [config.peopleQualityWeight, config.peopleEyesWeight, config.peopleSmileWeight, config.peopleSharpnessWeight]
        let total = weights.reduce(0, +)
        guard total > 0 else { return 0 }
        let quality = min(1, max(0, face.quality ?? 0.5))
        let eyes: Double
        switch eyesOpen(face, config: config) {
        case true?: eyes = 1
        case false?: eyes = 0
        case nil: eyes = 0.5
        }
        let smile: Double = face.smiling == true ? 1 : 0
        let sharp = min(1, max(0, relativeSharpness))
        return (weights[0] * quality + weights[1] * eyes + weights[2] * smile + weights[3] * sharp) / total
    }

    struct FrameScore: Equatable, Sendable {
        var faces: Int
        var smilingEyesOpen: Int
        var meanQuality: Double
        /// Mean "most flattering" score over the faces (0...1).
        var flattering: Double
    }

    /// `maxFaceSharpness`: the sharpest face in the burst (for relative face sharpness).
    static func frameScore(_ faces: [CullFace], maxFaceSharpness: Double, config: CullConfig) -> FrameScore? {
        guard !faces.isEmpty else { return nil }
        let qualities = faces.compactMap(\.quality)
        let flattering = faces.map { face in
            CullPeopleScoring.flattering(face, relativeSharpness: maxFaceSharpness > 0 ? (face.sharpness ?? 0) / maxFaceSharpness : 0.5, config: config)
        }
        return FrameScore(faces: faces.count,
                          smilingEyesOpen: faces.filter { smilingWithEyesOpen($0, config: config) }.count,
                          meanQuality: qualities.isEmpty ? 0 : qualities.reduce(0, +) / Double(qualities.count),
                          flattering: flattering.reduce(0, +) / Double(flattering.count))
    }

    /// Score bonus and facts per frame of a burst. Only when at least half of the analysed frames have
    /// faces; frames without faces get no bonus. The group term (people smiling with eyes open, relative
    /// to the best frame) and the "most flattering" term share `peopleWeight`.
    /// `allowGroup`: false for animal bursts (Vision's face detector sometimes answers on pets), which keep the
    /// rules from before group scoring.
    static func bonuses(_ faces: [CullContentID: [CullFace]], frameCount: Int, config: CullConfig,
                        allowGroup: Bool = true) -> [CullContentID: (bonus: Double, why: CullPeopleWhy)] {
        let framesWithFaces = faces.filter { !$0.value.isEmpty }
        guard frameCount > 0, Double(framesWithFaces.count) >= Double(frameCount) / 2 else { return [:] }
        // A passer-by crossing a few frames (more people than the burst's stable count) is left out of those
        // frames: they neither make the burst a group nor change a frame's score. Not for animal bursts.
        // A passer-by much closer to the camera than the group, in a few frames, is left out too, so the group is
        // not judged as bystanders there; only when the burst is a group without them (one person: as before).
        let withoutPassersBy = allowGroup ? GroupPeople.withoutPassersBy(framesWithFaces) : framesWithFaces
        let groupWithout = allowGroup && GroupPeople.burst(GroupPeople.withoutExtras(withoutPassersBy), config: config) != nil
        let base = groupWithout ? withoutPassersBy : framesWithFaces
        let withFaces = allowGroup ? GroupPeople.withoutExtras(base) : framesWithFaces
        // Two or more people (GroupPeople.swift): the group term is the share of people smiling, with eyes
        // open and looking at the camera, out of the burst's stable people count, relative to the burst's
        // best frame. Otherwise as before.
        let groups = allowGroup ? GroupPeople.burst(withFaces, config: config) : nil
        // In a group, "most flattering" is over the people the group score counts: a small face far behind
        // the group (a bystander) or one mostly cut off by the edge does not pull a frame down. Otherwise
        // (and when no face of a frame counts) every face, as before.
        let flatteringFaces: [CullContentID: [CullFace]] = groups == nil ? withFaces : withFaces.mapValues { list in
            let counted = GroupPeople.counted(list)
            return counted.isEmpty ? list : counted
        }
        let maxSharpness = flatteringFaces.values.flatMap { $0 }.compactMap(\.sharpness).max() ?? 0
        var scores: [CullContentID: FrameScore] = [:]
        for (id, list) in flatteringFaces {
            if let score = frameScore(list, maxFaceSharpness: maxSharpness, config: config) { scores[id] = score }
        }
        let bestCount = scores.values.map(\.smilingEyesOpen).max() ?? 0
        let bestFlattering = scores.values.map(\.flattering).max() ?? 0
        let bestGroup = groups?.values.max { $1.isBetter(than: $0) }
        var result: [CullContentID: (bonus: Double, why: CullPeopleWhy)] = [:]
        for (id, score) in scores {
            let groupScore = groups?[id]
            var flattering = score.flattering
            let bonus: Double
            if groups != nil {
                // Someone missing from this frame counts as not flattered: the mean is over the people the
                // burst shows, so a frame does not gain by losing a person.
                if let groupScore, groupScore.reference > 0 {
                    flattering *= Double(groupScore.counted) / Double(groupScore.reference)
                }
                // Everyone good, then the share of people who are, then eyes / looks / smiles: in the order of
                // `GroupPeopleScore.isBetter` (the soft part is less than one person of share).
                let group = groupScore.map { score in
                    (score.everyone ? config.groupEveryoneWeight : 0) + config.groupShareWeight * score.share
                        + config.groupSoftWeight * score.softShare
                } ?? 0
                bonus = group + config.peopleWeight * (1 - config.peopleGroupShare) * flattering + 0.01 * score.meanQuality
            } else {
                let group = bestCount > 0 ? Double(score.smilingEyesOpen) / Double(bestCount) : 0
                // Then mean face quality as a small tie-break.
                bonus = config.peopleWeight * (config.peopleGroupShare * group + (1 - config.peopleGroupShare) * flattering)
                    + 0.01 * score.meanQuality
            }
            result[id] = (bonus, CullPeopleWhy(faces: score.faces,
                                               smilingEyesOpen: score.smilingEyesOpen,
                                               bestInBurst: bestCount,
                                               mostFlattering: score.flattering >= bestFlattering - 1e-9 && scores.count > 1,
                                               group: groupScore, bestGroup: groupScore == nil ? nil : bestGroup))
        }
        return result
    }

    /// One sentence about the people in a kept frame, nil when there is nothing measured to say.
    static func sentence(_ why: CullPeopleWhy) -> String? {
        if let group = why.group { return GroupPeopleText.sentence(group) }
        if why.faces >= 2 {
            guard why.smilingEyesOpen > 0 else { return nil }
            let most = why.smilingEyesOpen == why.bestInBurst ? ", the most in this burst" : ""
            return "\(why.smilingEyesOpen) of \(why.faces) people smiling with eyes open\(most)."
        }
        if why.mostFlattering {
            return "Most flattering face in this burst (by face quality, open eyes, smile and sharpness)."
        }
        return why.smilingEyesOpen == 1 ? "Smiling with eyes open." : nil
    }
}
