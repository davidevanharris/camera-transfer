import Foundation

// Keep exactly N for a trip. Pure and deterministic (unit-tested).
//
// Picks which photos to keep across every burst so that exactly N are kept, spread over what was seen: first the
// best photo of each species, then the best of each species on each further day (round-robin over species), then
// the best photo of each burst not yet represented, then second, third ... frames by their burst rank. Within a
// round the higher score comes first. It reuses the ranking the cull already made (no analysis runs here).
//
// The owner's own marks win: a photo already kept or favourited is never set aside and counts toward N (and
// toward the species, day and burst it covers); a photo already rejected stays rejected and is never chosen.
// Unusable frames are never chosen; frames not ranked yet (still analysing, or unreadable) are left as they are.

enum CullKeepExactly {
    /// How far the ranking got for a frame.
    enum Standing: Hashable, Sendable {
        /// Ranked and worth keeping.
        case usable
        /// Ranked unusable: never chosen, set aside.
        case unusable
        /// Not ranked yet (analysing) or unreadable: left as it is.
        case unranked
    }

    struct Candidate: Hashable, Sendable {
        var id: CullContentID
        var burstID: CullContentID
        /// Position in its burst's own ranking, 0 = best.
        var burstRank: Int
        var score: Double
        /// What the burst shows (any stable name), nil without species evidence.
        var species: String?
        /// The day it was taken (start of day), nil without a date.
        var day: Date?
        var decision: CullDecision
        var favorite: Bool
        var standing: Standing

        init(id: CullContentID, burstID: CullContentID, burstRank: Int = 0, score: Double = 0, species: String? = nil,
             day: Date? = nil, decision: CullDecision = .undecided, favorite: Bool = false, standing: Standing = .usable) {
            self.id = id
            self.burstID = burstID
            self.burstRank = burstRank
            self.score = score
            self.species = species
            self.day = day
            self.decision = decision
            self.favorite = favorite
            self.standing = standing
        }

        /// Already kept or favourited by the owner: never set aside.
        var isProtected: Bool { decision == .keep || favorite }
    }

    struct Plan: Equatable, Sendable {
        /// The number asked for.
        var target: Int
        /// Every photo considered.
        var total: Int
        /// Photos kept afterwards (the owner's own keeps and favourites included).
        var kept: Set<CullContentID>
        /// Photos rejected afterwards (the owner's own rejects included).
        var setAside: Set<CullContentID>
        /// Photos left as they are (not ranked yet).
        var untouched: Int
        /// The owner's own keeps and favourites (all of them stay kept).
        var protectedCount: Int
        /// Distinct species among the kept photos (0 without species evidence).
        var speciesCount: Int
        /// The decisions to record: only those that change.
        var changes: [CullContentID: CullDecision]

        var keepCount: Int { kept.count }
        var setAsideCount: Int { setAside.count }
        /// Fewer could be kept than asked (not enough usable photos).
        var isShort: Bool { keepCount < target }
        /// The owner already kept more than asked; nothing they kept is set aside.
        var protectedExceedsTarget: Bool { protectedCount > target }
    }

    private struct DayKey: Hashable {
        var species: String
        var day: Date?
    }

