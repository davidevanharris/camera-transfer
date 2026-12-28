import Foundation
import CoreML
import CoreGraphics
import CoreVideo
import Vision

// Image-based assessors: open models converted to Core ML and bundled in the app (no download, ever).
// Each one scores the downsized analysis image during culling analysis, off the main thread; the score is
// cached in `FrameAnalysis.modelScores` under its signal name. If a model is missing, switched off or fails
// to load, its signal is simply absent (never zero), and nothing else changes.
//
// Bundled models (see THIRD-PARTY-NOTICES.md and docs/ADDING-AN-ASSESSOR.md):
// - NIMAAesthetic: NIMA (MobileNet) trained on AVA by idealo, Apache-2.0. Learned aesthetic score.
// - NIMATechnical: NIMA (MobileNet) trained on TID2013 by idealo, Apache-2.0. Learned technical quality.
// Conversion: tools/models/convert_nima.py (pinned weights, SHA-256 checked).

/// One bundled model that turns an image into one score.
struct AssessmentModelInfo: Identifiable, Hashable, Sendable {
    /// Bundle resource name (compiled to `<resource>.mlmodelc` by Xcode).
    let resource: String
    /// The signal its score feeds.
    let signal: BestSignal
    /// Shown in Tuning.
    let title: String
    let summary: String
    let licence: String
    let source: String
    /// Approximate size in the app, megabytes.
    let sizeMB: Double
    /// Input side in pixels (square).
    let inputSize: Int
    /// Score range (for display and sanity checks).
    let range: ClosedRange<Double>

    var id: String { resource }

    /// UserDefaults key of the on / off switch (on by default).
    var enabledKey: String { "assessmentModelEnabled." + resource }

    static let nimaAesthetic = AssessmentModelInfo(
        resource: "NIMAAesthetic", signal: .learnedAesthetic, title: "Aesthetic model (NIMA)",
        summary: "Predicts how appealing people rating photos online found similar pictures (1 to 10). Trained on AVA, a set of photo-contest ratings.",
        licence: "Apache-2.0", source: "idealo/image-quality-assessment on GitHub (commit dceaf7c)",
        sizeMB: 6.5, inputSize: 224, range: 1...10)

    static let nimaTechnical = AssessmentModelInfo(
        resource: "NIMATechnical", signal: .learnedTechnical, title: "Image quality model (NIMA)",
        summary: "Predicts visible technical flaws such as blur, noise and compression (1 to 10). Trained on TID2013, a set of deliberately distorted images. It does not judge content, framing or a tilted horizon.",
        licence: "Apache-2.0", source: "idealo/image-quality-assessment on GitHub (commit dceaf7c)",
        sizeMB: 6.5, inputSize: 224, range: 1...10)

    static let all: [AssessmentModelInfo] = [.nimaAesthetic, .nimaTechnical]
}

/// A loaded model, used by one analysis at a time (predictions are serialised; memory stays bounded to
/// one copy of each model).
final class AssessmentModel: @unchecked Sendable {
    let info: AssessmentModelInfo
    private let lock = NSLock()
    private var model: MLModel?
    private var loadFailed = false
    /// Why loading failed (for the log and Tuning), nil when loaded or not tried.
    private(set) var failure: String?
    /// Compute units that loaded ("all", or "CPU only" after a fallback).
    private(set) var computeUnits: String?

    init(info: AssessmentModelInfo) {
        self.info = info
    }

    /// The compiled model in the app bundle.
    var bundleURL: URL? {
        Bundle.main.url(forResource: info.resource, withExtension: "mlmodelc")
            ?? Bundle(for: AssessmentModel.self).url(forResource: info.resource, withExtension: "mlmodelc")
    }

    var isAvailable: Bool { bundleURL != nil }

    /// Loads on first use: all compute units, else CPU only. Nil when the model is missing or fails.
    private func loadedLocked() -> MLModel? {
        if let model { return model }
        guard !loadFailed else { return nil }
        guard let url = bundleURL else {
            loadFailed = true
            failure = "not in this build"
            return nil
        }
        // Never the GPU: these run in the overnight and background analysis, and GPU work from an app that is
        // not on screen ends it at once. The Neural Engine and CPU are allowed in the background.
        for (units, label) in [(MLComputeUnits.cpuAndNeuralEngine, "CPU and Neural Engine"), (.cpuOnly, "CPU only")] {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = units
            if let loaded = try? MLModel(contentsOf: url, configuration: configuration) {
                CoreMLLoadCounter.shared.recordLoad(info.resource)
                model = loaded
                computeUnits = label
                return loaded
            }
        }
        loadFailed = true
        failure = "could not be loaded"
        return nil
    }

