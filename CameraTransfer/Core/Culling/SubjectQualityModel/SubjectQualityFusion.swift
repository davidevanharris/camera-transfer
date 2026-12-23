import Foundation

/// The Cull flags the subject quality model can vote on, as the existing heuristics produce them today.
struct SubjectQualityFlags: Hashable, Sendable {
    /// Focus missed the subject (`MissedFocus.isMissed`).
    var missedFocus: Bool
    /// The subject is cut off by the frame (today: `FrameAnalysis.subjectTouchesEdge`).
    var truncated: Bool
    /// The blur verdict (`CullBlurJudge.classify`).
    var blur: CullBlurVerdict
    /// Something in front covers a good part of the subject. No heuristic exists, so it is always false
    /// without the model.
    var occluded: Bool = false
}

/// Thresholds for the model's vote (first guesses; to be set from the model's held-out evaluation before the
/// switch is offered to anyone).
struct SubjectQualityFusionConfig: Equatable, Sendable {
    /// Missed focus is withdrawn when the model is at least this sure the subject is in focus.
    var vetoMissedFocusInFocus = 0.9
    /// Missed focus is added when the model is at least this sure the background is sharper ...
    var addMissedFocusBackgroundSharper = 0.85
    /// ... and at most this sure the subject is in focus.
    var addMissedFocusMaxInFocus = 0.15
    /// A subject touching the edge counts as cut off only from this fraction cut off (training reports
    /// truncation from 10 %).
    var truncatedFraction = 0.1
    /// Occluded from this covered fraction (training reports occlusion from 20 %).
    var occludedFraction = 0.25
    /// An uncertain "blur is intentional" verdict is withdrawn when the model sees motion blur at least this
    /// sure ...
    var shakeMotionBlur = 0.8
    /// ... over the whole frame (camera shake) at least this sure.
    var shakeScopeFrame = 0.7

    static let standard = SubjectQualityFusionConfig()
}

/// Combines the heuristic flags with the model's scores. Pure: with the switch off or no scores, the
/// heuristic flags come back unchanged, so nothing differs from today.
enum SubjectQualityFusion {
    static func fuse(_ heuristic: SubjectQualityFlags, scores: SubjectQualityScores?, enabled: Bool,
                     config: SubjectQualityFusionConfig = .standard) -> SubjectQualityFlags {
        guard enabled, let scores else { return heuristic }
        var fused = heuristic

        // Missed focus: the model can withdraw it when confident the subject is sharp, and add it only when
        // very confident the background is sharper and the subject soft.
        if heuristic.missedFocus {
            fused.missedFocus = scores.inFocus < config.vetoMissedFocusInFocus
        } else {
            fused.missedFocus = scores.backgroundSharper >= config.addMissedFocusBackgroundSharper
                && scores.inFocus <= config.addMissedFocusMaxInFocus
        }

        // Cut off: only a subject that touches the edge can be cut off by it; the model decides whether
        // enough of it is missing.
        fused.truncated = heuristic.truncated && scores.truncated >= config.truncatedFraction

        // Occluded: the model's alone.
        fused.occluded = scores.occlusion >= config.occludedFraction

        // Blur: your own marks and long exposures from the camera's data never change. An uncertain
        // "intentional" excuse (panning, wing or limb motion) is withdrawn when the model sees the whole frame
        // shaken; the blur then counts as for any other frame.
        let excusable: Set<CullBlurKind> = [.panning, .partMotion]
        if excusable.contains(heuristic.blur.kind), !heuristic.blur.certain,
           scores.motionBlur >= config.shakeMotionBlur, scores.scopeFrame >= config.shakeScopeFrame {
            fused.blur = CullBlurVerdict.none.with(kind: heuristic.blur.subjectKind)
        }
        return fused
    }
}
