import Foundation
import CoreML
import CoreVideo

/// The subject quality model run by Core ML. It exists only when a compiled model with the expected inputs and
/// outputs is in the bundle: `load` returns nil when the file is absent, fails to load, or has the wrong shape,
/// and the app then behaves exactly as without it.
///
/// Contract (training: scripts/export_coreml.py, `quality`):
/// - input `image`: 224 × 224 RGB image (the model subtracts the mean and divides by the standard deviation
///   itself, on 0...255 values);
/// - input `mask`: multi-array 1 × 1 × 224 × 224, float32, 0...1;
/// - output `scores`: 10 values (1 × 10) in `SubjectQualityScores.outputNames` order.
final class CoreMLSubjectQualityScorer: SubjectQualityScoring, @unchecked Sendable {
    /// Resource name of the shipped model (compiled by Xcode to `SubjectQuality.mlmodelc`). Not in the app yet.
    static let bundledResourceName = "SubjectQuality"
    static let imageInput = "image"
    static let maskInput = "mask"
    static let scoresOutput = "scores"

    private let model: MLModel
    /// Predictions are serialised: one model copy, used by one analysis at a time.
    private let lock = NSLock()

    private init(model: MLModel) {
        self.model = model
    }

    /// The compiled model in `bundle`, nil when it is not there. A file lookup only (cheap; safe on the main
    /// thread, used to decide whether the switch is shown).
    static func compiledURL(resource: String = bundledResourceName, bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: resource, withExtension: "mlmodelc")
    }

    static func isBundled(resource: String = bundledResourceName, bundle: Bundle = .main) -> Bool {
        compiledURL(resource: resource, bundle: bundle) != nil
    }

    /// Loads the model off the main thread on the CPU only (`ModelCompute`). Nil when absent, unloadable, or when its
    /// inputs and outputs do not match the contract.
    static func load(resource: String = bundledResourceName, bundle: Bundle = .main) async -> CoreMLSubjectQualityScorer? {
        guard let url = compiledURL(resource: resource, bundle: bundle) else { return nil }
        return await Task.detached(priority: .utility) {
            CoreMLSubjectQualityScorer.loadNow(url: url)
        }.value
    }

    /// Synchronous load for callers already on a background queue (the analysis queue).
    static func loadNow(url: URL) -> CoreMLSubjectQualityScorer? {
        let configuration = configuration()
        guard let model = try? MLModel(contentsOf: url, configuration: configuration),
              matchesContract(model.modelDescription) else { return nil }
        ModelCompute.recordLoad("subjectQuality", units: configuration.computeUnits)
        return CoreMLSubjectQualityScorer(model: model)
    }

    /// The CPU only, in front and in the background (`ModelCompute`): a small model; never the GPU (the analysis goes
    /// on in the background, where GPU work ends the app), and no Neural Engine address space. Loaded once per launch
    /// (`SubjectQualityModelStore`).
    static func configuration() -> MLModelConfiguration {
        ModelCompute.configuration(ModelCompute.units(for: .subjectQuality))
    }

    /// Whether a model's description has the expected inputs and output.
    static func matchesContract(_ description: MLModelDescription) -> Bool {
        let side = SubjectQualityInput.side
        guard let image = description.inputDescriptionsByName[imageInput]?.imageConstraint,
              image.pixelsWide == side, image.pixelsHigh == side,
              let mask = description.inputDescriptionsByName[maskInput]?.multiArrayConstraint,
              mask.shape.map(\.intValue) == [1, 1, side, side],
              let scores = description.outputDescriptionsByName[scoresOutput], scores.type == .multiArray else { return false }
        if let shape = scores.multiArrayConstraint?.shape, !shape.isEmpty {
            return shape.map(\.intValue).reduce(1, *) == SubjectQualityScores.outputNames.count
        }
        return true
    }

    func score(_ input: SubjectQualityInput) -> SubjectQualityScores? {
        let side = SubjectQualityInput.side
        guard input.rgb.count == side * side * 3, input.mask.count == side * side else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return autoreleasepool { () -> SubjectQualityScores? in
            guard let pixels = input.pixelBuffer(),
                  let mask = try? MLMultiArray(shape: [1, 1, NSNumber(value: side), NSNumber(value: side)], dataType: .float32)
            else { return nil }
            mask.withUnsafeMutableBufferPointer(ofType: Float.self) { pointer, _ in
                for index in 0..<min(pointer.count, input.mask.count) {
                    pointer[index] = input.mask[index]
                }
            }
            guard let provider = try? MLDictionaryFeatureProvider(dictionary: [
                Self.imageInput: MLFeatureValue(pixelBuffer: pixels),
                Self.maskInput: MLFeatureValue(multiArray: mask),
            ]),
                let output = try? model.prediction(from: provider),
                let array = output.featureValue(for: Self.scoresOutput)?.multiArrayValue,
                array.count == SubjectQualityScores.outputNames.count else { return nil }
            return SubjectQualityScores(values: (0..<array.count).map { array[$0].doubleValue })
        }
    }
}
