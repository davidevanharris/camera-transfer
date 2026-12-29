import Foundation
import CoreGraphics
import UIKit

/// The "Subject detector" setting (Cull Settings): the animal model unless the person chose Built-in.
enum SubjectDetectorSetting {
    static let key = "cullSubjectDetector"
    static let title = "Subject detector"
    static let footer = "Which on-device detector finds animals and people for Cull and Best Photos. Applies the next time you open a card, folder or Photos. Results are kept apart for each detector, so switching back is quick."
    /// Shown under a choice whose model file is not in the app.
    static let notInBuild = "Not in this build"

    /// The choice before the person picks one: the animal model. Unit tests run with Built-in unless a test stores
    /// or injects a choice, so the suite never loads the real model (and its results stay as they were).
    static var defaultChoice: SubjectDetectorChoice { defaultChoice(runningUnitTests: ImportLiveActivity.isRunningUnitTests) }

    static func defaultChoice(runningUnitTests: Bool) -> SubjectDetectorChoice {
        runningUnitTests ? .builtIn : .animalModel
    }

    static func stored(_ defaults: UserDefaults = .standard, default fallback: SubjectDetectorChoice = defaultChoice) -> SubjectDetectorChoice {
        defaults.string(forKey: key).flatMap(SubjectDetectorChoice.init(rawValue:)) ?? fallback
    }

    static func store(_ choice: SubjectDetectorChoice, _ defaults: UserDefaults = .standard) {
        defaults.set(choice.rawValue, forKey: key)
    }

    /// The detector that will really be used: the stored choice when it is available, else Built-in.
    static func effective(stored: SubjectDetectorChoice, available: Set<SubjectDetectorChoice>) -> SubjectDetectorChoice {
        stored == .builtIn || available.contains(stored) ? stored : .builtIn
    }
}

extension CullAnalysisKey {
    /// The analysis cache key for a detector: Built-in keeps the key as it is (every saved result stays valid);
    /// a model detector adds "|D=<detector>", so its results are kept apart and switching analyses again (once).
    static func scoped(_ key: String, detector: SubjectDetectorChoice) -> String {
        detector == .builtIn ? key : "\(key)\(detectorMarker)\(detector.rawValue)"
    }

    static let detectorMarker = "|D="

    /// Whether a result may be saved under `key`: a key of a model detector keeps only results that model really
    /// made (a frame analysed after a fallback to Built-in is shown, not saved, and analysed again next time).
    static func keeps(_ analysis: FrameAnalysis, forKey key: String) -> Bool {
        guard let range = key.range(of: detectorMarker) else { return true }
        return analysis.subjectDetector?.rawValue == String(key[range.upperBound...])
    }

    /// Where `analysis` is saved when asked to save it under `key`: `key` itself, unless that is a model detector's
    /// key and the analysis was not made by that model (a Built-in result reused or made after a fallback, then
    /// given faces, people or species): then under the key of the detector that made it, so the work is kept with
    /// the right detector and the model's key stays empty until the model analyses the photo. Pure.
    static func storageKey(for analysis: FrameAnalysis, requested key: String) -> String {
        guard !keeps(analysis, forKey: key), let range = key.range(of: detectorMarker) else { return key }
        return scoped(String(key[..<range.lowerBound]), detector: analysis.subjectDetector ?? .builtIn)
    }
}

/// What a model detector found in one frame (possibly nothing).
struct ModelDetections: Equatable, Sendable {
    var choice: SubjectDetectorChoice
    var detections: [SubjectDetection]
}

/// Model detections for the analyser, or nil to use the Built-in path. Injected so tests can use fakes.
protocol SubjectDetectionProviding: Sendable {
    func modelDetections(in image: CGImage) -> ModelDetections?
    /// Loads the chosen model before a run's first frame (`VisionFrameAnalyzer.warmUp`). Blocking, off the main
    /// thread; nothing by default.
    func warmUp()
}

extension SubjectDetectionProviding {
    func warmUp() {}

    /// The chosen model's detections inside `regions` (the second look for small subjects), one list per region; nil
    /// when the model is not in use. Nothing by default.
    func modelDetections(in image: CGImage, regions: [NormRect]) -> [[SubjectDetection]]? { nil }
}

/// Picks the detector the setting asks for, falls back to Built-in for the rest of a run when the model cannot be
/// used (not in this build, will not load, short of memory, keeps failing), and says so once per run. A model is
/// loaded once (on the CPU only, `ModelCompute`) and kept across runs and trips to the background: it is let go only
/// on memory warnings and pressure and after a fallback (loading and unloading it again was churn).
final class SubjectDetectorCenter: SubjectDetectionProviding, @unchecked Sendable {
    static let shared: SubjectDetectorCenter = {
        let center = SubjectDetectorCenter()
        center.observeSystemEvents()
        return center
    }()

