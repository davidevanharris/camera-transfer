import Foundation
import CoreML
import CoreGraphics
import CoreVideo

// A detector model in a slot (today one: "Animal model", AnimalDetectorRFDETR.mlpackage, bundled). A slot whose file
// is absent is simply unavailable and Built-in is used. Nothing is downloaded, ever: the file is looked up in the
// app bundle at run time (docs/DETECTOR-SWITCH.md).
//
// A slot's model is found in this order:
// 1. `<compiledResource>.mlmodelc` in the bundle (Xcode compiles `<compiledResource>.mlpackage` in
//    CameraTransfer/Resources/Models/ to this);
// 2. `<packResource>.pack` in the bundle (the species model's "CTPACK01" container, tools/species-id/pack.py,
//    holding the .mlpackage contents): unpacked and compiled once on the device and kept in Application
//    Support/SubjectDetector/<slot>/<pack id>-<OS version>/ (excluded from backup), as the species model is.
//
// Loading is lazy, on the CPU only (`ModelCompute`), under the detector's lock, once per launch; a prediction holds the
// same lock, so one inference runs at a time for the slot. `unload` lets the model go (SubjectDetectorCenter calls it
// on memory warnings and pressure and after a fallback; not at pass end or in the background).

/// Where a slot's model file is.
struct SubjectDetectorSlot: Equatable, Sendable {
    var choice: SubjectDetectorChoice
    /// Bundle name of an Xcode-compiled model (".mlmodelc").
    var compiledResource: String
    /// Bundle name of a packed model (".pack").
    var packResource: String

    static let animalModel = SubjectDetectorSlot(choice: .animalModel, compiledResource: "AnimalDetectorRFDETR",
                                                 packResource: "subject_detector_animal")

    /// Where the model file is, if this build has one (a file lookup only: cheap, safe on any thread).
    enum Location: Equatable, Sendable {
        case compiled(URL)
        case pack(URL)
    }

    func locate(in bundles: [Bundle] = [.main, Bundle(for: CoreMLSubjectDetector.self)]) -> Location? {
        for bundle in bundles {
            if let url = bundle.url(forResource: compiledResource, withExtension: "mlmodelc") { return .compiled(url) }
        }
        for bundle in bundles {
            if let url = bundle.url(forResource: packResource, withExtension: "pack") { return .pack(url) }
        }
        return nil
    }
}

/// The on-device copy of a packed model, compiled once (the species model's pattern, smaller: a few MB).
enum SubjectDetectorModelStore {
    static func root(base: URL? = nil) -> URL {
        let support = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("SubjectDetector", isDirectory: true)
    }

