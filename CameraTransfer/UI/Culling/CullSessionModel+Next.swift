import Foundation
import CoreGraphics

/// Inputs for Check Focus, Rejects: Last Look and This Week's Family Photos, read from the session.
extension CullSessionModel {
    /// Where Check Focus zooms for this frame, and how to say it.
    func focusCheck(for id: CullContentID) -> CullFocusCheck.Result {
        let analysis = analyses[id]
        let subject: NormRect? = analysis.flatMap { $0.subjectMethod == .centre ? nil : $0.subjectBox }
        let inputs = CullFocusCheck.Inputs(eye: anchor(for: id),
                                           headBox: analysis?.eye?.headBox,
                                           allowsAnatomy: SubjectWords(burst(id)?.kind ?? analysis?.kind).allowsAnatomy,
                                           sharpestPatch: analysis?.areaRegions?.headBox,
                                           focusGrid: analysis?.focusGrid,
                                           subjectBox: subject)
        return CullFocusCheck.target(inputs)
    }

    /// Every reject of the chosen cameras, most likely rejected by mistake first.
    func rejectsForLastLook() -> [CullRejectsReview.Entry] {
        var candidates: [CullRejectsReview.Candidate] = []
        for item in scopedItems where decision(item.id) == .reject {
            let burst = burst(item.id)
            let rank = burst?.ranks[item.id]
            let faces = analyses[item.id]?.faces ?? []
            let smiling = faces.filter { CullPeopleScoring.smilingWithEyesOpen($0, config: config) }.count
            candidates.append(CullRejectsReview.Candidate(id: item.id,
                                                          captureDate: item.captureDate,
                                                          suggestion: rank?.suggestion,
                                                          relativeSharpness: rank?.relativeSharpness,
                                                          sharpnessRank: rank?.sharpnessRank,
                                                          burstCount: burst?.count ?? 1,
                                                          wholeBurstRejected: burst.map { isFullyRejected($0) } ?? false,
                                                          eye: rank?.eye,
                                                          smilingEyesOpen: smiling,
                                                          isFavorite: isFavorite(item.id)))
        }
        return CullRejectsReview.order(candidates)
    }

    /// The analysed photos with faces, for This Week's Family Photos.
    func weeklyPickCandidates() -> [CullWeeklyPicks.Candidate] {
        var result: [CullWeeklyPicks.Candidate] = []
        for item in scopedItems {
            guard let faces = analyses[item.id]?.faces, !faces.isEmpty else { continue }
            let burst = burst(item.id)
            let sharpness = faces.compactMap(\.sharpness).max() ?? 0
            let score = CullPeopleScoring.frameScore(faces, maxFaceSharpness: sharpness, config: config)
            result.append(CullWeeklyPicks.Candidate(id: item.id,
                                                    captureDate: item.captureDate,
                                                    burstID: burst?.id,
                                                    faces: faces.count,
                                                    smilingEyesOpen: score?.smilingEyesOpen ?? 0,
                                                    flattering: score?.flattering ?? 0,
                                                    suggestion: burst?.ranks[item.id]?.suggestion,
                                                    decision: decision(item.id),
                                                    isFavorite: isFavorite(item.id)))
        }
        return result
    }
}
