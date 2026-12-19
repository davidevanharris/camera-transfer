import Foundation
import CoreML
import CoreGraphics
import CoreVideo
import Vision

// Species identifier, Core ML side. The model, the two label lists and their matrices are bundled files; when any
// is missing the identifier is simply unavailable and the app builds and runs as before (the resources are looked
// up by name at run time, no compile-time switch). Nothing is downloaded, ever.
//
// Model delivery: the bundle holds ONE plain file, `species_model.pack` (SpeciesPack). On first use it is
// unpacked, compiled (MLModel.compileModel) and the compiled copy is kept in Application Support under the
// pack's id, so later launches and later app updates (same pack id) do not unpack or compile again.
//
// All calls here block: call them only from `CullBlockingWork.run(.analysis)` or another background queue,
// never from the main actor.

/// Where the compiled model lives.
enum SpeciesModelStore {
    static let compiledName = "BioCLIP2Image-int8.mlmodelc"
    static let packedName = "BioCLIP2Image-int8.mlpackage"

    static func root(base: URL? = nil) -> URL {
        let support = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Species", isDirectory: true)
    }

    /// Folder for one pack id and one OS version (a compiled model is recompiled after an OS update).
    static func folder(packID: String, os: String = ProcessInfo.processInfo.operatingSystemVersionString, base: URL? = nil) -> URL {
        let safeOS = String(os.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" })
        return root(base: base).appendingPathComponent("\(packID.prefix(24))-\(safeOS)", isDirectory: true)
    }

    /// Returns the compiled model for the pack, compiling it first when this pack id has not been compiled yet.
    /// Blocking and slow the first time (unpack about 300 MB, compile). Other folders under `root` are removed.
    static func compiledModel(packURL: URL, base: URL? = nil) throws -> URL {
        let fileManager = FileManager.default
        let id = try SpeciesPack.id(of: packURL)
        let folder = folder(packID: id, base: base)
        let compiled = folder.appendingPathComponent(compiledName, isDirectory: true)
        if fileManager.fileExists(atPath: compiled.path) { return compiled }
        let rootURL = root(base: base)
        try? fileManager.removeItem(at: rootURL)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = rootURL
        try? excluded.setResourceValues(values)
        let unpacked = folder.appendingPathComponent("unpacked", isDirectory: true)
        let package = unpacked.appendingPathComponent(packedName, isDirectory: true)
        try SpeciesPack.unpack(at: packURL, to: package)
        let temporary = try MLModel.compileModel(at: package)
        try fileManager.moveItem(at: temporary, to: compiled)
        try? fileManager.removeItem(at: unpacked)
        return compiled
    }
}

final class SpeciesIdentifier: @unchecked Sendable {
    static let shared = SpeciesIdentifier()

    /// Bundle resource names.
    static let packResource = "species_model"
    static let metaResource = "species_meta"
    /// Written into cached results so a different model or list invalidates them (the converter's tag).
    static let modelTag = "bioclip2-vitl14-int8-v2"

    private struct ListMeta: Decodable {
        var count: Int
        var labels: String
        var matrix: String
        var finestRank: String
    }

    private struct Meta: Decodable {
        var dim: Int
        var logitScale: Double?
        var modelTag: String?
        var lists: [String: ListMeta]
    }

    private let lock = NSLock()
    private var model: MLModel?
    private var animals: SpeciesIndex?
    private var plants: SpeciesIndex?
    private var loadFailed = false
    private(set) var failure: String?
    private(set) var computeUnits: String?
    /// Seconds the last load took (unpack and compile included the first time).
    private(set) var loadSeconds: Double?

    private func url(_ file: String) -> URL? {
        let name = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension
        return Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle(for: SpeciesIdentifier.self).url(forResource: name, withExtension: ext)
    }

    /// Whether the model and the label files are in this build (cheap; safe on any thread).
    var isAvailable: Bool {
        url("species_model.pack") != nil && url("species_meta.json") != nil
    }

