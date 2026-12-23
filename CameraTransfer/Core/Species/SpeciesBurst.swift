import Foundation

// Burst-level helpers that use the species embedding and result (UNCOMPILED prototype). Pure functions
// of numbers; nothing here is read by the current cull ranker or grouper. Every behaviour change is behind
// `SpeciesCullSettings`, which is OFF by default, and none of the thresholds is calibrated: see the
// "measure first" list in docs/SPECIES-ID.md.

/// What one frame contributes. The embedding is the unit-length image embedding of the frame (or of its
/// subject crop); the prediction is that frame's own result, or nil when the frame was not identified.
struct SpeciesFrameEvidence: Sendable {
    var id: CullContentID
    /// The frame's score from the existing ranker (used only to order frames, never changed here).
    var score: Double
    var embedding: [Float]?
    var prediction: SpeciesPrediction?
}

/// Cached with the frame's analysis later (an optional field, so old cached results stay valid and
/// `FrameAnalysis.currentVersion` does not change). The embedding is quantised like the existing feature print.
struct SpeciesEvidence: Codable, Hashable, Sendable {
    var embedding: Data
    var rank: SpeciesRank?
    var name: String?
    var probability: Double?
    var speciesProbability: Double?
    /// Which bundled label list and model produced it; a different one invalidates the result.
    var model: String
    /// The words a screen shows (`SpeciesWording.text`), kept so no screen needs the model: "Probably a ...".
    var text: String? = nil
    /// Which matrix answered.
    var matrix: SpeciesMatrixKind? = nil
    /// The seven rank names of the answer's group (kingdom ... species), for the general kind; nil in results saved
    /// before it was kept.
    var lineage: [String]? = nil
    /// The English common name when the answer is a species ("" when the list has none).
    var common: String? = nil
    /// The five most likely species (name, common name, probability), for "pick the right one".
    var candidates: [Candidate]? = nil
    /// A plain word for the answer's group ("gull"), see `SpeciesPrediction.groupNoun`.
    var groupNoun: String? = nil

    struct Candidate: Codable, Hashable, Sendable {
        var name: String
        var common: String
        var probability: Double
    }

    /// Int8 per element, as the existing feature print is stored (the vector is unit length).
    static func quantise(_ embedding: [Float]) -> Data {
        Data(embedding.map { UInt8(bitPattern: Int8(max(-127, min(127, (($0.isFinite ? $0 : 0) * 127).rounded())))) })
    }

    static func make(embedding: [Float], answer: SpeciesAnswer, modelTag: String) -> SpeciesEvidence {
        let prediction = answer.prediction
        return SpeciesEvidence(embedding: quantise(embedding), rank: prediction.rank, name: prediction.best?.name,
                               probability: prediction.best?.probability, speciesProbability: prediction.speciesProbability,
                               model: modelTag, text: SpeciesWording.text(prediction), matrix: answer.matrix,
                               lineage: prediction.lineage.isEmpty ? nil : prediction.lineage,
                               common: prediction.rank == .species ? prediction.best?.common : nil,
                               candidates: prediction.speciesTop.isEmpty ? nil
                                   : prediction.speciesTop.map { Candidate(name: $0.name, common: $0.common, probability: $0.probability) },
                               groupNoun: prediction.groupNoun)
    }
}

/// The switch. Off unless the person turns it on; the default must stay off until the numbers are measured.
enum SpeciesCullSettings {
    static let enabledKey = "speciesCullFactorEnabled"
    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? false
    }
}

struct SpeciesBurstConfig: Sendable {
    /// Cosine distance below which two frames are "the same moment" (near duplicates). First guess.
    var sameMomentDistance = 0.04
    /// Cosine distance above which two frames in one time burst are probably different subjects. First guess.
    var differentSubjectDistance = 0.35
    /// Cosine distance that makes two frames of one subject count as different poses. First guess.
    var poseDistance = 0.10
    /// A distinct-pose keeper must score at least this far from the best frame (existing score units; halving
    /// the sharpness costs 0.5 there).
    var keeperScoreTolerance = 0.25
    /// Largest score change the species factor may make (the existing aesthetics term is 0.04, the focus-shift
    /// penalty 0.06).
    var maxFactor = 0.05
}

enum SpeciesBurst {
    /// Whether two frames show the same subject. Two confident results at the same rank with different
    /// names are different subjects; otherwise the embedding distance decides. Unknown when there is
    /// nothing to compare.
    static func sameSubject(_ a: SpeciesFrameEvidence, _ b: SpeciesFrameEvidence,
                            config: SpeciesBurstConfig = SpeciesBurstConfig()) -> Bool? {
        if let pa = a.prediction, let pb = b.prediction,
           let ra = pa.rank, let rb = pb.rank, ra >= .genus, rb >= .genus,
           let na = pa.best, let nb = pb.best, na.probability >= 0.7, nb.probability >= 0.7 {
            if ra == rb, na.name != nb.name { return false }
        }
        guard let ea = a.embedding, let eb = b.embedding, let d = SpeciesMath.cosineDistance(ea, eb) else { return nil }
        return d <= config.differentSubjectDistance
    }