    static func folder(slot: SubjectDetectorChoice, packID: String,
                       os: String = ProcessInfo.processInfo.operatingSystemVersionString, base: URL? = nil) -> URL {
        let safeOS = String(os.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" })
        return root(base: base).appendingPathComponent(slot.rawValue, isDirectory: true)
            .appendingPathComponent("\(packID.prefix(24))-\(safeOS)", isDirectory: true)
    }

    /// The compiled model for the pack, unpacking (every file checked) and compiling first when this pack id has
    /// not been prepared on this OS yet. Older copies of the slot are removed. Partial files are removed on failure.
    static func compiledModel(packURL: URL, slot: SubjectDetectorChoice, base: URL? = nil) throws -> URL {
        let fileManager = FileManager.default
        let id = try SpeciesPack.id(of: packURL)
        let folder = folder(slot: slot, packID: id, base: base)
        let compiled = folder.appendingPathComponent("Model.mlmodelc", isDirectory: true)
        if fileManager.fileExists(atPath: compiled.path) { return compiled }
        let slotRoot = folder.deletingLastPathComponent()
        try? fileManager.removeItem(at: slotRoot)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = root(base: base)
        try? excluded.setResourceValues(values)
        let unpacked = folder.appendingPathComponent("unpacked", isDirectory: true)
        var temporary: URL?
        do {
            let package = unpacked.appendingPathComponent("Model.mlpackage", isDirectory: true)
            try SpeciesPack.unpack(at: packURL, to: package)
            temporary = try MLModel.compileModel(at: package)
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

enum SubjectDetectorError: Error, Equatable {
    case notInBuild
    case adapterNotFinished
    case couldNotLoad
    case wrongShape
    case predictionFailed
}

/// Runs one prediction: input name and value (an image or a float tensor) in, named outputs out. Injected so tests
/// can run the detector's resize, tensor encoding, tiling and decoding without a model.
protocol DetectorModelRunning: AnyObject, Sendable {
    func predict(input: String, value: MLFeatureValue) throws -> [String: DetectorTensor]
}

/// A Core ML model as a `DetectorModelRunning`.
final class CoreMLDetectorRunner: DetectorModelRunning, @unchecked Sendable {
    let model: MLModel

    init(model: MLModel) {
        self.model = model
    }

    func predict(input: String, value: MLFeatureValue) throws -> [String: DetectorTensor] {
        let provider = try MLDictionaryFeatureProvider(dictionary: [input: value])
        let output = try model.prediction(from: provider)
        var result: [String: DetectorTensor] = [:]
        for name in output.featureNames {
            if let array = output.featureValue(for: name)?.multiArrayValue {
                result[name] = DetectorTensor(array)
            }
        }
        return result
    }
}

extension DetectorTensor {
    /// The values of `array`, row-major, whatever its element type and strides.
    /// The most values one output is read into (a detector's outputs have at most a few million).
    static let maxValues = 1 << 24

    init(_ array: MLMultiArray) {
        let shape = array.shape.map(\.intValue)
        // Checked before anything is allocated: a model whose output claims more values is read as empty (no
        // detections) instead of asking for a buffer that cannot be had.
        guard array.count > 0, array.count <= DetectorTensor.maxValues, shape.allSatisfy({ $0 >= 0 }) else {
            self.init(shape: shape, values: [])
            return
        }
        let count = array.count
        var values = [Float](repeating: 0, count: count)
        var expected = 1
        var contiguous = true
        for (dimension, stride) in zip(shape, array.strides.map(\.intValue)).reversed() {
            if stride != expected { contiguous = false }
            expected *= dimension
        }
        if contiguous && array.dataType == .float32 {
            array.withUnsafeBufferPointer(ofType: Float.self) { pointer in
                for index in 0..<min(count, pointer.count) { values[index] = pointer[index] }
            }
        } else if contiguous && array.dataType == .double {
            array.withUnsafeBufferPointer(ofType: Double.self) { pointer in
                for index in 0..<min(count, pointer.count) { values[index] = Float(pointer[index]) }
            }
        } else if contiguous {
            // Float16 and other types: through NSNumber (slower, still a single pass).
            for index in 0..<count { values[index] = array[index].floatValue }
        } else {
            var indices = [Int](repeating: 0, count: shape.count)
            for index in 0..<count {
                values[index] = array[indices.map { NSNumber(value: $0) }].floatValue
                var dimension = shape.count - 1
                while dimension >= 0 {
                    indices[dimension] += 1
                    if indices[dimension] < shape[dimension] { break }
                    indices[dimension] = 0
                    dimension -= 1
                }
            }
        }
        self.init(shape: shape, values: values)
    }
}

/// A slot's model with its adapter.
final class CoreMLSubjectDetector: SubjectDetecting, @unchecked Sendable {
    let slot: SubjectDetectorSlot
    let adapter: any DetectorOutputAdapter
    private let locate: @Sendable () -> SubjectDetectorSlot.Location?
    /// Loads a runner for a model location (tests pass their own).
    private let loader: @Sendable (SubjectDetectorSlot.Location, SubjectDetectorChoice) throws -> DetectorModelRunning
    private let lock = NSLock()
    /// The loaded runner and the compute units it was loaded with.
    private var runnerSlot: ModelSlot<DetectorModelRunning>
    private var loadSecondsStorage: Double?
    /// The model file's location, looked up once (the bundle does not change while the app runs). Its own lock, so
    /// asking for availability never waits for a prediction.
    private let locationLock = NSLock()
    private var located: SubjectDetectorSlot.Location??

    var choice: SubjectDetectorChoice { slot.choice }

    init(slot: SubjectDetectorSlot, adapter: any DetectorOutputAdapter,
         locate: (@Sendable () -> SubjectDetectorSlot.Location?)? = nil,
         loader: (@Sendable (SubjectDetectorSlot.Location, SubjectDetectorChoice) throws -> DetectorModelRunning)? = nil,
         counter: CoreMLLoadCounter = .shared) {
        self.slot = slot
        self.adapter = adapter
        self.locate = locate ?? { slot.locate() }
        self.loader = loader ?? { location, choice in try CoreMLSubjectDetector.loadRunner(location, slot: choice) }
        runnerSlot = ModelSlot(name: slot.choice.rawValue, counter: counter)
    }

    /// Whether this build has the slot's model file and its adapter is finished (cheap; safe on any thread).
    var isAvailable: Bool { adapter.isFinished && location != nil }

    var location: SubjectDetectorSlot.Location? {
        locationLock.withLock {
            if let located { return located }
            let found = locate()
            located = .some(found)
            return found
        }
    }

    var isLoaded: Bool { lock.withLock { runnerSlot.model != nil } }

    /// Seconds the last load took (unpack and compile included the first time).
    var loadSeconds: Double? { lock.withLock { loadSecondsStorage } }

    /// Loads the model now if it is not loaded (blocking; never on the main thread). Throws when it cannot.
    func load() throws {
        lock.lock()
        defer { lock.unlock() }
        _ = try loadedLocked()
    }

    func unload() {
        lock.withLock { runnerSlot.release() }
    }

    /// Loads the model before a run's first frame (`VisionFrameAnalyzer.warmUp`). Blocking; never on the main thread.
    func prepare() throws {
        dispatchPrecondition(condition: .notOnQueue(.main))
        try load()
    }

    private func loadedLocked() throws -> DetectorModelRunning {
        let units = ModelCompute.units(for: .subjectDetector)
        if let runner = runnerSlot.model, runnerSlot.units == units { return runner }
        guard adapter.isFinished else { throw SubjectDetectorError.adapterNotFinished }
        guard let location else { throw SubjectDetectorError.notInBuild }
        let started = Date()
        let choice = slot.choice
        let loaded = try runnerSlot.load(units: units) { try loader(location, choice) }
        loadSecondsStorage = Date().timeIntervalSince(started)
        return loaded
    }

    /// The CPU only (`ModelCompute`): RF-DETR Nano, 26 MB, 8-bit; 27 ms a prediction on the CPU against 18 ms on the
    /// Neural Engine (Mac M4, docs/DETECTOR-SWITCH.md), and no Neural Engine address space. The load is counted by
    /// the detector's `ModelSlot`.
    static func loadRunner(_ location: SubjectDetectorSlot.Location, slot: SubjectDetectorChoice,
                           units: MLComputeUnits = ModelCompute.units(for: .subjectDetector)) throws -> DetectorModelRunning {
        let compiled: URL
        switch location {
        case .compiled(let url): compiled = url
        case .pack(let url): compiled = try SubjectDetectorModelStore.compiledModel(packURL: url, slot: slot)
        }
        guard let model = try? MLModel(contentsOf: compiled, configuration: ModelCompute.configuration(units)) else {
            throw SubjectDetectorError.couldNotLoad
        }
        return CoreMLDetectorRunner(model: model)
    }

    /// Detections in `image` (blocking; loads the model on first use). Throws when the model cannot be loaded or a
    /// prediction fails; an empty answer means nothing was found.
    func detect(_ image: CGImage) throws -> [SubjectDetection] {
        dispatchPrecondition(condition: .notOnQueue(.main))
        lock.lock()
        defer { lock.unlock() }
        let regions = adapter.usesTiles ? DetectorTiles.regions : [NormRect(x: 0, y: 0, width: 1, height: 1)]
        let perTile = try detectLocked(image, regions: regions)
        return regions.count == 1 ? perTile[0] : DetectorTiles.merge(perTile)
    }

    /// Detections inside each region (normalised crops), in whole-image coordinates, one list per region (the second
    /// look for small subjects). Blocking; loads the model on first use.
    func detect(_ image: CGImage, regions: [NormRect]) throws -> [[SubjectDetection]] {
        dispatchPrecondition(condition: .notOnQueue(.main))
        lock.lock()
        defer { lock.unlock() }
        return try detectLocked(image, regions: regions)
    }

    private func detectLocked(_ image: CGImage, regions: [NormRect]) throws -> [[SubjectDetection]] {
        let runner = try loadedLocked()
        var perTile: [[SubjectDetection]] = []
        for region in regions {
            let found = try autoreleasepool { () throws -> [SubjectDetection] in
                guard let crop = Self.crop(image, to: region) else { return [] }
                let geometry = adapter.resize == .letterboxTopLeft
                    ? DetectorGeometry.letterbox(side: adapter.inputSide, imageWidth: crop.width, imageHeight: crop.height)
                    : DetectorGeometry.stretch(side: adapter.inputSide, imageWidth: crop.width, imageHeight: crop.height)
                guard let pixels = DetectorInputRenderer.render(crop, geometry: geometry, padGrey: adapter.padGrey),
                      let value = DetectorInputRenderer.featureValue(pixels, encoding: adapter.inputEncoding) else {
                    throw SubjectDetectorError.predictionFailed
                }
                let outputs: [String: DetectorTensor]
                do {
                    outputs = try runner.predict(input: adapter.imageInput, value: value)
                } catch {
                    throw SubjectDetectorError.predictionFailed
                }
                guard adapter.requiredOutputs.allSatisfy({ outputs[$0] != nil }) else { throw SubjectDetectorError.wrongShape }
                return adapter.decode(outputs, geometry: geometry, source: slot.choice)
                    .map { var copy = $0; copy.box = DetectorTiles.toImage($0.box, tile: region); return copy }
            }
            perTile.append(found)
        }
        return perTile
    }

    /// `image` cut to a normalised region (the whole image is returned as it is).
    static func crop(_ image: CGImage, to region: NormRect) -> CGImage? {
        if region.x == 0, region.y == 0, region.width == 1, region.height == 1 { return image }
        let rect = CGRect(x: (region.x * Double(image.width)).rounded(), y: (region.y * Double(image.height)).rounded(),
                          width: (region.width * Double(image.width)).rounded(), height: (region.height * Double(image.height)).rounded())
        guard rect.width >= 16, rect.height >= 16 else { return nil }
        return image.cropping(to: rect)
    }
}

/// Draws an image into the model's square input (BGRA, 8 bits per channel), and turns that into the model's input.
enum DetectorInputRenderer {
    /// The model input for a rendered square: the buffer itself, or a normalised float tensor 1 × 3 × side × side.
    static func featureValue(_ pixels: CVPixelBuffer, encoding: DetectorInputEncoding) -> MLFeatureValue? {
        switch encoding {
        case .image:
            return MLFeatureValue(pixelBuffer: pixels)
        case .normalisedTensor(let mean, let std):
            return normalisedTensor(pixels, mean: mean, std: std).map { MLFeatureValue(multiArray: $0) }
        }
    }

    /// RGB planes of a BGRA buffer as float32 `(value / 255 - mean) / std` per channel, shape 1 × 3 × height × width.
    static func normalisedTensor(_ pixels: CVPixelBuffer, mean: [Float], std: [Float]) -> MLMultiArray? {
        guard mean.count == 3, std.count == 3, std.allSatisfy({ $0 > 0 }),
              CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA else { return nil }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        guard width > 0, height > 0, width <= maxSide, height <= maxSide,
              let array = try? MLMultiArray(shape: [1, 3, NSNumber(value: height), NSNumber(value: width)], dataType: .float32)
        else { return nil }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixels)
        let plane = width * height
        // Per channel: value × scale + offset, with scale = 1 / (255 × std) and offset = -mean / std.
        let scale = (0..<3).map { 1 / (255 * std[$0]) }
        let offset = (0..<3).map { -mean[$0] / std[$0] }
        array.withUnsafeMutableBufferPointer(ofType: Float.self) { output, _ in
            guard output.count >= 3 * plane else { return }
            for y in 0..<height {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width {
                    let pixel = row + x * 4  // B, G, R, A (premultiplied; the image is opaque)
                    let index = y * width + x
                    output[index] = Float(pixel[2]) * scale[0] + offset[0]
                    output[plane + index] = Float(pixel[1]) * scale[1] + offset[1]
                    output[2 * plane + index] = Float(pixel[0]) * scale[2] + offset[2]
                }
            }
        }
        return array
    }

    /// Letterbox (top left, `padGrey` elsewhere) or stretch, per `geometry`.
    /// The largest model input side accepted (detectors take 320 to 1280 px; the side comes from a model pack).
    static let maxSide = 4096

    static func render(_ image: CGImage, geometry: DetectorGeometry, padGrey: UInt8) -> CVPixelBuffer? {
        let side = geometry.side
        guard side > 0, side <= maxSide else { return nil }
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true]
        guard CVPixelBufferCreate(kCFAllocatorDefault, side, side, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let grey = CGFloat(padGrey) / 255
        context.setFillColor(red: grey, green: grey, blue: grey, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .high
        // Core Graphics puts y = 0 at the bottom; the first row in memory is the top. The scaled image goes at the
        // top left in memory, as the training letterbox does.
        let width = geometry.scaledWidth, height = geometry.scaledHeight
        context.draw(image, in: CGRect(x: 0, y: side - height, width: width, height: height))
        return buffer
    }
}
