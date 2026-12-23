import Foundation

// Which matrix answers, pure. The image embedding is computed once; it is then scored against the animal matrix
// and/or the plant matrix. The plant matrix (one row per genus) is consulted ONLY when Apple Vision says the
// photo shows a plant, or when the animal answer is unsure and Vision does not say "animal": plant rows pull
// some animal photos away when they sit in one list (measured), so a photo of an animal never goes to the plants.

enum SpeciesMatrixKind: String, Codable, Sendable {
    case animals, plants
}

/// A prediction and the matrix it came from.
struct SpeciesAnswer: Sendable {
    var prediction: SpeciesPrediction
    var matrix: SpeciesMatrixKind
}

enum SpeciesPlan {
    /// The matrix to try first.
    static func firstPass(kind: SubjectKind?) -> SpeciesMatrixKind {
        kind == .plant ? .plants : .animals
    }

    /// An answer that names less than a family (or nothing) is "unsure".
    static func isUnsure(_ prediction: SpeciesPrediction?) -> Bool {
        guard let rank = prediction?.rank else { return true }
        return rank < .family
    }

    /// Whether the plant matrix is consulted after the animal pass (never for animals; always first for plants).
    static func consultsPlantsAfterAnimals(kind: SubjectKind?, animal: SpeciesPrediction?) -> Bool {
        guard kind != .plant, kind != .animal else { return false }
        return isUnsure(animal)
    }

    /// Chooses the answer. `animal` / `plant` are nil when that matrix was not consulted or not loaded.
    static func choose(kind: SubjectKind?, animal: SpeciesPrediction?, plant: SpeciesPrediction?) -> SpeciesAnswer? {
        if kind == .plant {
            if let plant { return SpeciesAnswer(prediction: plant, matrix: .plants) }
            return animal.map { SpeciesAnswer(prediction: $0, matrix: .animals) }
        }
        if consultsPlantsAfterAnimals(kind: kind, animal: animal), let plant, !isUnsure(plant) {
            return SpeciesAnswer(prediction: plant, matrix: .plants)
        }
        return animal.map { SpeciesAnswer(prediction: $0, matrix: .animals) }
    }

    /// Scores one embedding. A matrix that is not loaded is skipped.
    static func answer(embedding: [Float], kind: SubjectKind?, animals: SpeciesIndex?, plants: SpeciesIndex?,
                       minimumSimilarity: Float = SpeciesConfig.minimumSimilarity) -> SpeciesAnswer? {
        func predict(_ index: SpeciesIndex?) -> SpeciesPrediction? {
            guard let index else { return nil }
            return SpeciesClassifier.predict(embedding: embedding, index: index, minimumSimilarity: minimumSimilarity)
        }
        var animal: SpeciesPrediction?
        var plant: SpeciesPrediction?
        if firstPass(kind: kind) == .plants {
            plant = predict(plants)
            if plant == nil { animal = predict(animals) }
        } else {
            animal = predict(animals)
            if consultsPlantsAfterAnimals(kind: kind, animal: animal) { plant = predict(plants) }
        }
        return choose(kind: kind, animal: animal, plant: plant)
    }
}

// MARK: - What is kept with a frame

extension SpeciesEvidence {
    /// The tag of the model and of what is kept with each result now. "+lineage" since results keep the taxonomy and
    /// the five likeliest species: results saved before that are identified once more.
    static let currentModelTag = SpeciesIdentifier.modelTag + "+lineage"

    /// How clear the result is, for choosing between two frames of one burst (the finer rank and the higher
    /// probability win; nothing identified is lowest).
    var clarity: Double {
        guard let rank, let probability else { return -1 }
        let rankValue: Double
        switch rank {
        case .species: rankValue = 1
        case .genus: rankValue = 0.6
        case .family: rankValue = 0.3
        case .order: rankValue = 0
        default: rankValue = -0.4
        }
        return rankValue * probability
    }

    static func preferred(_ lhs: SpeciesEvidence?, _ rhs: SpeciesEvidence?) -> SpeciesEvidence? {
        switch (lhs, rhs) {
        case let (l?, r?): return r.clarity > l.clarity ? r : l
        case let (l?, nil): return l
        case let (nil, r?): return r
        default: return nil
        }
    }
}

enum SpeciesPass {
    /// How many frames of a burst are identified: one for short bursts, two from three frames up. The rest
    /// of the burst shares the result.
    static func framesPerBurst(frameCount: Int) -> Int { frameCount >= 3 ? 2 : 1 }

    /// A burst is worth identifying when its kind is animal or plant, and no frame of it already holds a result of
    /// this model.
    static func needsIdentifying(kind: SubjectKind?, existing: [SpeciesEvidence?], modelTag: String = SpeciesEvidence.currentModelTag) -> Bool {
        guard kind == .animal || kind == .plant else { return false }
        return !existing.contains { $0?.model == modelTag }
    }