    /// The model's score for `image`, or nil (missing, failed, or an output out of range).
    func score(_ image: CGImage) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let model = loadedLocked() else { return nil }
        return autoreleasepool { () -> Double? in
            let options: [MLFeatureValue.ImageOption: Any] = [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue]
            guard let value = try? MLFeatureValue(cgImage: image, pixelsWide: info.inputSize, pixelsHigh: info.inputSize,
                                                  pixelFormatType: kCVPixelFormatType_32BGRA, options: options),
                  let input = try? MLDictionaryFeatureProvider(dictionary: ["image": value]),
                  let output = try? model.prediction(from: input),
                  let array = output.featureValue(for: "score")?.multiArrayValue, array.count >= 1 else { return nil }
            let score = array[0].doubleValue
            guard score.isFinite, info.range.contains(score) else { return nil }
            return score
        }
    }

    /// The 10-bin rating distribution (Assessment lab and tests); nil when unavailable.
    func distribution(_ image: CGImage) -> [Double]? {
        lock.lock()
        defer { lock.unlock() }
        guard let model = loadedLocked() else { return nil }
        let options: [MLFeatureValue.ImageOption: Any] = [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue]
        guard let value = try? MLFeatureValue(cgImage: image, pixelsWide: info.inputSize, pixelsHigh: info.inputSize,
                                              pixelFormatType: kCVPixelFormatType_32BGRA, options: options),
              let input = try? MLDictionaryFeatureProvider(dictionary: ["image": value]),
              let output = try? model.prediction(from: input),
              let array = output.featureValue(for: "distribution")?.multiArrayValue else { return nil }
        return (0..<array.count).map { array[$0].doubleValue }
    }
}

/// The bundled models and their switches. Shared by the analyser, Best of the day and Tuning.
final class AssessmentModels: @unchecked Sendable {
    static let shared = AssessmentModels()

    let models: [AssessmentModel]
    private let lock = NSLock()
    private var warmedUp = false
    /// The warm-up result (milliseconds per model; nil = missing or failed), for the culling log.
    private(set) var lastWarmUp: [String: Double?] = [:]

    init(infos: [AssessmentModelInfo] = AssessmentModelInfo.all) {
        models = infos.map(AssessmentModel.init(info:))
    }

    func isEnabled(_ info: AssessmentModelInfo, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: info.enabledKey) as? Bool ?? true
    }

    /// Models that are switched on and present in this build.
    func enabled(defaults: UserDefaults = .standard) -> [AssessmentModel] {
        models.filter { isEnabled($0.info, defaults: defaults) && $0.isAvailable }
    }

    /// Loads every enabled model and runs it once on a small grey image (the first prediction is slow).
    /// Returns milliseconds per model (nil: missing or failed). Runs once per app launch.
    @discardableResult
    func warmUp() -> [String: Double?] {
        lock.lock()
        let first = !warmedUp
        warmedUp = true
        lock.unlock()
        guard first else { return [:] }
        guard let grey = AssessmentModels.greyImage() else { return [:] }
        var result: [String: Double?] = [:]
        for model in enabled() {
            let start = DispatchTime.now().uptimeNanoseconds
            let score = model.score(grey)
            let millis: Double? = score == nil ? nil : Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            result.updateValue(millis, forKey: model.info.resource)
        }
        lock.lock()
        lastWarmUp = result
        lock.unlock()
        return result
    }

    /// Scores `image` with every enabled model: scores by signal name and milliseconds by model.
    func assess(_ image: CGImage) -> (scores: [String: Double], millis: [String: Double]) {
        var scores: [String: Double] = [:]
        var millis: [String: Double] = [:]
        for model in enabled() {
            let start = DispatchTime.now().uptimeNanoseconds
            if let score = model.score(image) {
                scores[model.info.signal.rawValue] = score
                millis[model.info.resource] = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            }
        }
        return (scores, millis)
    }

    static func greyImage(side: Int = 64) -> CGImage? {
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }
}

/// Best of the day: the learned scores cached with the analysis, as signals. Missing scores stay missing.
struct LearnedModelsAssessor: PhotoAssessor {
    var name: String { "on-device open models (NIMA aesthetic and technical)" }

    func assess(_ context: BestFrameContext, config: CullConfig) -> BestAssessment {
        var result = BestAssessment()
        guard let scores = context.analysis?.modelScores else { return result }
        for info in AssessmentModelInfo.all {
            if let value = scores[info.signal.rawValue], value.isFinite { result.signals[info.signal] = value }
        }
        return result
    }
}
