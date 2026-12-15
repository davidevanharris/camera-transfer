import Foundation
import CoreGraphics

/// Inputs for Focus Check, Rejects: Last Look and Family Picks, read from the session.
extension CullSessionModel {
    /// Where Focus Check zooms for this frame, and how to say it.
    func focusCheck(for id: CullContentID) -> CullFocusCheck.Result {
        let analysis = analyses[id]
        let subject: NormRect? = analysis.flatMap { $0.subjectMethod == .centre ? nil : $0.subjectBox }
        let inputs = CullFocusCheck.Inputs(eye: anchor(for: id),
                                           headBox: analysis?.eye?.headBox,
                                           allowsAnatomy: SubjectWords(burst(id)?.kind ?? analysis?.kind).allowsAnatomy,
                                           isAnimal: (burst(id)?.kind ?? analysis?.kind)?.kind == .animal,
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

    /// The analysed photos with faces, for Family Picks.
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

    /// Photos of the chosen cameras taken in the last `days` days (for "9 picked from 412 photos").
    func photoCount(lastDays days: Int, now: Date) -> Int {
        let start = now.addingTimeInterval(-Double(days) * 86_400)
        return scopedItems.filter { item in item.captureDate.map { $0 >= start && $0 <= now } ?? false }.count
    }

    /// What the photo on screen was decoded from, for Focus Check's source line.
    func focusSource(for id: CullContentID, display: CullDisplayImage?) -> CullFocusVerdict.Source {
        if display?.lowConfidence == true { return .preview }
        guard let item = item(id) else { return .jpeg }
        if item.files.isEmpty { return .photos }
        return item.primaryFile?.role == .raw ? .raw : .jpeg
    }

    /// Focus Check's verdict for the area the analysis examined.
    func focusVerdict(for id: CullContentID, display: CullDisplayImage?) -> CullFocusVerdict.Result {
        let burst = burst(id)
        let rank = burst?.ranks[id]
        let analysis = analyses[id]
        let kind = burst?.kind ?? analysis?.kind
        let penalties = rank?.why.penalties ?? []
        let blurKind = rank?.why.blur?.kind
        let intended: Bool = {
            switch blurKind {
            case .partMotion?, .panning?, .longExposure?, .markedByYou?: return true
            default: return false
            }
        }()
        let inputs = CullFocusVerdict.Inputs(
            subjectFound: analysis.map { $0.subjectMethod != .centre } ?? false && !(rank?.why.noSubject ?? false),
            relativeSharpness: rank?.relativeSharpness ?? 1,
            sharpnessRank: rank?.sharpnessRank ?? 1,
            burstSize: burst?.count ?? 1,
            motionBlur: penalties.contains(.motionBlur),
            backgroundSharper: penalties.contains(.backgroundSharper),
            focusShifted: penalties.contains(.focusShifted),
            intendedBlur: intended,
            isAnimal: kind?.kind == .animal,
            eyeOpen: rank?.eye == .open,
            source: focusSource(for: id, display: display))
        return CullFocusVerdict.subject(inputs)
    }

    /// Where Follow Subject centres a pane: the detected subject, or nil.
    func subjectPoint(for id: CullContentID) -> CGPoint? {
        guard let analysis = analyses[id], analysis.subjectMethod != .centre else { return nil }
        return focusCheck(for: id).point
    }

    /// What the photo editor may open for this shot: a Photos item, or a file kept in this app. Never a
    /// file on a card or in a chosen folder (Cull does not change a card; design rules).
    func editSource(for id: CullContentID) -> PhotoEditSource? {
        guard let item = item(id) else { return nil }
        if let asset = item.assetIdentifier { return .photosAsset(localIdentifier: asset) }
        if sourceKind == .library, let file = item.primaryFile { return .file(file.url) }
        return nil
    }
}