    /// The plan for keeping `target` photos of `candidates`.
    static func plan(_ candidates: [Candidate], target rawTarget: Int) -> Plan {
        let target = max(0, rawTarget)
        var kept = Set<CullContentID>()
        var coveredSpecies = Set<String>()
        var coveredDays = Set<DayKey>()
        var coveredBursts = Set<CullContentID>()

        func cover(_ candidate: Candidate) {
            kept.insert(candidate.id)
            coveredBursts.insert(candidate.burstID)
            if let species = candidate.species {
                coveredSpecies.insert(species)
                coveredDays.insert(DayKey(species: species, day: candidate.day))
            }
        }

        let protected = candidates.filter { $0.isProtected }
        for candidate in protected { cover(candidate) }
        var remaining = max(0, target - protected.count)

        // Chosen best first: higher score, then better burst rank, then id (ties never depend on input order).
        var pool = candidates.filter { !$0.isProtected && $0.decision != .reject && $0.standing == .usable }
            .sorted(by: better)

        func take(_ picks: [Candidate]) {
            for pick in picks where remaining > 0 && !kept.contains(pick.id) {
                cover(pick)
                remaining -= 1
            }
            pool.removeAll { kept.contains($0.id) }
        }

        // 1. The best photo of each species not yet kept, best first.
        if remaining > 0 {
            var seen = Set<String>()
            take(pool.filter { candidate in
                guard let species = candidate.species, !coveredSpecies.contains(species) else { return false }
                return seen.insert(species).inserted
            })
        }
        // 2. The best photo of each species on each further day: round-robin, every species' next day before any
        //    species' day after that.
        if remaining > 0 {
            var perSpecies: [String: Int] = [:]
            var seen = Set<DayKey>()
            var picks: [(round: Int, candidate: Candidate)] = []
            for candidate in pool {
                guard let species = candidate.species else { continue }
                let key = DayKey(species: species, day: candidate.day)
                guard !coveredDays.contains(key), seen.insert(key).inserted else { continue }
                let round = perSpecies[species, default: 0]
                perSpecies[species] = round + 1
                picks.append((round, candidate))
            }
            take(picks.sorted { $0.round != $1.round ? $0.round < $1.round : better($0.candidate, $1.candidate) }
                .map(\.candidate))
        }
        // 3. One photo of each burst not yet represented (its own best usable frame), best first.
        if remaining > 0 {
            var bestOfBurst: [CullContentID: Candidate] = [:]
            for candidate in pool where !coveredBursts.contains(candidate.burstID) {
                if let current = bestOfBurst[candidate.burstID], !rankedHigher(candidate, current) { continue }
                bestOfBurst[candidate.burstID] = candidate
            }
            take(bestOfBurst.values.sorted(by: better))
        }
        // 4. The rest by their place in their burst (every burst's second frame before any third), then score.
        if remaining > 0 {
            take(pool.sorted { $0.burstRank != $1.burstRank ? $0.burstRank < $1.burstRank : better($0, $1) })
        }

        var setAside = Set<CullContentID>()
        var untouched = 0
        var changes: [CullContentID: CullDecision] = [:]
        for candidate in candidates {
            if kept.contains(candidate.id) {
                if candidate.decision != .keep { changes[candidate.id] = .keep }
            } else if candidate.decision == .reject {
                setAside.insert(candidate.id)
            } else if candidate.standing == .unranked {
                untouched += 1
            } else {
                setAside.insert(candidate.id)
                changes[candidate.id] = .reject
            }
        }
        let species = Set(candidates.filter { kept.contains($0.id) }.compactMap(\.species))
        return Plan(target: target, total: candidates.count, kept: kept, setAside: setAside, untouched: untouched,
                    protectedCount: protected.count, speciesCount: species.count, changes: changes)
    }

    /// Higher score first; then better burst rank; then id.
    private static func better(_ a: Candidate, _ b: Candidate) -> Bool {
        if a.score != b.score { return a.score > b.score }
        if a.burstRank != b.burstRank { return a.burstRank < b.burstRank }
        return a.id < b.id
    }

    /// Within one burst: its own rank first, then score, then id.
    private static func rankedHigher(_ a: Candidate, _ b: Candidate) -> Bool {
        if a.burstRank != b.burstRank { return a.burstRank < b.burstRank }
        return better(a, b)
    }
}

/// Words for Keep Exactly, with counts.
enum CullKeepExactlyWording {
    static let menuTitle = "Keep Exactly\u{2026}"
    static let title = "Keep Exactly"

    static func number(_ value: Int, locale: Locale = .current) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "Keeps 40 of 1,212 · sets 1,172 aside · 6 species".
    static func preview(_ plan: CullKeepExactly.Plan, locale: Locale = .current) -> String {
        var parts = ["Keeps \(number(plan.keepCount, locale: locale)) of \(number(plan.total, locale: locale))",
                     "sets \(number(plan.setAsideCount, locale: locale)) aside"]
        if plan.speciesCount > 0 {
            parts.append(plan.speciesCount == 1 ? "1 species" : "\(number(plan.speciesCount, locale: locale)) species")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// The sentences under the preview that explain why the count differs from what was asked, or what is left alone.
    static func notes(_ plan: CullKeepExactly.Plan, locale: Locale = .current) -> [String] {
        var notes: [String] = []
        if plan.protectedExceedsTarget {
            notes.append("You already kept \(number(plan.protectedCount, locale: locale)), more than \(number(plan.target, locale: locale)). Nothing you kept is set aside.")
        } else if plan.isShort {
            notes.append("Only \(number(plan.keepCount, locale: locale)) can be kept: the rest are unusable, rejected or not analyzed yet.")
        }
        if plan.protectedCount > 0 && !plan.protectedExceedsTarget {
            let n = number(plan.protectedCount, locale: locale)
            notes.append(plan.protectedCount == 1
                         ? "Includes 1 photo you kept or favorited."
                         : "Includes \(n) photos you kept or favorited.")
        }
        if plan.untouched > 0 {
            let n = number(plan.untouched, locale: locale)
            notes.append(plan.untouched == 1
                         ? "1 photo not analyzed yet is left as it is."
                         : "\(n) photos not analyzed yet are left as they are.")
        }
        return notes
    }

    /// The Apply button: "Keep 40".
    static func applyTitle(_ plan: CullKeepExactly.Plan, locale: Locale = .current) -> String {
        "Keep \(number(plan.keepCount, locale: locale))"
    }

    /// The Undo message: "Kept 40, set 1,172 aside".
    static func done(_ plan: CullKeepExactly.Plan, locale: Locale = .current) -> String {
        "Kept \(number(plan.keepCount, locale: locale)), set \(number(plan.setAsideCount, locale: locale)) aside"
    }
}
