import Foundation
import CoreML
import CoreGraphics
import CoreVideo
import Vision
import UIKit

// Species identifier, Core ML side. The model, the two label lists and their matrices are bundled files; when any
// is missing the identifier is simply unavailable and the app builds and runs as before (the resources are looked
// up by name at run time, no compile-time switch). Nothing is downloaded, ever.
//
// Model delivery: the bundle holds ONE plain file, `species_model.pack` (SpeciesPack). On first use it is
// unpacked, compiled (MLModel.compileModel) and the compiled copy is kept in Application Support under the
// pack's id, so later launches and later app updates (same pack id) do not unpack or compile again.
//
// All model calls run on the identifier's own serial queue (`run`, `prepareInBackground`), one at a time for the
// whole app, never on the main actor. Preparing (first use: unpack, compile) and loading is its own step before a
// pass; an identification never prepares the model. In front it runs on the Neural Engine (`ModelCompute`), loaded
// once and kept between passes; it is let go on memory warnings and pressure, and when the app goes to the background
// (`NeuralEngineModels`), where it is never loaded: identification waits for the app to be in front.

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

    /// The compiled model of this pack when it was prepared earlier, else nil (cheap).
    static func existingCompiled(packURL: URL, base: URL? = nil) -> URL? {
        guard let id = try? SpeciesPack.id(of: packURL) else { return nil }
        let compiled = folder(packID: id, base: base).appendingPathComponent(compiledName, isDirectory: true)
        return FileManager.default.fileExists(atPath: compiled.path) ? compiled : nil
    }

    /// Free space a first preparation needs: the unpacked package (about 305 MB), the compiled copy (about the same),
    /// Core ML's temporary files and room left for the rest of the app. About 1.5 GB.
    static let spaceNeeded: Int64 = 1_500_000_000

    /// Whether there is room to prepare (pure). Unknown space counts as room.
    static func hasRoom(available: Int64?) -> Bool {
        guard let available else { return true }
        return available >= spaceNeeded
    }

    static func availableSpace(base: URL? = nil) -> Int64? {
        let support = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let support else { return nil }
        let probe = FileManager.default.fileExists(atPath: support.path) ? support : support.deletingLastPathComponent()
        return (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    enum PrepareError: Error, Equatable {
        case notEnoughSpace
        case cancelled
    }

    /// Returns the compiled model for the pack, preparing it first when this pack id has not been compiled yet:
    /// space check, unpack (about 305 MB, every file checked), compile. Blocking and slow the first time.
    /// `isCancelled` is asked between the steps. On any failure the partial files are removed. Other folders under
    /// `root` are removed.
    static func compiledModel(packURL: URL, base: URL? = nil, available: Int64? = nil,
                              isCancelled: () -> Bool = { false }) throws -> URL {
        let fileManager = FileManager.default
        let id = try SpeciesPack.id(of: packURL)
        let folder = folder(packID: id, base: base)
        let compiled = folder.appendingPathComponent(compiledName, isDirectory: true)
        if fileManager.fileExists(atPath: compiled.path) { return compiled }
        guard hasRoom(available: available ?? availableSpace(base: base)) else { throw PrepareError.notEnoughSpace }
        if isCancelled() { throw PrepareError.cancelled }
        let rootURL = root(base: base)
        try? fileManager.removeItem(at: rootURL)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = rootURL
        try? excluded.setResourceValues(values)
        let unpacked = folder.appendingPathComponent("unpacked", isDirectory: true)
        var temporary: URL?
        do {
            let package = unpacked.appendingPathComponent(packedName, isDirectory: true)
            try SpeciesPack.unpack(at: packURL, to: package)
            if isCancelled() { throw PrepareError.cancelled }
            temporary = try MLModel.compileModel(at: package)
            // A finished compile is kept even when the run was cancelled meanwhile (the app left): it cannot be
            // interrupted, so throwing it away only meant doing all of it again next time. The caller still
            // checks for the cancel before loading the model.
            try fileManager.moveItem(at: temporary!, to: compiled)
            try? fileManager.removeItem(at: unpacked)
            return compiled
        } catch {
            try? fileManager.removeItem(at: unpacked)
            if let temporary { try? fileManager.removeItem(at: temporary) }
            try? fileManager.removeItem(at: folder)
            throw error
        }
    }
}

final class SpeciesIdentifier: @unchecked Sendable {
    static let shared = SpeciesIdentifier()

    /// Bundle resource names.
    static let packResource = "species_model"
    static let metaResource = "species_meta"
    /// Written into cached results so a different model or list invalidates them (the converter's tag).
    static let modelTag = "bioclip2-vitl14-int8-v2"
    /// Shown when the model cannot run on this device.
    static let unavailableLine = "Species identification is not available on this device."
    static let noSpaceLine = "Not enough space to prepare the species model. Free about 1.5 GB and try again."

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

    /// Every model call runs here, one at a time, whichever screen asked (Cull, Wildlife Log, Best Photos ...).
    private let queue = DispatchQueue(label: "species.model", qos: .utility, autoreleaseFrequency: .workItem)
    /// The model lock: held for a whole preparation (seconds) and for each identification. Never taken on the
    /// main thread; everything the main thread asks for is behind `stateLock`.
    private let lock = NSLock()
    /// Guards the pass bookkeeping, the status lines and the observers. Held only for a few instructions and
    /// never while waiting for `lock`, so the main thread never waits for a model load. Order: `lock`, then
    /// `stateLock`.
    private let stateLock = NSLock()
    /// The loaded model (Neural Engine and CPU), under `lock`.
    private var slot: ModelSlot<MLModel> {
        didSet { stateLock.withLock { loadedStorage = slot.model != nil } }
    }
    private var model: MLModel? { slot.model }
    private var loadedStorage = false
    /// Whether the app is in the background now (tests pass their own).
    private let isBackground: @Sendable () -> Bool
    private var animals: SpeciesIndex?
    private var plants: SpeciesIndex?
    /// Set when preparing or loading failed; cleared at the start of the next pass (`prepare`), so it is tried once more.
    private var loadFailed = false
    /// Tests: replaces the unpack, compile and load step (run with the model lock held, as the real one is).
    private let loadOverride: ((() -> Bool) -> String?)?
    private var failureStorage: String?
    private var computeUnitsStorage: String?
    private var loadSecondsStorage: Double?
    /// Species passes running now (`beginPass` / `endPass`).
    private var activePasses = 0
    /// Frames some screen is identifying now (`claim`), so two screens never identify the same photo.
    private var pending = SpeciesCoalescer()
    private var observers: [NSObjectProtocol] = []
    private var pressureSource: DispatchSourceMemoryPressure?

    /// Why the model is not usable, in plain words, or nil.
    var failure: String? { stateLock.withLock { failureStorage } }
    var computeUnits: String? { stateLock.withLock { computeUnitsStorage } }
    /// Seconds the last load took (unpack and compile included the first time).
    var loadSeconds: Double? { stateLock.withLock { loadSecondsStorage } }

    /// The name the model is counted and registered under.
    static let computeName = "species"

    init(isBackground: @escaping @Sendable () -> Bool = { ModelCompute.backgroundNow }, counter: CoreMLLoadCounter = .shared) {
        loadOverride = nil
        self.isBackground = isBackground
        slot = ModelSlot(name: Self.computeName, counter: counter)
        registerNeuralEngineRelease()
    }

    /// Tests: `load` stands in for preparing and loading the model.
    init(loadOverride: @escaping (() -> Bool) -> String?,
         isBackground: @escaping @Sendable () -> Bool = { ModelCompute.backgroundNow }) {
        self.loadOverride = loadOverride
        self.isBackground = isBackground
        slot = ModelSlot(name: Self.computeName)
        registerNeuralEngineRelease()
    }

    /// When another model loads on the Neural Engine, or the app goes to the background, the model is let go on the
    /// species queue (never waiting on the caller's thread).
    private func registerNeuralEngineRelease() {
        slot.registry.register(Self.computeName) { [weak self] in self?.unloadInBackground() }
    }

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
        var index = SpeciesIndex(labels: labels, matrix: [], dim: dim, logitScale: logitScale, quantized: data,
                                 rowScales: scales, finestRank: finest)
        index.buildGroups()
        return index.isConsistent ? index : nil
    }

    /// Called with the model lock held.
    private func fail(_ line: String) {
        loadFailed = true
        stateLock.withLock { failureStorage = line }
    }

    /// The label lists (kept after `unload`: memory-mapped matrices and the parsed names). Called with the lock held.
    private func listsLocked() -> Bool {
        if animals != nil || plants != nil { return true }
        guard let metaURL = url("species_meta.json"),
              let meta = (try? Data(contentsOf: metaURL)).flatMap({ try? JSONDecoder().decode(Meta.self, from: $0) }),
              let scale = meta.logitScale, scale > 0 else {
            fail("Species label files are unreadable.")
            return false
        }
        animals = meta.lists["animals"].flatMap { loadList($0, dim: meta.dim, logitScale: Float(scale)) }
        plants = meta.lists["plants"].flatMap { loadList($0, dim: meta.dim, logitScale: Float(scale)) }
        guard animals != nil || plants != nil else {
            fail("Species label files are unreadable.")
            return false
        }
        return true
    }

    /// Loads the compiled model on the Neural Engine (with the CPU for what it cannot run). No CPU-only fallback: on
    /// the CPU it needs about 1 GB and seconds per photo, so a device where this fails has no species identification
    /// (and in the background, where every model is CPU only, it is not loaded at all: `prepare`).
    private func loadModelLocked(_ compiled: URL) -> MLModel? {
        let units = ModelCompute.units(for: .species, background: false)
        return try? slot.load(units: units) { try MLModel(contentsOf: compiled, configuration: ModelCompute.configuration(units)) }
    }

    /// Prepares (first use: space check, unpack, compile) and loads the model, checking `isCancelled` between the
    /// steps. Blocking; runs on the species queue (`prepareInBackground`). A failure from an earlier pass is tried
    /// once more. Returns nil when ready, else the line to show. In the background it loads nothing and returns
    /// "cancelled" (the pass waits for the app to be in front): the Neural Engine copy is not allowed there, and the
    /// CPU one would take about 1 GB.
    func prepare(isCancelled: () -> Bool = { false }) -> String? {
        dispatchPrecondition(condition: .notOnQueue(.main))
        lock.lock()
        defer { lock.unlock() }
        if isBackground() { return "cancelled" }
        if model != nil { return nil }
        loadFailed = false
        stateLock.withLock { failureStorage = nil }
        if let loadOverride {
            listen()
            return loadOverride(isCancelled)
        }
        let started = Date()
        guard let packURL = url("species_model.pack") else {
            fail(SpeciesSettings.modelMissingLine)
            return failure
        }
        guard listsLocked() else { return failure }
        if isCancelled() { return "cancelled" }
        listen()
        for attempt in 0..<2 {
            let compiled: URL
            do {
                compiled = try SpeciesModelStore.compiledModel(packURL: packURL, isCancelled: isCancelled)
            } catch SpeciesModelStore.PrepareError.cancelled {
                return "cancelled"
            } catch SpeciesModelStore.PrepareError.notEnoughSpace {
                fail(Self.noSpaceLine)
                return failure
            } catch {
                fail("The species model could not be prepared.")
                return failure
            }
            if isCancelled() { return "cancelled" }
            if loadModelLocked(compiled) != nil {
                // The app left while the model loaded: let it go now (the background release may have come first).
                if isBackground() {
                    slot.release()
                    return "cancelled"
                }
                let seconds = Date().timeIntervalSince(started)
                stateLock.withLock {
                    computeUnitsStorage = ModelCompute.label(.cpuAndNeuralEngine)
                    loadSecondsStorage = seconds
                }
                return nil
            }
            // A cached compiled copy that will not load: remove it and prepare once more.
            if attempt == 0 { try? FileManager.default.removeItem(at: compiled.deletingLastPathComponent()) }
        }
        fail(Self.unavailableLine)
        return failure
    }

    /// `prepare` on the species queue; cancelling the task stops it between steps.
    func prepareInBackground() async -> String? {
        let flag = CancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    continuation.resume(returning: flag.isSet ? "cancelled" : prepare(isCancelled: { flag.isSet }))
                }
            }
        } onCancel: {
            flag.set()
        }
    }

    /// Whether the model is in memory now (never waits for a load in progress).
    var isLoaded: Bool { stateLock.withLock { loadedStorage } }

    /// Lets the model go (about 300 MB to 1 GB); the label lists stay. The next pass prepares it again (only loading:
    /// the compiled copy is kept). Waits for an identification in progress (the same lock): call it off the main
    /// actor, as `unloadInBackground` does.
    func unload() {
        lock.lock()
        slot.release()
        lock.unlock()
    }

    /// `unload` on the species queue, after whatever identification is running there.
    func unloadInBackground() {
        queue.async { [self] in unload() }
    }

    /// A species pass starts (any screen). Pair with `endPass`.
    func beginPass() {
        stateLock.withLock { activePasses += 1 }
    }

    /// A species pass ended. The model stays loaded for the next pass (loading it again each time was churn on the
    /// Neural Engine); it goes on a memory warning or when the app goes to the background.
    func endPass() {
        stateLock.withLock { activePasses = max(0, activePasses - 1) }
    }

    /// Claims a frame for identification; false when another screen is identifying it now.
    func claim(_ key: String) -> Bool { stateLock.withLock { pending.claim(key) } }
    func release(_ key: String) { stateLock.withLock { pending.release(key) } }

    /// Unload on a memory warning and on the system's memory-pressure event. Registered at the first preparation.
    /// (Going to the background lets the model go through `NeuralEngineModels`.) Takes only `stateLock`, as the
    /// observers do: a memory warning comes on the main thread while a load may hold the model lock.
    private func listen() {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            self?.unloadInBackground()
        })
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in self?.unloadInBackground() }
        source.resume()
        pressureSource = source
    }

    /// The app went to the background (main thread): lets the Neural Engine model go, also while a pass runs (the
    /// pass stops at its next photo in the background). Never waits for the model lock.
    func handleEnteredBackground() {
        unloadInBackground()
    }

    /// Loads everything now (benchmark); true when it is ready. Blocking; off the main actor.
    @discardableResult
    func warmUp() -> Bool {
        prepare() == nil
    }

    /// The unit-length image embedding of `image` (the model resizes the short side to 224 and centre-crops,
    /// as the converter's preprocessing does), or nil when the model is not prepared or failed. Blocking; never on the
    /// main thread. It never prepares the model itself: `prepare` is its own step before a pass.
    func embedding(for image: CGImage) -> [Float]? {
        dispatchPrecondition(condition: .notOnQueue(.main))
        lock.lock()
        defer { lock.unlock() }
        guard let model else { return nil }
        return autoreleasepool { () -> [Float]? in
            let options: [MLFeatureValue.ImageOption: Any] = [.cropAndScale: VNImageCropAndScaleOption.centerCrop.rawValue]
            func value(_ source: CGImage) -> MLFeatureValue? {
                try? MLFeatureValue(cgImage: source, pixelsWide: 224, pixelsHigh: 224,
                                    pixelFormatType: kCVPixelFormatType_32BGRA, options: options)
            }
            // Some images (grey, CMYK, 16-bit) are refused by the conversion: draw them as plain 8-bit sRGB once more.
            guard let value = value(image) ?? Self.plainRGB(image).flatMap(value),
                  let input = try? MLDictionaryFeatureProvider(dictionary: ["image": value]),
                  let output = try? model.prediction(from: input),
                  let array = output.featureValue(for: "embedding")?.multiArrayValue, array.count > 0 else { return nil }
            // An all-zero answer (seen in the Simulator on its GPU path) normalises to nil: treated as a failure.
            return SpeciesMath.normalised((0..<array.count).map { array[$0].floatValue })
        }
    }

    /// Runs `body` on the species queue, one at a time. A task cancelled before its turn comes returns nil without
    /// running it.
    func run<T>(_ body: @escaping @Sendable () -> T?) async -> T? {
        let flag = CancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    continuation.resume(returning: flag.isSet ? nil : body())
                }
            }
        } onCancel: {
            flag.set()
        }
    }

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    /// `image` drawn as 8-bit sRGB with alpha, short side at most 448 px (the model looks at 224), or nil.
    static func plainRGB(_ image: CGImage, shortSide: Int = 448) -> CGImage? {
        let scale = min(1, Double(shortSide) / Double(max(1, min(image.width, image.height))))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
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
        return SpeciesEvidence.make(embedding: result.embedding, answer: result.answer, modelTag: SpeciesEvidence.currentModelTag)
    }

    /// Runs `evidence` on the species queue (one at a time, cancellable before it starts), so nothing blocks the main
    /// actor or Swift's thread pool.
    func evidenceInBackground(_ image: CGImage, subject: NormRect?, kind: SubjectKind?) async -> SpeciesEvidence? {
        await run { [self] in evidence(for: image, subject: subject, kind: kind) }
    }
}