    private func loadList(_ meta: ListMeta, dim: Int, logitScale: Float) -> SpeciesIndex? {
        guard let labelsURL = url(meta.labels), let matrixURL = url(meta.matrix),
              let labelText = try? String(contentsOf: labelsURL, encoding: .utf8),
              let data = try? Data(contentsOf: matrixURL, options: .mappedIfSafe) else { return nil }
        let labels = labelText.split(separator: "\n", omittingEmptySubsequences: true).compactMap(SpeciesLabel.parse(line:))
        let rows = labels.count
        guard rows == meta.count, data.count == rows * dim + rows * 2 else { return nil }
        let scales = SpeciesMath.floats(fromHalfData: data.suffix(rows * 2))
        let finest = SpeciesRank.allCases.first { $0.noun == meta.finestRank } ?? .species
        let index = SpeciesIndex(labels: labels, matrix: [], dim: dim, logitScale: logitScale, quantized: data,
                                 rowScales: scales, finestRank: finest)
        return index.isConsistent ? index : nil
    }

    private func loadedLocked() -> (MLModel, SpeciesIndex?, SpeciesIndex?)? {
        if let model { return (model, animals, plants) }
        guard !loadFailed else { return nil }
        let started = Date()
        guard let packURL = url("species_model.pack"), let metaURL = url("species_meta.json") else {
            loadFailed = true
            failure = "not in this build"
            return nil
        }
        guard let meta = (try? Data(contentsOf: metaURL)).flatMap({ try? JSONDecoder().decode(Meta.self, from: $0) }),
              let scale = meta.logitScale, scale > 0 else {
            loadFailed = true
            failure = "label files unreadable"
            return nil
        }
        let loadedAnimals = meta.lists["animals"].flatMap { loadList($0, dim: meta.dim, logitScale: Float(scale)) }
        let loadedPlants = meta.lists["plants"].flatMap { loadList($0, dim: meta.dim, logitScale: Float(scale)) }
        guard loadedAnimals != nil || loadedPlants != nil else {
            loadFailed = true
            failure = "label lists unreadable"
            return nil
        }
        let compiled: URL
        do {
            compiled = try SpeciesModelStore.compiledModel(packURL: packURL)
        } catch {
            loadFailed = true
            failure = "model could not be prepared"
            return nil
        }
        for (units, label) in [(MLComputeUnits.all, "all"), (.cpuOnly, "CPU only")] {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = units
            if let loaded = try? MLModel(contentsOf: compiled, configuration: configuration) {
                model = loaded
                animals = loadedAnimals
                plants = loadedPlants
                computeUnits = label
                loadSeconds = Date().timeIntervalSince(started)
                return (loaded, loadedAnimals, loadedPlants)
            }
        }
        loadFailed = true
        failure = "model could not be loaded"
        return nil
    }

    /// Loads everything now (benchmark); true when it is ready. Blocking.
    @discardableResult
    func warmUp() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return loadedLocked() != nil
    }

    /// The unit-length image embedding of `image` (the model resizes the short side to 224 and centre-crops,
    /// as the converter's preprocessing does), or nil when unavailable or failed. Blocking.
    func embedding(for image: CGImage) -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        guard let (model, _, _) = loadedLocked() else { return nil }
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
    /// culling analysis already has. `kind` is what Apple Vision said the photo shows; it chooses the matrix.
    /// Blocking.
    func identify(_ image: CGImage, subject: NormRect? = nil, kind: SubjectKind? = nil) -> (embedding: [Float], answer: SpeciesAnswer)? {
        var source = image
        if let subject {
            let rect = SpeciesBurst.cropRect(subject: subject, imageWidth: image.width, imageHeight: image.height)
            if rect.width >= 32, rect.height >= 32, let cropped = image.cropping(to: rect) { source = cropped }
        }
        guard let embedding = embedding(for: source) else { return nil }
        lock.lock()
        let loadedAnimals = animals
        let loadedPlants = plants
        lock.unlock()
        guard let answer = SpeciesPlan.answer(embedding: embedding, kind: kind, animals: loadedAnimals, plants: loadedPlants) else { return nil }
        return (embedding, answer)
    }

    /// The result as it is kept with a frame.
    func evidence(for image: CGImage, subject: NormRect?, kind: SubjectKind?) -> SpeciesEvidence? {
        guard let result = identify(image, subject: subject, kind: kind) else { return nil }
        return SpeciesEvidence.make(embedding: result.embedding, answer: result.answer, modelTag: Self.modelTag)
    }

    /// Runs `evidence` on the analysis queue, so nothing blocks the main actor or Swift's thread pool.
    func evidenceInBackground(_ image: CGImage, subject: NormRect?, kind: SubjectKind?) async -> SpeciesEvidence? {
        await CullBlockingWork.perform(.analysis) { [self] in evidence(for: image, subject: subject, kind: kind) }
    }
}