    /// Splits time-ordered frames into runs of one subject: a frame starts a new run when it is a different
    /// subject from the run's first frame. Frames with unknown evidence stay in the current run. Returns indices.
    static func splitBySubject(_ frames: [SpeciesFrameEvidence], config: SpeciesBurstConfig = SpeciesBurstConfig()) -> [[Int]] {
        var runs: [[Int]] = []
        var anchor: Int?
        for index in frames.indices {
            guard let first = anchor else {
                anchor = index
                runs.append([index])
                continue
            }
            if sameSubject(frames[first], frames[index], config: config) == false {
                anchor = index
                runs.append([index])
            } else {
                runs[runs.count - 1].append(index)
            }
        }
        return runs
    }

    /// Leader clustering by embedding distance, best score first: each frame joins the first cluster whose
    /// leader is within `distance`, else it starts one. Frames without an embedding each stay alone. Clusters
    /// are returned best leader first; each cluster lists indices, leader first.
    static func poseClusters(_ frames: [SpeciesFrameEvidence], distance: Double) -> [[Int]] {
        let order = frames.indices.sorted { frames[$0].score != frames[$1].score ? frames[$0].score > frames[$1].score : frames[$0].id < frames[$1].id }
        var clusters: [[Int]] = []
        for index in order {
            var placed = false
            if let embedding = frames[index].embedding {
                for c in clusters.indices {
                    if let leader = frames[clusters[c][0]].embedding,
                       let d = SpeciesMath.cosineDistance(embedding, leader), d <= distance {
                        clusters[c].append(index)
                        placed = true
                        break
                    }
                }
            }
            if !placed { clusters.append([index]) }
        }
        return clusters
    }

    /// Suggested keepers for variety: the best frame, then the best frame of each other pose cluster whose
    /// score is within tolerance of the best, up to `limit`. Ids, best first. Only suggestions; the person decides.
    static func distinctKeepers(_ frames: [SpeciesFrameEvidence], limit: Int,
                                config: SpeciesBurstConfig = SpeciesBurstConfig()) -> [CullContentID] {
        guard limit > 0, let bestScore = frames.map(\.score).max() else { return [] }
        var keepers: [CullContentID] = []
        for cluster in poseClusters(frames, distance: config.poseDistance) {
            let leader = frames[cluster[0]]
            if keepers.isEmpty || leader.score >= bestScore - config.keeperScoreTolerance {
                keepers.append(leader.id)
            }
            if keepers.count == limit { break }
        }
        return keepers
    }

    /// How clear the identification of one frame is, -1 ... 1: finer rank and higher probability are better;
    /// an identified-nothing frame is the lowest. Nil when the frame was not identified at all.
    static func clarity(_ prediction: SpeciesPrediction?) -> Double? {
        guard let prediction else { return nil }
        guard let rank = prediction.rank, let p = prediction.best?.probability else { return -1 }
        let rankValue: Double
        switch rank {
        case .species: rankValue = 1
        case .genus: rankValue = 0.6
        case .family: rankValue = 0.3
        case .order: rankValue = 0
        default: rankValue = -0.4
        }
        return rankValue * p
    }

    /// Score change per frame from identification clarity, RELATIVE to the burst: the median frame gets 0.
    /// One factor among others, small (`maxFactor`). Empty (no change) when fewer than two frames have a
    /// result, when the setting is off, or when the frames show different subjects (a split is needed
    /// first). A burst where every frame is only identified to family (a rare species, a juvenile) gets 0
    /// everywhere because nothing differs.
    static func speciesConfidenceFactors(_ frames: [SpeciesFrameEvidence], enabled: Bool,
                                         config: SpeciesBurstConfig = SpeciesBurstConfig()) -> [CullContentID: Double] {
        guard enabled else { return [:] }
        let values = frames.compactMap { frame in clarity(frame.prediction).map { (frame.id, $0) } }
        guard values.count >= 2 else { return [:] }
        if splitBySubject(frames, config: config).count > 1 { return [:] }
        let sorted = values.map(\.1).sorted()
        let median = sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        var result: [CullContentID: Double] = [:]
        for (id, value) in values {
            let relative = max(-1, min(1, value - median))
            result[id] = relative * config.maxFactor
        }
        return result
    }

    /// Which frames of a burst get the (slow) embedding: the best `perBurst` by existing score among those
    /// with an animal or plant subject, never more than `perBurst`; the rest reuse the burst's result.
    static func framesToIdentify(scores: [(id: CullContentID, score: Double, isAnimalOrPlant: Bool)], perBurst: Int) -> [CullContentID] {
        scores.filter(\.isAnimalOrPlant)
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
            .prefix(max(0, perBurst)).map(\.id)
    }

    /// Pixel rectangle (top-left origin) for the subject crop: the subject box grown by `padding`, made
    /// square-ish is left to the model's centre crop. Clamped to the image.
    static func cropRect(subject: NormRect, imageWidth: Int, imageHeight: Int, padding: Double = 0.15) -> CGRect {
        let box = subject.padded(by: padding)
        let x = box.x * Double(imageWidth), y = box.y * Double(imageHeight)
        let w = box.width * Double(imageWidth), h = box.height * Double(imageHeight)
        return CGRect(x: x.rounded(.down), y: y.rounded(.down), width: max(1, w.rounded(.up)), height: max(1, h.rounded(.up)))
            .intersection(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
    }
}
