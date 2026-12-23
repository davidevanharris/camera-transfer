import Foundation
import Accelerate

// Species identification, pure part (UNCOMPILED prototype, not wired into any screen).
//
// The image encoder (BioCLIP 2, a bundled Core ML model, see SpeciesIdentifier.swift) gives a unit-length
// embedding. A bundled matrix holds one unit-length text embedding per taxon, computed offline (the app
// never runs a text encoder). Scores are softmax(logitScale * dot) over the list, as in the model's
// own zero-shot recipe. Rank fallback: probabilities of species that share a genus / family / order /
// class are summed (the same way the model authors' Python package reports higher ranks).
// Everything here is a pure function of numbers, tested with synthetic embeddings. Nothing is a network
// call; the label files are bundled.

/// Linnaean ranks in the order of the label file's columns.
enum SpeciesRank: Int, CaseIterable, Comparable, Codable, Sendable {
    case kingdom, phylum, taxClass, order, family, genus, species

    static func < (lhs: SpeciesRank, rhs: SpeciesRank) -> Bool { lhs.rawValue < rhs.rawValue }

    var noun: String {
        switch self {
        case .kingdom: return "kingdom"
        case .phylum: return "phylum"
        case .taxClass: return "class"
        case .order: return "order"
        case .family: return "family"
        case .genus: return "genus"
        case .species: return "species"
        }
    }
}

/// One row of the label list: seven rank names (a genus-level row has an empty species) and an English
/// common name, possibly empty.
struct SpeciesLabel: Hashable, Sendable {
    var ranks: [String]
    var common: String

    /// The name up to and including `rank` ("Aves Accipitriformes ..." joined with a space; used as a group key).
    func key(upTo rank: SpeciesRank) -> String {
        ranks.prefix(rank.rawValue + 1).joined(separator: "|")
    }

    /// The name at `rank` alone (the species name is the full binomial in the source).
    func name(at rank: SpeciesRank) -> String {
        rank.rawValue < ranks.count ? ranks[rank.rawValue] : ""
    }

    /// Parses one line of the tab-separated label file: 7 ranks then the common name.
    static func parse(line: Substring) -> SpeciesLabel? {
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 7 else { return nil }
        return SpeciesLabel(ranks: Array(parts[0..<7]), common: parts.count > 7 ? parts[7] : "")
    }
}

/// Rows of one rank's groups: `ids[row]` in 0..<count.
struct SpeciesGroups: Sendable {
    var ids: [Int32]
    var count: Int
}

/// The label list and its embedding matrix (row-major, `count` x `dim`, rows unit length).
struct SpeciesIndex: Sendable {
    var labels: [SpeciesLabel]
    /// Float rows (tests, small lists). Empty when `quantized` is used.
    var matrix: [Float]
    var dim: Int
    var logitScale: Float
    /// The shipped form: `count * dim` int8 values (row-major) at the start of this data; value = int8 * rowScales[row].
    var quantized: Data? = nil
    var rowScales: [Float] = []
    /// The finest rank this list can name: .species for the animal list, .genus for the plant genus centroids
    /// (a genus row has no species name, so a "species" answer from it would just be the genus again).
    var finestRank: SpeciesRank = .species

    /// Per rank (kingdom ... genus): an integer group id per row, so higher ranks are summed without string keys.
    var groups: [SpeciesRank: SpeciesGroups] = [:]

    var count: Int { labels.count }

    /// Builds `groups` once (at load).
    mutating func buildGroups() {
        for rank in SpeciesRank.allCases where rank < .species { groups[rank] = Self.makeGroups(labels, rank: rank) }
    }

    static func makeGroups(_ labels: [SpeciesLabel], rank: SpeciesRank) -> SpeciesGroups {
        var map: [String: Int32] = [:]
        var ids = [Int32](repeating: 0, count: labels.count)
        for (i, label) in labels.enumerated() {
            let key = label.key(upTo: rank)
            if let id = map[key] {
                ids[i] = id
            } else {
                let id = Int32(map.count)
                map[key] = id
                ids[i] = id
            }
        }
        return SpeciesGroups(ids: ids, count: map.count)
    }

    var isConsistent: Bool {
        guard dim > 0, !labels.isEmpty, logitScale > 0 else { return false }
        if let quantized { return quantized.count >= labels.count * dim && rowScales.count == labels.count }
        return matrix.count == labels.count * dim
    }
}