    /// The frames to identify, best score first (see `SpeciesBurst.framesToIdentify`).
    static func frames(scores: [(id: CullContentID, score: Double)]) -> [CullContentID] {
        SpeciesBurst.framesToIdentify(scores: scores.map { ($0.id, $0.score, true) },
                                      perBurst: framesPerBurst(frameCount: scores.count))
    }

    /// The result a burst shows: the clearest result among its frames (current model only).
    static func best(of evidence: [SpeciesEvidence?], modelTag: String = SpeciesEvidence.currentModelTag) -> SpeciesEvidence? {
        evidence.compactMap { $0 }.filter { $0.model == modelTag }.reduce(nil as SpeciesEvidence?) { SpeciesEvidence.preferred($0, $1) }
    }
}

/// The two settings. Identification is on by default when the model is in the build and the device has enough
/// memory (`isOnByDefault`); the person's own choice in Settings (or the Wildlife Log's Identify Species button)
/// always wins. The experimental burst helpers stay off unless turned on.
enum SpeciesSettings {
    static let enabledKey = "speciesIdentifyEnabled"
    static let experimentalKey = SpeciesCullSettings.enabledKey

    /// Devices with at least this much memory have identification on until the person turns it off. 5 GiB splits
    /// the phones sold with 4 GB from those with 6 GB or more, like `AnalysisLoad.deviceLimited` (which already
    /// runs fewer photos at once up to about 4.5 GiB). The model is 305 MB on disk and runs one photo at a time, but
    /// its working memory on a phone is NOT measured; on a 4 GB device it would sit on top of the photo analysis,
    /// which already had out-of-memory crashes there, so those devices ask first.
    static let defaultOnMemoryBytes: UInt64 = 5 * 1_073_741_824

    /// Whether the model files are in this build (looked up once).
    static let modelInBuild: Bool = SpeciesIdentifier.shared.isAvailable

    /// The person's own choice, nil when they never made one.
    static func explicitChoice(defaults: UserDefaults = .standard) -> Bool? {
        defaults.object(forKey: enabledKey) as? Bool
    }

    /// On by default: model in the build and enough memory.
    static func isOnByDefault(physicalMemory: UInt64, modelAvailable: Bool) -> Bool {
        modelAvailable && physicalMemory >= defaultOnMemoryBytes
    }

    static func isEnabled(defaults: UserDefaults = .standard,
                          physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory,
                          modelAvailable: Bool = modelInBuild) -> Bool {
        explicitChoice(defaults: defaults) ?? isOnByDefault(physicalMemory: physicalMemory, modelAvailable: modelAvailable)
    }

    /// The person's choice (Settings switch, Identify Species button).
    static func setEnabled(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: enabledKey)
    }

    static func experimentalBurstHelpers(defaults: UserDefaults = .standard) -> Bool {
        SpeciesCullSettings.isEnabled(defaults: defaults)
    }

    static let modelMissingLine = "Species model is not in this build."
    static let footnote = "Species are estimated on this device and can be wrong."
    static let experimentalFooter = "Experimental. May change which photos are suggested."
}

/// When the species pass may start and go on (pure). The model is large, so it never runs next to other heavy work
/// it does not belong to, and it stops at the first sign that memory is short.
enum SpeciesRunGate {
    enum Hold: Equatable, Sendable {
        case none
        /// Another Cull analysis is running (the Wildlife Log waits for it).
        case otherAnalysis
        /// An import is running.
        case importRunning
        /// iOS warned that memory is short; the model was let go.
        case memory

        /// What the Wildlife Log says while it waits; nil when nothing holds it.
        var line: String? {
            switch self {
            case .none: return nil
            case .otherAnalysis: return "Species are identified when the analysis in Cull is done."
            case .importRunning: return "Species are identified when the import is done."
            case .memory: return "Species identification paused because memory was low. Tap Identify Species to try again."
            }
        }
    }

    /// How long after a memory warning the pass does not start again by itself.
    static let memoryQuietSeconds: TimeInterval = AnalysisMemoryPressure.quietSeconds

    /// Whether the pass may start now.
    static func hold(otherAnalysisRunning: Bool, importRunning: Bool, secondsSinceMemoryWarning: TimeInterval?) -> Hold {
        if let seconds = secondsSinceMemoryWarning, seconds < memoryQuietSeconds { return .memory }
        if importRunning { return .importRunning }
        if otherAnalysisRunning { return .otherAnalysis }
        return .none
    }

    /// Whether the pass may go on with its next photo: no memory warning since it started `runningFor` seconds ago.
    static func mayContinue(runningFor: TimeInterval, secondsSinceMemoryWarning: TimeInterval?) -> Bool {
        guard let seconds = secondsSinceMemoryWarning else { return true }
        return seconds > runningFor
    }

    /// Activity kinds that count as an import.
    static let importKinds: Set<ActivityKind> = [.cardImport, .addingToPhotos, .wifiDownload, .cullImport]
}
