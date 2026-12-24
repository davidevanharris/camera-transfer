import Foundation
import CoreGraphics

/// The switch for the subject quality model: off by default, shown in Cull Settings › Experimental (with
/// Diagnostics on) only when a model file is bundled, and in effect only while both hold.
enum SubjectQualitySetting {
    static let key = "cullSubjectQualityModel"
    static let title = "Try the new subject check (experimental)"
    static let footer = "Uses an on-device model to check whether the subject is in focus, blurred by motion, covered by something in front or cut off by the edge, alongside the usual checks. Photos already analyzed keep their results until they are analyzed again."

    /// Whether the switch is shown at all.
    static func isShown(modelBundled: Bool = CoreMLSubjectQualityScorer.isBundled()) -> Bool {
        modelBundled
    }

    /// Whether the model is used: a model is bundled, Diagnostics is on and the switch is on.
    static func isOn(_ defaults: UserDefaults = .standard,
                     modelBundled: Bool = CoreMLSubjectQualityScorer.isBundled()) -> Bool {
        modelBundled && DiagnosticsSetting.allows(key, defaults)
    }
}

/// The one shared model copy, loaded on first use (call from the analysis queue, never the main thread).
final class SubjectQualityModelStore: @unchecked Sendable {
    static let shared = SubjectQualityModelStore()

    private let resource: String
    private let bundle: Bundle
    private let lock = NSLock()
    private var loaded: CoreMLSubjectQualityScorer?
    private var tried = false

    init(resource: String = CoreMLSubjectQualityScorer.bundledResourceName, bundle: Bundle = .main) {
        self.resource = resource
        self.bundle = bundle
    }

    /// The model, or nil when it is not bundled or failed to load (tried once).
    func scorer() -> CoreMLSubjectQualityScorer? {
        lock.lock()
        defer { lock.unlock() }
        if tried { return loaded }
        tried = true
        if let url = CoreMLSubjectQualityScorer.compiledURL(resource: resource, bundle: bundle) {
            loaded = CoreMLSubjectQualityScorer.loadNow(url: url)
        }
        return loaded
    }
}

/// Runs the model for one analysed frame and keeps its outputs with the analysis, in the existing
/// `modelScores` dictionary under `subjectQuality.<output name>` (no new cached field, so the cache format
/// does not change). With the switch off, no scorer, or no subject found, the analysis is left untouched.
enum SubjectQualityStage {
    static let keyPrefix = "subjectQuality."

    static func key(_ outputName: String) -> String { keyPrefix + outputName }

    /// `subjectMask`: the subject's mask only when it is Vision's foreground instance (pass nil for pose,
    /// saliency and centre subjects; the model then gets the ellipse it was trained with).
    static func apply(to analysis: inout FrameAnalysis, image: CGImage, subjectMask: SubjectMask?,
                      scorer: SubjectQualityScoring?, enabled: Bool) {
        guard enabled, let scorer, analysis.subjectMethod != .centre,
              let input = SubjectQualityInput.prepare(image: image, box: analysis.subjectBox,
                                                      mask: analysis.subjectMethod == .foregroundMask ? subjectMask : nil),
              let scores = scorer.score(input) else { return }
        var all = analysis.modelScores ?? [:]
        for (name, value) in zip(SubjectQualityScores.outputNames, scores.values) {
            all[key(name)] = value
        }
        analysis.modelScores = all
    }

    /// The model's scores kept with an analysis, nil when it has none (not run, or analysed before).
    static func scores(in analysis: FrameAnalysis) -> SubjectQualityScores? {
        guard let stored = analysis.modelScores else { return nil }
        var values: [Double] = []
        for name in SubjectQualityScores.outputNames {
            guard let value = stored[key(name)] else { return nil }
            values.append(value)
        }
        return SubjectQualityScores(values: values)
    }
}