enum SpeciesMath {
    /// IEEE half precision to Float (the matrix file is float16; Float16 itself is not available on every
    /// simulator architecture, so the bits are converted by hand).
    static func halfToFloat(_ bits: UInt16) -> Float {
        let sign: UInt32 = UInt32(bits & 0x8000) << 16
        let exponent = UInt32((bits >> 10) & 0x1F)
        let fraction = UInt32(bits & 0x03FF)
        var result: UInt32
        if exponent == 0 {
            if fraction == 0 {
                result = sign
            } else {
                // Subnormal half: normalise.
                var e: UInt32 = 127 - 15 + 1
                var f = fraction
                while f & 0x0400 == 0 {
                    f <<= 1
                    e -= 1
                }
                f &= 0x03FF
                result = sign | (e << 23) | (f << 13)
            }
        } else if exponent == 0x1F {
            result = sign | 0x7F80_0000 | (fraction << 13)
        } else {
            result = sign | ((exponent + 127 - 15) << 23) | (fraction << 13)
        }
        return Float(bitPattern: result)
    }

    /// Little-endian float16 bytes to Float values.
    static func floats(fromHalfData data: Data) -> [Float] {
        let count = data.count / 2
        var out = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            for index in 0..<count {
                let low = UInt16(raw[2 * index])
                let high = UInt16(raw[2 * index + 1])
                out[index] = halfToFloat(low | (high << 8))
            }
        }
        return out
    }

    static func normalised(_ values: [Float]) -> [Float]? {
        var sum: Float = 0
        vDSP_svesq(values, 1, &sum, vDSP_Length(values.count))
        let norm = sum.squareRoot()
        guard norm.isFinite, norm > 0 else { return nil }
        return values.map { $0 / norm }
    }

    static func dot(_ lhs: [Float], _ rhs: [Float]) -> Float {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 0 }
        var result: Float = 0
        vDSP_dotpr(lhs, 1, rhs, 1, &result, vDSP_Length(lhs.count))
        return result
    }

    /// Cosine distance of two vectors (1 - cosine similarity), 0 identical ... 2 opposite. Nil for empty,
    /// different-length or zero vectors.
    static func cosineDistance(_ lhs: [Float], _ rhs: [Float]) -> Double? {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return nil }
        var ab: Float = 0, aa: Float = 0, bb: Float = 0
        vDSP_dotpr(lhs, 1, rhs, 1, &ab, vDSP_Length(lhs.count))
        vDSP_svesq(lhs, 1, &aa, vDSP_Length(lhs.count))
        vDSP_svesq(rhs, 1, &bb, vDSP_Length(lhs.count))
        guard aa > 0, bb > 0 else { return nil }
        return Double(1 - ab / (aa.squareRoot() * bb.squareRoot()))
    }

    /// Cosine similarity of `embedding` (unit length) to every row. Float rows or int8 rows with one scale per row
    /// (converted a block at a time, so the Float copy stays small). Nil when the index is inconsistent or the
    /// sizes differ.
    static func similarities(embedding: [Float], index: SpeciesIndex) -> [Float]? {
        guard index.isConsistent, embedding.count == index.dim else { return nil }
        let rows = index.count
        let dim = index.dim
        var result = [Float](repeating: 0, count: rows)
        guard let quantized = index.quantized else {
            // y = A x, A is count x dim, row-major.
            cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(rows), Int32(dim), 1,
                        index.matrix, Int32(dim), embedding, 1, 0, &result, 1)
            return result
        }
        let block = 1024
        var buffer = [Float](repeating: 0, count: min(block, rows) * dim)
        quantized.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let values = raw.bindMemory(to: Int8.self)
            guard let base = values.baseAddress else { return }
            var start = 0
            while start < rows {
                let n = min(block, rows - start)
                vDSP_vflt8(base + start * dim, 1, &buffer, 1, vDSP_Length(n * dim))
                result.withUnsafeMutableBufferPointer { out in
                    cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(n), Int32(dim), 1,
                                buffer, Int32(dim), embedding, 1, 0, out.baseAddress! + start, 1)
                }
                start += n
            }
        }
        for i in 0..<rows { result[i] *= index.rowScales[i] }
        return result
    }

    /// Softmax probabilities over every row: exp(logitScale * (row . embedding)) normalised.
    /// `embedding` must be unit length. Returns nil when the index is inconsistent or the sizes differ.
    static func probabilities(embedding: [Float], index: SpeciesIndex) -> [Float]? {
        guard let sims = similarities(embedding: embedding, index: index) else { return nil }
        return softmax(sims, scale: index.logitScale)
    }

    static func softmax(_ similarities: [Float], scale: Float) -> [Float]? {
        var logits = similarities
        var best = -Float.infinity
        for (i, value) in logits.enumerated() {
            let scaled = value * scale
            logits[i] = scaled
            if scaled > best { best = scaled }
        }
        var total: Float = 0
        for i in logits.indices {
            let e = expf(logits[i] - best)
            logits[i] = e
            total += e
        }
        guard total > 0, total.isFinite else { return nil }
        for i in logits.indices { logits[i] /= total }
        return logits
    }
}

