import Foundation
import CoreML
import CoreGraphics
import CoreVideo
import Vision

// Species identifier, Core ML side (UNCOMPILED prototype, not wired into any screen).
//
// The model, the label list and the embedding matrix are bundled files; when any is missing the identifier
// is simply unavailable and the app builds and runs as before (no compile-time switch needed: the resources
// are looked up by name at run time). Nothing is downloaded, ever. The same pattern as `AssessmentModel`:
// lazy load under a lock, all compute units then CPU only, work on a dispatch queue off the main thread.
// All calls here block: call them only from `CullBlockingWork.run(.analysis)` or another background queue,
// never from the main actor.

final class SpeciesIdentifier: @unchecked Sendable {
    static let shared = SpeciesIdentifier()

    /// Bundle resource names (the converter writes these; Xcode compiles the package to `.mlmodelc`).
    static let modelResource = "BioCLIP2Image"
    static let labelsResource = "species_labels"
    static let matrixResource = "species_embeddings"
    static let metaResource = "species_meta"
    /// Written into cached results so a different model or list invalidates them.
    static let modelTag = "bioclip2-vitl14-v1"

    private struct Meta: Decodable {
        var count: Int
        var dim: Int
        var logitScale: Double?
    }

    private let lock = NSLock()
    private var model: MLModel?
    private var index: SpeciesIndex?
    private var loadFailed = false
    private(set) var failure: String?
    private(set) var computeUnits: String?

    private func url(_ name: String, _ ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle(for: SpeciesIdentifier.self).url(forResource: name, withExtension: ext)
    }

    /// Whether the model and the label files are in this build (cheap; safe on any thread).
    var isAvailable: Bool {
        url(Self.modelResource, "mlmodelc") != nil && url(Self.labelsResource, "tsv") != nil
            && url(Self.matrixResource, "f16") != nil && url(Self.metaResource, "json") != nil
    }

    private func loadedLocked() -> (MLModel, SpeciesIndex)? {
        if let model, let index { return (model, index) }
        guard !loadFailed else { return nil }
        guard let modelURL = url(Self.modelResource, "mlmodelc"), let labelsURL = url(Self.labelsResource, "tsv"),
              let matrixURL = url(Self.matrixResource, "f16"), let metaURL = url(Self.metaResource, "json") else {
            loadFailed = true
            failure = "not in this build"
            return nil
        }
        guard let meta = (try? Data(contentsOf: metaURL)).flatMap({ try? JSONDecoder().decode(Meta.self, from: $0) }),
              let scale = meta.logitScale, scale > 0,
              let labelText = try? String(contentsOf: labelsURL, encoding: .utf8),
              let matrixData = try? Data(contentsOf: matrixURL, options: .mappedIfSafe) else {
            loadFailed = true
            failure = "label files unreadable"
            return nil
        }
        let labels = labelText.split(separator: "\n", omittingEmptySubsequences: true).compactMap(SpeciesLabel.parse(line:))
        let loadedIndex = SpeciesIndex(labels: labels, matrix: SpeciesMath.floats(fromHalfData: matrixData),
                                       dim: meta.dim, logitScale: Float(scale))
        guard loadedIndex.isConsistent, loadedIndex.count == meta.count else {
            loadFailed = true
            failure = "label list and matrix do not match"
            return nil
        }
        for (units, label) in [(MLComputeUnits.all, "all"), (.cpuOnly, "CPU only")] {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = units
            if let loaded = try? MLModel(contentsOf: modelURL, configuration: configuration) {
                model = loaded
                index = loadedIndex
                computeUnits = label
                return (loaded, loadedIndex)
            }
        }
        loadFailed = true
        failure = "model could not be loaded"
        return nil
    }

    /// The unit-length image embedding of `image` (the model resizes the short side to 224 and centre-crops,
    /// as the converter's preprocessing does), or nil when unavailable or failed. Blocking.
    func embedding(for image: CGImage) -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        guard let (model, _) = loadedLocked() else { return nil }
        return autoreleasepool { () -> [Float]? in
            let options: [MLFeatureValue.ImageOption: Any] = [.cropAndScale: VNImageCropAndScaleOption.centerCrop.rawValue]
            guard let value = try? MLFeatureValue(cgImage: image, pixelsWide: 224, pixelsHigh: 224,
                                                  pixelFormatType: kCVPixelFormatType_32BGRA, options: options),
                  let input = try? MLDictionaryFeatureProvider(dictionary: ["image": value]),
                  let output = try? model.prediction(from: input),
                  let array = output.featureValue(for: "embedding")?.multiArrayValue, array.count > 0 else { return nil }
            let values = (0..<array.count).map { array[$0].floatValue }
            return SpeciesMath.normalised(values)
        }
    }

    /// Identifies `image`, optionally only the subject: `subject` is the normalised box (top-left origin) the
    /// culling analysis already has. Blocking.
    func identify(_ image: CGImage, subject: NormRect? = nil, topK: Int = 5) -> (embedding: [Float], prediction: SpeciesPrediction)? {
        var source = image
        if let subject {
            let rect = SpeciesBurst.cropRect(subject: subject, imageWidth: image.width, imageHeight: image.height)
            if rect.width >= 32, rect.height >= 32, let cropped = image.cropping(to: rect) { source = cropped }
        }
        guard let embedding = embedding(for: source) else { return nil }
        lock.lock()
        let loadedIndex = index
        lock.unlock()
        guard let loadedIndex, let prediction = SpeciesClassifier.predict(embedding: embedding, index: loadedIndex, k: topK) else { return nil }
        return (embedding, prediction)
    }

    /// Runs `identify` on the analysis queue, so nothing blocks the main actor or Swift's thread pool.
    func identifyInBackground(_ image: CGImage, subject: NormRect? = nil) async -> (embedding: [Float], prediction: SpeciesPrediction)? {
        try? await CullBlockingWork.run(.analysis) { [self] in identify(image, subject: subject) }
    }
}
