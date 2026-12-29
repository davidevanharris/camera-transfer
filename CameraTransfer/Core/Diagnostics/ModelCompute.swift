import Foundation
import CoreML
import UIKit

// Where each bundled Core ML model runs, and the rule that keeps the Neural Engine's share of the address space small.
//
// Every analysis crash report shows the Neural Engine holding 3 to 5 GB of the app's address space (77 to 116
// regions, 129 to 201 of its service threads) when an allocation failed. So:
// - In the background every model runs on the CPU only (and species identification does not run at all).
// - In front only the species model uses the Neural Engine: on the CPU it needs about 1 GB and seconds per photo.
//   The small models (NIMA, the animal detector, the subject quality model) run on the CPU: it costs them little
//   time (the detector: 27 ms on the CPU against 18 ms on the Neural Engine on a Mac) and no Neural Engine space.
// - Never `.all`: no GPU in work that can go on in the background.
// - A model is loaded once and kept (unloaded only on a memory warning, or for a Neural Engine copy, when the app
//   goes to the background); at most one Neural Engine model is loaded at a time (`NeuralEngineModels`).

enum ModelCompute {
    /// The app's Core ML models, for the compute-unit rule.
    enum Model: String, CaseIterable, Sendable {
        case species
        case nima
        case subjectDetector
        case subjectQuality

        /// Only the species model is too slow and too large on the CPU.
        var needsNeuralEngine: Bool { self == .species }
    }

    /// The rule: CPU only in the background; in front the Neural Engine (with the CPU) only for a model that needs it.
    static func units(background: Bool, needsNeuralEngine: Bool) -> MLComputeUnits {
        background || !needsNeuralEngine ? .cpuOnly : .cpuAndNeuralEngine
    }

    static func units(for model: Model, background: Bool = backgroundNow) -> MLComputeUnits {
        units(background: background, needsNeuralEngine: model.needsNeuralEngine)
    }

    /// Whether the app is in the background now (readable from any thread).
    static var backgroundNow: Bool { BackgroundCompute.isBackground }

    static func usesNeuralEngine(_ units: MLComputeUnits) -> Bool {
        units == .cpuAndNeuralEngine || units == .all
    }

    /// Short tag for load counts: "cpu", "ane", "gpu" or "all".
    static func tag(_ units: MLComputeUnits) -> String {
        switch units {
        case .cpuOnly: return "cpu"
        case .cpuAndNeuralEngine: return "ane"
        case .cpuAndGPU: return "gpu"
        default: return "all"
        }
    }

    /// Plain words for Tuning and the log.
    static func label(_ units: MLComputeUnits) -> String {
        switch units {
        case .cpuOnly: return "CPU only"
        case .cpuAndNeuralEngine: return "Neural Engine and CPU"
        case .cpuAndGPU: return "GPU and CPU"
        default: return "all compute units"
        }
    }

    /// The name a load is counted under: "species/ane", "NIMAAesthetic/cpu".
    static func loadName(_ name: String, units: MLComputeUnits) -> String {
        "\(name)/\(tag(units))"
    }

    /// Counts one model load and writes one line to the import log with the address space right after it.
    static func recordLoad(_ name: String, units: MLComputeUnits, counter: CoreMLLoadCounter = .shared,
                           log: @Sendable (String) -> Void = { ImportLog.shared.append($0) }) {
        counter.recordLoad(loadName(name, units: units))
        log("Model loaded: \(loadName(name, units: units)) (\(label(units))), " + AddressSpace.logLine(AddressSpace.snapshot()))
    }

    static func configuration(_ units: MLComputeUnits) -> MLModelConfiguration {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        return configuration
    }
}

/// One owner's loaded model and the compute units it was loaded with: asked again with the same units it returns the
/// same model; with other units it lets the old one go first. Not thread-safe: use it under the owner's own lock.
struct ModelSlot<Model> {
    let name: String
    let counter: CoreMLLoadCounter
    let registry: NeuralEngineModels
    let log: @Sendable (String) -> Void
    private(set) var model: Model?
    private(set) var units: MLComputeUnits?

    init(name: String, counter: CoreMLLoadCounter = .shared, registry: NeuralEngineModels = .shared,
         log: @escaping @Sendable (String) -> Void = { ImportLog.shared.append($0) }) {
        self.name = name
        self.counter = counter
        self.registry = registry
        self.log = log
    }

    /// The model for `units`, loading it with `make` when it is not loaded with these units. A Neural Engine load
    /// first lets every other Neural Engine model go.
    mutating func load(units: MLComputeUnits, _ make: () throws -> Model) rethrows -> Model {
        if let model, self.units == units { return model }
        release()
        let neural = ModelCompute.usesNeuralEngine(units)
        if neural { registry.willLoad(name) }
        // Noted in the analysis trail: a death during a lazy load reads "loading a model".
        let loaded = try AnalysisTrail.shared.whileLoadingModel(make)
        model = loaded
        self.units = units
        if neural { registry.didLoad(name) }
        ModelCompute.recordLoad(name, units: units, counter: counter, log: log)
        return loaded
    }

    /// Lets the model go (the owner's next `load` loads it again).
    mutating func release() {
        guard model != nil else { return }
        if let units, ModelCompute.usesNeuralEngine(units) { registry.didRelease(name) }
        model = nil
        units = nil
    }
}

/// The models loaded on the Neural Engine now, and how to let each go. Before one loads, the others are let go, so
/// at most one holds Neural Engine space; when the app goes to the background all of them are let go.
/// A release callback must not wait for anything (it hands the unload to its owner's queue): it is called while
/// another model is loading, or on the main thread.
final class NeuralEngineModels: @unchecked Sendable {
    static let shared = NeuralEngineModels(releaseOn: UIApplication.didEnterBackgroundNotification)

    private let lock = NSLock()
    private var releasers: [String: @Sendable () -> Void] = [:]
    private var loaded: Set<String> = []
    private var observer: NSObjectProtocol?

    /// `notification`: when to let every Neural Engine model go (the app's: going to the background; nil: never).
    init(releaseOn notification: Notification.Name? = nil) {
        guard let notification else { return }
        observer = NotificationCenter.default.addObserver(forName: notification, object: nil, queue: nil) { [weak self] _ in
            self?.releaseAll()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// How the owner of `name` lets its Neural Engine copy go.
    func register(_ name: String, release: @escaping @Sendable () -> Void) {
        lock.withLock { releasers[name] = release }
    }

    /// `name` is about to load on the Neural Engine: every other loaded one is let go first.
    func willLoad(_ name: String) {
        let others = lock.withLock { () -> [@Sendable () -> Void] in
            let names = loaded.subtracting([name])
            loaded.subtract(names)
            return names.compactMap { releasers[$0] }
        }
        others.forEach { $0() }
    }

    func didLoad(_ name: String) {
        lock.withLock { _ = loaded.insert(name) }
    }

    func didRelease(_ name: String) {
        lock.withLock { _ = loaded.remove(name) }
    }

    /// Lets every Neural Engine model go (the app went to the background; call it also before background analysis
    /// starts).
    func releaseAll() {
        let all = lock.withLock { () -> [@Sendable () -> Void] in
            let names = loaded
            loaded.removeAll()
            return names.compactMap { releasers[$0] }
        }
        all.forEach { $0() }
    }

    var loadedNames: Set<String> { lock.withLock { loaded } }
}