/// How sure the result is, in words the screen may show. Never "is".
enum SpeciesCertainty: Int, Comparable, Codable, Sendable {
    case unclear, possibly, probably
    static func < (lhs: SpeciesCertainty, rhs: SpeciesCertainty) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct SpeciesCandidate: Hashable, Sendable {
    /// Latin name at the answer's rank (the binomial for species, the single word otherwise).
    var name: String
    /// English common name, species rank only, may be empty.
    var common: String
    var probability: Double
}

/// The answer for one image: the finest rank at which the model is sure enough, with the runners-up at that rank.
struct SpeciesPrediction: Hashable, Sendable {
    /// nil when even the class is not clear.
    var rank: SpeciesRank?
    var top: [SpeciesCandidate]
    /// Kingdom of the best species row (animal / plant wording).
    var kingdom: String
    /// Class of the best species row (bird, mammal wording).
    var taxClass: String
    /// Best species-rank probability, whatever rank was reported (for the quality factor).
    var speciesProbability: Double
    /// Highest cosine similarity to any row (guards against animals outside the list).
    var bestSimilarity: Float
    /// The seven rank names of the most likely row (kingdom ... species), for the general kind (bird, mammal ...).
    var lineage: [String] = []
    /// The five most likely species rows, whatever rank was reported (for "pick the right one"); empty for a
    /// genus-only list.
    var speciesTop: [SpeciesCandidate] = []
    /// A plain English word for the reported group ("gull" for the genus Larus) when most of its likely species
    /// share it; nil when they do not, or for a species answer.
    var groupNoun: String? = nil

    var best: SpeciesCandidate? { top.first }
    var certainty: SpeciesCertainty {
        guard rank != nil, let p = best?.probability else { return .unclear }
        return p >= SpeciesConfig.probablyAt ? .probably : .possibly
    }
}

/// First guesses. NONE of these numbers is calibrated; they must be tuned on the owner's own confirmed
/// photos (Wildlife Log confirmations are the ground truth) before wording is shown to anyone.
enum SpeciesConfig {
    /// Minimum summed probability to report each rank, finest first.
    static let minimum: [(SpeciesRank, Double)] = [
        (.species, 0.60), (.genus, 0.60), (.family, 0.55), (.order, 0.50), (.taxClass, 0.50)
    ]
    /// From this probability the wording says "Probably", below it "Possibly".
    static let probablyAt = 0.80
    /// Below this best cosine similarity the photo is treated as "not in the list" (0 = off).
    /// PROVISIONAL: 0.66 comes from a 37-photo sanity check (CI run, fp32 and fp16 labels), not from a benchmark;
    /// it must be re-measured on the owner's own confirmed photos with the int8 model before it is trusted.
    static let minimumSimilarity: Float = 0.66
}

enum SpeciesClassifier {
    /// Top-k at `rank`, summing the probabilities of species that share the name up to that rank.
    static func ranked(_ probabilities: [Float], index: SpeciesIndex, rank: SpeciesRank, k: Int)
        -> [(row: Int, probability: Double, name: String, common: String)] {
        guard probabilities.count == index.count, k > 0 else { return [] }
        if rank == .species {
            return topIndices(probabilities.map(Double.init), k: k).map { i in
                let label = index.labels[i]
                return (i, Double(probabilities[i]), label.name(at: .species).isEmpty ? label.name(at: .genus) : label.name(at: .species), label.common)
            }
        }
        // One integer group per row and rank, built once at load (`SpeciesIndex.buildGroups`): no string keys here.
        let groups = index.groups[rank] ?? SpeciesIndex.makeGroups(index.labels, rank: rank)
        var sums = [Double](repeating: 0, count: groups.count)
        var rows = [Int](repeating: -1, count: groups.count)
        for (i, p) in probabilities.enumerated() {
            let g = Int(groups.ids[i])
            sums[g] += Double(p)
            // The group's likeliest row stands for it (any row of a group has the same names up to the rank).
            if rows[g] < 0 || probabilities[rows[g]] < p { rows[g] = i }
        }
        let ordered = topIndices(sums, k: k)
        return ordered.map { g in (rows[g], sums[g], index.labels[rows[g]].name(at: rank), "") }
    }

