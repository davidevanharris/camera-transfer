import Foundation

// The subject quality model ("model B", trained in ml/animal-model of the training workspace): one square crop
// around one detected subject plus a subject-mask channel in, ten named outputs out. Nothing in the app uses it
// yet: this folder is the seam that lets a trained model file be dropped in later. With no model bundled, or
// with its switch off, nothing changes (see SubjectQualitySetting and SubjectQualityStage).

/// The model's ten outputs, by name. Probabilities are in 0...1; `defocusPixels` is an estimated blur radius
/// in pixels of the subject's own resolution (0 or more).
struct SubjectQualityScores: Codable, Hashable, Sendable {
    /// The subject is in focus (defocus radius of at most about one pixel).
    var inFocus: Double
    /// The subject is soft while the background is clearly sharper (focus landed behind or in front).
    var backgroundSharper: Double
    /// Visible motion blur (3 pixels or more).
    var motionBlur: Double
    /// Scope of the motion blur, a softmax over three: none, the subject only (panning or a moving animal),
    /// the whole frame (camera shake). The three add up to 1.
    var scopeNone: Double
    var scopeSubject: Double
    var scopeFrame: Double
    /// Fraction of the visible subject covered by something in front of it (a branch, grass, another animal).
    var occlusion: Double
    /// The head is covered (not trained yet: the current training never labels it, so treat it as unknown).
    var headOccluded: Double
    /// Fraction of the subject cut off by the frame edge.
    var truncated: Double
    /// Estimated defocus blur radius of the subject, in pixels.
    var defocusPixels: Double

    /// Output order of the model's `scores` vector (training code: animalmodel/quality_model.py, `OUTPUTS`).
    static let outputNames = ["in_focus", "background_sharper", "motion_blur", "scope_none", "scope_subject",
                              "scope_frame", "occlusion", "head_occluded", "truncated", "defocus_px"]

    /// From the raw vector in `outputNames` order; nil unless there are exactly ten finite values.
    init?(values: [Double]) {
        guard values.count == Self.outputNames.count, values.allSatisfy(\.isFinite) else { return nil }
        inFocus = values[0]
        backgroundSharper = values[1]
        motionBlur = values[2]
        scopeNone = values[3]
        scopeSubject = values[4]
        scopeFrame = values[5]
        occlusion = values[6]
        headOccluded = values[7]
        truncated = values[8]
        defocusPixels = values[9]
    }

    /// The values in `outputNames` order.
    var values: [Double] {
        [inFocus, backgroundSharper, motionBlur, scopeNone, scopeSubject, scopeFrame, occlusion, headOccluded,
         truncated, defocusPixels]
    }
}

/// Anything that scores one prepared subject crop. The Core ML model is one; tests use fakes.
protocol SubjectQualityScoring: Sendable {
    /// The scores for `input`, or nil when the model could not run or returned something unusable.
    func score(_ input: SubjectQualityInput) -> SubjectQualityScores?
}
