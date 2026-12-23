import Foundation

// A stored species result as evidence for what a burst shows. Apple Vision's classifier decides "animal" from a
// keyword list, often with low confidence (a heron among reeds); below `headLogicMinConfidence` the animal rules
// (head and eye sharpness, moving subject) do not run. When identification is on and the species model named an
// animal at order or finer (which also means the photo cleared the model's similarity floor), that is stronger
// evidence than the keyword list, so the burst is treated as a confident animal. A plant-list answer at family or
// finer on an animal burst found only by keywords makes it a plant. Nothing else changes: people stay people, a
// cat / dog detection stays, the person's own "Treat as" always wins (it never reaches this rule), and with
// identification off or no result the burst's kind is exactly what Vision said. Pure and unit-tested; reads only
// results already stored with the frames.

enum SpeciesKindRule {
    struct Config: Sendable {
        /// An animal answer must name at least this rank (an order: "a member of the order Pelecaniformes").
        var minimumAnimalRank = AnimalGate.minimumSpeciesRank
        /// A plant answer must name at least this rank before it overrules Vision's "animal".
        var minimumPlantRank = SpeciesRank.family
        /// The confidence given to an animal burst the species model confirmed (above `headLogicMinConfidence`).
        var confirmedConfidence = 0.8
    }

    /// The burst's kind with the species result applied. `detected` is Vision's burst kind (no "Treat as" choice),
    /// `frames` the burst's analyses (for the person guard), `species` the burst's best stored result, or nil when
    /// identification is off, the model is absent or nothing was identified.
    static func apply(detected: SubjectKindEvidence?, frames: [FrameAnalysis], species: SpeciesEvidence?,
                      config: Config = Config()) -> SubjectKindEvidence? {
        guard let detected, let species, let rank = species.rank, species.model == SpeciesEvidence.currentModelTag,
              detected.source != .you else { return detected }
        switch detected.kind {
        case .animal:
            // A person (or part of one) is never made more of an animal, nor turned into a plant.
            guard AnimalGate.allowsSpeciesPass(kind: .animal, frames: frames) else { return detected }
            if species.matrix == .plants {
                guard rank >= config.minimumPlantRank, detected.source != .animalDetector else { return detected }
                var plant = SubjectKindEvidence(kind: .plant, confidence: detected.confidence, source: detected.source,
                                                labels: detected.labels)
                plant.noun = SubjectKindClassifier.plantNoun(detected.labels)
                return plant
            }
            guard species.matrix == .animals, rank >= config.minimumAnimalRank, detected.confidence < config.confirmedConfidence else { return detected }
            var confirmed = detected
            confirmed.confidence = config.confirmedConfidence
            return confirmed
        case .person, .plant, .landscape, .architecture, .object, .unknown:
            // The species pass only runs on animal and plant bursts; a plant stays a plant (its first matrix is
            // the plant list), and nothing else is turned into an animal from a result it should not have.
            return detected
        }
    }
}