    /// The `k` largest values' indices, largest first (ties: the lower index), without sorting everything.
    static func topIndices(_ values: [Double], k: Int) -> [Int] {
        guard k > 0 else { return [] }
        var top: [Int] = []
        for i in values.indices {
            if top.count == k {
                let last = top[k - 1]
                if values[i] < values[last] || values[i] == values[last] { continue }
            }
            var at = top.count
            while at > 0, values[top[at - 1]] < values[i] { at -= 1 }
            top.insert(i, at: at)
            if top.count > k { top.removeLast() }
        }
        return top
    }

    /// The finest rank whose best candidate clears its minimum; nothing is reported below the class.
    static func predict(embedding: [Float], index: SpeciesIndex, k: Int = 5,
                        minimum: [(SpeciesRank, Double)] = SpeciesConfig.minimum,
                        minimumSimilarity: Float = SpeciesConfig.minimumSimilarity) -> SpeciesPrediction? {
        guard let similarities = SpeciesMath.similarities(embedding: embedding, index: index),
              let probabilities = SpeciesMath.softmax(similarities, scale: index.logitScale) else { return nil }
        var bestRow = 0
        // The most likely row decides kingdom / class wording.
        for (i, p) in probabilities.enumerated() where p > probabilities[bestRow] { bestRow = i }
        let bestSimilarity = similarities[bestRow]
        let label = index.labels[bestRow]
        let speciesP = Double(probabilities[bestRow])
        var result = SpeciesPrediction(rank: nil, top: [], kingdom: label.name(at: .kingdom),
                                       taxClass: label.name(at: .taxClass), speciesProbability: speciesP,
                                       bestSimilarity: bestSimilarity, lineage: label.ranks)
        if minimumSimilarity > 0, bestSimilarity < minimumSimilarity { return result }
        if index.finestRank == .species {
            result.speciesTop = ranked(probabilities, index: index, rank: .species, k: k)
                .map { SpeciesCandidate(name: $0.name, common: $0.common, probability: $0.probability) }
        }
        for (rank, floor) in minimum where rank <= index.finestRank {
            let candidates = ranked(probabilities, index: index, rank: rank, k: k)
            guard let first = candidates.first, first.probability >= floor, !first.name.isEmpty else { continue }
            result.rank = rank
            result.top = candidates.map { SpeciesCandidate(name: $0.name, common: $0.common, probability: $0.probability) }
            // The wording's noun (bird, mammal) and the general kind follow the reported group, not a single row.
            let groupLabel = index.labels[first.row]
            result.lineage = groupLabel.ranks
            result.kingdom = groupLabel.name(at: .kingdom)
            result.taxClass = groupLabel.name(at: .taxClass)
            if rank < .species, rank >= .order {
                result.groupNoun = groupNoun(probabilities, index: index, rank: rank, row: first.row)
            }
            return result
        }
        return result
    }

    /// Share of a group that must carry one shared last word of the common name before that word names the group
    /// ("gull" for Larus): this share of its species rows AND of its probability. Counting rows matters: measured on
    /// Open Images photos, a probability share alone named a group after its one likeliest species ("kestrel" for
    /// every Falco, "fox" for the fruit bats). First guess; a wrong word is worse than none.
    static let groupNounShare = 0.6

    /// The last word of the common names inside the group `key` when it carries at least `share` of the group's
    /// rows and of its probability (rows without a common name count against it). Nil otherwise.
    static func groupNoun(_ probabilities: [Float], index: SpeciesIndex, rank: SpeciesRank, key: String,
                          share: Double = groupNounShare) -> String? {
        guard let row = index.labels.firstIndex(where: { $0.key(upTo: rank) == key }) else { return nil }
        return groupNoun(probabilities, index: index, rank: rank, row: row, share: share)
    }