    /// Why a run fell back to Built-in.
    enum Fallback: Equatable, Sendable {
        case notInBuild
        case couldNotLoad
        case shortOfMemory
        case keptFailing

        func line(for choice: SubjectDetectorChoice) -> String {
            switch self {
            case .notInBuild: return "The \(choice.name) is not in this build, so Built-in was used."
            case .couldNotLoad: return "The \(choice.name) couldn't be loaded, so Built-in was used for this run."
            case .shortOfMemory: return "Not enough free memory for the \(choice.name), so Built-in was used for this run."
            case .keptFailing: return "The \(choice.name) stopped working, so Built-in was used for the rest of this run."
            }
        }
    }

    /// Failed predictions in one run before the rest of the run uses Built-in.
    static let failuresBeforeFallback = 3

    private let defaults: UserDefaults
    private let detectors: [SubjectDetectorChoice: any SubjectDetecting]
    private let isAvailable: @Sendable (SubjectDetectorChoice) -> Bool
    private let isLoaded: @Sendable (SubjectDetectorChoice) -> Bool
    private let unloadModel: @Sendable (SubjectDetectorChoice) -> Void
    private let availableMemoryMB: @Sendable () -> Double?
    private let speciesLoaded: @Sendable () -> Bool
    private let lock = NSLock()
    private var activePasses = 0
    private var fallback: (choice: SubjectDetectorChoice, why: Fallback)?
    private var noticeShown = false
    private var failures = 0
    private var lastRunNoticeStorage: String?
    private var observers: [NSObjectProtocol] = []
    private var pressureSource: DispatchSourceMemoryPressure?

    /// The app's detectors: the bundled animal model with its adapter (loaded on first use, never at launch).
    convenience init() {
        let animal = CoreMLSubjectDetector(slot: .animalModel, adapter: AnimalModelAdapter())
        let models: [SubjectDetectorChoice: CoreMLSubjectDetector] = [.animalModel: animal]
        // Unloading waits for a prediction in progress (the detector's lock), so it never runs on the caller's
        // thread (a memory warning arrives on the main thread).
        self.init(detectors: models,
                  isAvailable: { models[$0]?.isAvailable ?? false },
                  isLoaded: { models[$0]?.isLoaded ?? false },
                  unload: { choice in DispatchQueue.global(qos: .utility).async { models[choice]?.unload() } })
    }

    init(defaults: UserDefaults = .standard,
         detectors: [SubjectDetectorChoice: any SubjectDetecting],
         isAvailable: @escaping @Sendable (SubjectDetectorChoice) -> Bool,
         isLoaded: @escaping @Sendable (SubjectDetectorChoice) -> Bool = { _ in false },
         unload: @escaping @Sendable (SubjectDetectorChoice) -> Void = { _ in },
         availableMemoryMB: @escaping @Sendable () -> Double? = { AnalysisLoad.availableMemoryMB() },
         speciesLoaded: @escaping @Sendable () -> Bool = { SpeciesIdentifier.shared.isLoaded }) {
        self.defaults = defaults
        self.detectors = detectors
        self.isAvailable = isAvailable
        self.isLoaded = isLoaded
        self.unloadModel = unload
        self.availableMemoryMB = availableMemoryMB
        self.speciesLoaded = speciesLoaded
    }

    // MARK: Availability (cheap; safe on the main thread)

    /// The model choices this build can run (Built-in is always there and not listed).
    var availableModels: Set<SubjectDetectorChoice> {
        Set(SubjectDetectorChoice.allCases.filter { $0 != .builtIn && isAvailable($0) })
    }

    func isChoiceAvailable(_ choice: SubjectDetectorChoice) -> Bool {
        choice == .builtIn || isAvailable(choice)
    }

    /// The detector the setting asks for when this build has it, else Built-in. A run that fell back still keys
    /// its results by this choice; those results are not saved (see `CullAnalysisKey.keeps`), so the model is
    /// tried again for them next time.
    var effectiveChoice: SubjectDetectorChoice {
        SubjectDetectorSetting.effective(stored: SubjectDetectorSetting.stored(defaults), available: availableModels)
    }

    /// Whether the person never chose a detector (the default is in use). Cheap; safe on any thread.
    var choiceIsTheDefault: Bool {
        defaults.string(forKey: SubjectDetectorSetting.key).flatMap(SubjectDetectorChoice.init(rawValue:)) == nil
    }

    /// The cache key for an analysis made now (see `CullAnalysisKey.scoped`).
    func cacheKey(_ key: String) -> String {
        CullAnalysisKey.scoped(key, detector: effectiveChoice)
    }

    // MARK: Memory

