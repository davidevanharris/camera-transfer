import Foundation

// Best of the day / Best Photos: species variety. Pure and deterministic (unit-tested).
//
// When the cached species results name what a photo shows, the list covers each species seen on a day before
// it adds a second photo of the same one. It reads only the evidence the species pass already stored with the
// frames (no model runs here). The name used is the one at the rank the evidence supports: the species when it
// is sure, else the genus, else the family; coarser answers (order, class) and photos of people are treated as
// having no species, so they are chosen exactly as before.
//
// Quality still comes first: the help a not-yet-covered species gets is one bounded score bonus
// (`newSpeciesBonus`), and only for a photo that passes the list's quality bar (`quotaFloor`). A photo of an
// already-covered species that scores more than the bonus higher still comes first.

/// What a photo shows, at the finest rank the evidence supports (family or finer).
struct BestSpeciesKey: Hashable, Sendable {
    var rank: SpeciesRank
    /// Latin name at `rank`.
    var name: String
    /// The stored seven rank names (kingdom ... species) of the answer, when kept; only for `sameAnimal`, never
    /// part of equality.
    var lineage: [String]? = nil

    static func == (lhs: BestSpeciesKey, rhs: BestSpeciesKey) -> Bool { lhs.rank == rhs.rank && lhs.name == rhs.name }
    func hash(into hasher: inout Hasher) {
        hasher.combine(rank)
        hasher.combine(name)
    }

    /// Whether two keys can name the same animal: equal, or one is a coarser group the finer one lies in (a genus
    /// answer and a species of that genus). Read from the finer key's stored lineage; without one, a species lies
    /// in the genus its Latin name starts with.
    func sameAnimal(_ other: BestSpeciesKey) -> Bool {
        if self == other { return true }
        guard rank != other.rank else { return false }
        let (coarse, fine) = rank < other.rank ? (self, other) : (other, self)
        if let lineage = fine.lineage, lineage.indices.contains(coarse.rank.rawValue) {
            return lineage[coarse.rank.rawValue] == coarse.name
        }
        return coarse.rank == .genus && fine.rank == .species && fine.name.split(separator: " ").first.map(String.init) == coarse.name
    }
}

enum BestSpeciesVariety {
    /// The trade-off between quality and variety, in score units (scores are a weighted mean of the day's
    /// rank-normalised signals, 0...1). A photo of a species not yet in that day's list is treated as if it
    /// scored this much higher, until the species has a photo in the list. So a photo of a new species wins
    /// over a second photo of a species already listed unless the repeat scores more than 0.08 higher:
    /// a repeat that much better is clearly better and keeps its place. 0.08 is a first guess, not measured:
    /// a third of the look-alike penalty (`redundancyWeight` 0.25) and under 10% of the score range, so
    /// variety reorders close calls and never lifts a weak photo far.
    static let newSpeciesBonus = 0.08

    /// Ranks coarser than this are not used (an order or class says too little to call two photos different).
    static let coarsestRank = SpeciesRank.family

    /// The key of one stored result, or nil when it names nothing at family rank or finer.
    static func key(_ evidence: SpeciesEvidence?) -> BestSpeciesKey? {
        guard let evidence, let rank = evidence.rank, rank >= coarsestRank,
              let name = evidence.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return BestSpeciesKey(rank: rank, name: name, lineage: evidence.lineage)
    }

    /// A burst's key: the clearest stored result of its frames (only one or two frames of a burst are identified,
    /// not always its best one), current model only.
    static func groupKey(_ frames: [CullContentID], analyses: [CullContentID: FrameAnalysis]) -> BestSpeciesKey? {
        key(SpeciesPass.best(of: frames.map { analyses[$0]?.species }))
    }

    /// A species on one day (photos without a date share one "day").
    struct DayKey: Hashable, Sendable {
        var day: Date?
        var species: BestSpeciesKey
    }

    static func dayKey(_ candidate: BestCandidate, calendar: Calendar = .current) -> DayKey? {
        guard let species = candidate.species, !candidate.isPeople, candidate.kind == .photo else { return nil }
        return DayKey(day: candidate.time.map { calendar.startOfDay(for: $0) }, species: species)
    }

    /// The bonus a candidate gets now: `newSpeciesBonus` when it shows a species not yet covered that day and
    /// passes the quality bar; 0 otherwise (always 0 without species evidence). A key counts as covered when the
    /// same animal is, named at another rank (`isCovered`), so one bird never takes two "new species" places.
    static func bonus(_ entry: BestScored, covered: Set<DayKey>, settings: BestOfDaySettings, calendar: Calendar = .current) -> Double {
        guard let key = dayKey(entry.candidate, calendar: calendar), !isCovered(key, by: covered),
              entry.floorScore >= settings.quotaFloor else { return 0 }
        return newSpeciesBonus
    }

    /// Whether that day already has the same animal: the same key, a finer key within it (a species of this genus)
    /// or a coarser one around it (the genus of this species).
    static func isCovered(_ key: DayKey, by covered: Set<DayKey>) -> Bool {
        covered.contains(key) || covered.contains { $0.day == key.day && $0.species.sameAnimal(key.species) }
    }

    /// Picks that are the only photo of their species that day good enough to be listed (passing the quality bar
    /// or already a favorite), with the sentence the reason shows.
    static func onlyGoodPhotoNotes(picks: [BestScored], all: [BestScored], settings: BestOfDaySettings,
                                   calendar: Calendar = .current) -> [CullContentID: String] {
        var good: [DayKey: Int] = [:]
        for entry in all where entry.pinned || entry.floorScore >= settings.quotaFloor {
            if let key = dayKey(entry.candidate, calendar: calendar) { good[key, default: 0] += 1 }
        }
        var notes: [CullContentID: String] = [:]
        for pick in picks {
            guard let key = dayKey(pick.candidate, calendar: calendar), good[key] == 1,
                  pick.pinned || pick.floorScore >= settings.quotaFloor else { continue }
            notes[pick.id] = sentence(key.species.rank)
        }
        return notes
    }

    /// "Only good photo of this species that day." (genus / family when that is the rank the evidence supports).
    static func sentence(_ rank: SpeciesRank) -> String {
        "Only good photo of this \(rank.noun) that day."
    }
}