    /// The same for the group of `row`.
    static func groupNoun(_ probabilities: [Float], index: SpeciesIndex, rank: SpeciesRank, row: Int,
                          share: Double = groupNounShare) -> String? {
        guard probabilities.count == index.count, index.labels.indices.contains(row) else { return nil }
        let groups = index.groups[rank] ?? SpeciesIndex.makeGroups(index.labels, rank: rank)
        let group = groups.ids[row]
        var total = 0.0
        var rows = 0
        var words: [String: (p: Double, rows: Int)] = [:]
        for (i, p) in probabilities.enumerated() where groups.ids[i] == group {
            total += Double(p)
            rows += 1
            guard let word = lastWord(index.labels[i].common) else { continue }
            words[word, default: (0, 0)].p += Double(p)
            words[word, default: (0, 0)].rows += 1
        }
        guard total > 0, rows > 0,
              let best = words.max(by: { $0.value.rows != $1.value.rows ? $0.value.rows < $1.value.rows : $0.key > $1.key }),
              Double(best.value.rows) / Double(rows) >= share, best.value.p / total >= share else { return nil }
        return best.key
    }

    /// Last words that often name a different animal ("prairie dog", "flying fox", "sea lion"): never used alone.
    static let ambiguousHeads: Set<String> = ["dog", "fox", "lion", "hog", "pig", "cow", "horse"]

    /// "gull" from "Ring-billed Gull"; nil for an empty name, a word shorter than three letters or an ambiguous one.
    static func lastWord(_ common: String) -> String? {
        let words = common.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" })
        guard let last = words.last, last.count >= 3, !ambiguousHeads.contains(String(last)) else { return nil }
        return String(last)
    }
}

/// Words for a prediction. Estimates, never certainty; no location is involved.
enum SpeciesWording {
    static let footnote = "Estimated from the photo on this device. It can be wrong; confirm or change it."

    /// "Probably a keel-billed toucan (Ramphastos sulfuratus)"; when the species is unsure, the finest group that is
    /// clear, in plain words where the names allow: "Probably a kind of gull (genus Larus)", "Possibly a bird of the
    /// family Ramphastidae", "Possibly a bird"; "Species unclear" only when not even the class is clear.
    static func text(_ prediction: SpeciesPrediction) -> String {
        guard let rank = prediction.rank, let best = prediction.best else { return "Species unclear" }
        let lead = prediction.certainty == .probably ? "Probably" : "Possibly"
        switch rank {
        case .species:
            if best.common.isEmpty { return "\(lead) \(best.name)" }
            return "\(lead) \(article(for: best.common)) \(best.common) (\(best.name))"
        case .genus, .family, .order:
            if let word = prediction.groupNoun { return "\(lead) a kind of \(word) (\(rank.noun) \(best.name))" }
            return "\(lead) \(nounPhrase(prediction)) of the \(rank.noun) \(best.name)"
        default:
            let word = noun(kingdom: prediction.kingdom, taxClass: prediction.taxClass)
            if word == "animal" || word == "organism" { return "\(lead) a member of the \(rank.noun) \(best.name)" }
            return "\(lead) \(article(for: word)) \(word)"
        }
    }

    /// "bird", "mammal", ... "plant" for the kingdom Plantae; otherwise "animal" / "organism".
    static func noun(kingdom: String, taxClass: String) -> String {
        switch taxClass {
        case "Aves": return "bird"
        case "Mammalia": return "mammal"
        case "Reptilia", "Squamata", "Testudines", "Crocodylia", "Sphenodontia": return "reptile"
        case "Amphibia": return "amphibian"
        case "Insecta": return "insect"
        default: break
        }
        switch kingdom {
        case "Plantae": return "plant"
        case "Animalia": return "animal"
        default: return "organism"
        }
    }

    private static func nounPhrase(_ prediction: SpeciesPrediction) -> String {
        let word = noun(kingdom: prediction.kingdom, taxClass: prediction.taxClass)
        return "\(article(for: word)) \(word)"
    }

    static func article(for word: String) -> String {
        guard let first = word.lowercased().first else { return "a" }
        return "aeiou".contains(first) ? "an" : "a"
    }
}