    /// Whether loading a model now should wait (Built-in is used instead): little memory left, or the species model
    /// is in memory and there is not comfortably room for both. Unknown memory (Simulator, Mac) counts as room. Pure.
    static func shouldHoldLoad(availableMB: Double?, speciesLoaded: Bool) -> Bool {
        guard let availableMB else { return false }
        if availableMB < AnalysisLoad.lowMemoryMB { return true }
        return speciesLoaded && availableMB < AnalysisLoad.comfortableMemoryMB
    }

    // MARK: Detection

    /// Loads the chosen model now (before a run's first frame), so the first photo does not wait for it. Does what
    /// `modelDetections` would do on a failure: falls back to Built-in for the run. Blocking; off the main thread.
    func warmUp() {
        let stored = SubjectDetectorSetting.stored(defaults)
        guard stored != .builtIn else { return }
        guard isAvailable(stored), let detector = detectors[stored] else {
            fallBack(stored, .notInBuild)
            return
        }
        if lock.withLock({ fallback?.choice == stored }) || isLoaded(stored) { return }
        if Self.shouldHoldLoad(availableMB: availableMemoryMB(), speciesLoaded: speciesLoaded()) {
            fallBack(stored, .shortOfMemory)
            return
        }
        do {
            try detector.prepare()
        } catch {
            fallBack(stored, .couldNotLoad)
        }
    }

    func modelDetections(in image: CGImage) -> ModelDetections? {
        let stored = SubjectDetectorSetting.stored(defaults)
        guard stored != .builtIn else { return nil }
        guard isAvailable(stored), let detector = detectors[stored] else {
            fallBack(stored, .notInBuild)
            return nil
        }
        if lock.withLock({ fallback?.choice == stored }) { return nil }
        if !isLoaded(stored), Self.shouldHoldLoad(availableMB: availableMemoryMB(), speciesLoaded: speciesLoaded()) {
            fallBack(stored, .shortOfMemory)
            return nil
        }
        do {
            let found = try detector.detect(image)
            lock.withLock { failures = 0 }
            return ModelDetections(choice: stored, detections: found)
        } catch SubjectDetectorError.predictionFailed {
            let tooMany = lock.withLock { () -> Bool in
                failures += 1
                return failures >= Self.failuresBeforeFallback
            }
            if tooMany { fallBack(stored, .keptFailing) }
            return nil
        } catch {
            fallBack(stored, .couldNotLoad)
            return nil
        }
    }

    /// The second look's crops: only when the chosen model is in use (no fallback this run) and memory allows, as
    /// for a frame (`shouldHoldLoad`); a failure only skips the closer look (it does not count towards a fallback).
    func modelDetections(in image: CGImage, regions: [NormRect]) -> [[SubjectDetection]]? {
        let stored = SubjectDetectorSetting.stored(defaults)
        guard stored != .builtIn, !regions.isEmpty, isAvailable(stored), let detector = detectors[stored] else { return nil }
        if lock.withLock({ fallback?.choice == stored }) { return nil }
        if Self.shouldHoldLoad(availableMB: availableMemoryMB(), speciesLoaded: speciesLoaded()) { return nil }
        return try? detector.detect(image, regions: regions)
    }

    private func fallBack(_ choice: SubjectDetectorChoice, _ why: Fallback) {
        lock.withLock {
            if fallback == nil { fallback = (choice, why) }
        }
        unloadModel(choice)
    }

    // MARK: Passes

    /// An analysis run starts: a fallback of an earlier run is forgotten (the model is tried again). Pair with
    /// `endPass`.
    func beginPass() {
        lock.withLock {
            if activePasses == 0 {
                fallback = nil
                noticeShown = false
                failures = 0
            }
            activePasses += 1
        }
    }

    /// An analysis run ended. The model stays loaded for the next run (it is on the CPU only and small). Returns the
    /// fallback line to show once for the run, or nil.
    @discardableResult
    func endPass() -> String? {
        lock.withLock { () -> String? in
            activePasses = max(0, activePasses - 1)
            var line: String?
            if let fallback, !noticeShown {
                noticeShown = true
                line = fallback.why.line(for: fallback.choice)
            }
            if activePasses == 0 { lastRunNoticeStorage = fallback.map { $0.why.line(for: $0.choice) } }
            return line
        }
    }

    /// The fallback line of the last finished run, nil when it used the chosen detector (shown in the setting).
    var lastRunNotice: String? { lock.withLock { lastRunNoticeStorage } }

    /// The fallback of the current run, if any (tests and Details).
    var currentFallback: Fallback? { lock.withLock { fallback?.why } }

    func unloadAll() {
        for choice in SubjectDetectorChoice.allCases where choice != .builtIn { unloadModel(choice) }
    }

    /// Unload on memory warnings and on the memory-pressure event only. Not in the background: the model runs on the
    /// CPU there too, and unloading it only meant loading it again for the next (overnight) run.
    func observeSystemEvents() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            self?.unloadAll()
        })
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in self?.unloadAll() }
        source.resume()
        pressureSource = source
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        pressureSource?.cancel()
    }
}
