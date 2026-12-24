import Foundation

// Keep exactly N for a trip. Pure and deterministic (unit-tested).
//
// Picks which photos to keep across every burst so that exactly N are kept, spread over what was seen: first the
// best photo of each species, then the best of each species on each further day (round-robin over species), then
// the best photo of each burst not yet represented, then second, third ... frames by their burst rank. Within a
// round the higher score comes first; inside one burst its own ranking always decides which frame stands for it.
// It reuses the ranking and analysis the cull already made (no analysis runs here).
//
// Units: the frames of a focus stack or a bracket share a `unitID`. A unit is one photo here: all its frames are
// kept together or set aside together (never one source frame kept and its siblings set aside), and it counts
// once toward N. Every other frame is a unit of its own.
//
// The owner's own marks win: a photo already kept or favourited is never set aside and counts toward N (and
// toward the species, day and burst it covers); a photo already rejected stays rejected and is never chosen.
// Unusable frames are never chosen; a unit with a frame not ranked yet (still analysing, or unreadable) is left
// as it is unless chosen.
//
// Rare sightings: when the only burst of a species would end with every frame rejected, its best photo is left
// undecided instead (the same guard as Accept Suggestions, `RareSighting.guarded`). The owner can still reject it.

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
        /// Comparable across bursts (higher is better).
        var score: Double
        /// What the burst shows (any stable name), nil without species evidence.
        var species: String?
        /// The day it was taken (start of day), nil without a date.
        var day: Date?
        var decision: CullDecision
        var favorite: Bool
        var standing: Standing
        /// Frames with the same unit (a focus stack, a bracket) are kept or set aside together; nil: on its own.
        var unitID: CullContentID?
        /// Its burst is the only one of its species in the cull (`RareSighting.lone`).
        var rareSighting: Bool

        init(id: CullContentID, burstID: CullContentID, burstRank: Int = 0, score: Double = 0, species: String? = nil,
             day: Date? = nil, decision: CullDecision = .undecided, favorite: Bool = false, standing: Standing = .usable,
             unitID: CullContentID? = nil, rareSighting: Bool = false) {
            self.id = id
            self.burstID = burstID
            self.burstRank = burstRank
            self.score = score.isFinite ? score : 0
            self.species = species
            self.day = day
            self.decision = decision
            self.favorite = favorite
            self.standing = standing
            self.unitID = unitID
            self.rareSighting = rareSighting
        }

        /// Already kept or favourited by the owner: never set aside.
        var isProtected: Bool { decision == .keep || favorite }
        /// Could be chosen.
        var isEligible: Bool { !isProtected && decision != .reject && standing == .usable }
        var unitKey: CullContentID { unitID ?? id }
    }

    struct Plan: Equatable, Sendable {
        /// The number asked for.
        var target: Int
        /// Every photo considered (a stack or bracket counts once).
        var total: Int
        /// Frames kept afterwards (the owner's own keeps and favourites included).
        var kept: Set<CullContentID>
        /// Frames rejected afterwards (the owner's own rejects included).
        var setAside: Set<CullContentID>
        /// Photos kept afterwards (a stack or bracket counts once).
        var keepCount: Int
        /// Photos rejected afterwards (a stack or bracket counts once).
        var setAsideCount: Int
        /// Photos left as they are (not ranked yet).
        var untouched: Int
        /// Photos left undecided because they are the only ones of their species.
        var guardedCount: Int = 0
        /// Kept photos that are a stack or bracket (several frames kept together).
        var keptGroups: Int = 0
        /// The owner's own keeps and favourites (all of them stay kept), in photos.
        var protectedCount: Int
        /// Distinct species among the kept photos (0 without species evidence).
        var speciesCount: Int
        /// The decisions to record: only those that change.
        var changes: [CullContentID: CullDecision]

        /// Fewer could be kept than asked (not enough usable photos).
        var isShort: Bool { keepCount < target }
        /// The owner already kept more than asked; nothing they kept is set aside.
        var protectedExceedsTarget: Bool { protectedCount > target }
    }

    /// A focus stack, a bracket or a single frame: chosen as one.
    private struct Unit {
        var key: CullContentID
        var members: [Candidate]
        /// The frame that stands for it: its best eligible frame (or its best protected one).
        var lead: Candidate
        var isProtected: Bool
        var isEligible: Bool

        var burstID: CullContentID { lead.burstID }
        var species: String? { lead.species }
    }

    private struct DayKey: Hashable {
        var species: String
        var day: Date?
    }

    /// The plan for keeping `target` photos of `candidates`.
    static func plan(_ candidates: [Candidate], target rawTarget: Int) -> Plan {
        let target = max(0, rawTarget)
        let units = makeUnits(candidates)

        var kept = Set<CullContentID>()   // unit keys
        var coveredSpecies = Set<String>()
        var coveredDays = Set<DayKey>()
        var coveredBursts = Set<CullContentID>()

        func cover(_ unit: Unit) {
            kept.insert(unit.key)
            coveredBursts.insert(unit.burstID)
            if let species = unit.species {
                coveredSpecies.insert(species)
                coveredDays.insert(DayKey(species: species, day: unit.lead.day))
            }
        }

        let protected = units.filter(\.isProtected)
        for unit in protected { cover(unit) }
        var remaining = max(0, target - protected.count)

        var pool = units.filter { !$0.isProtected && $0.isEligible }.sorted { better($0.lead, $1.lead) }

        func take(_ picks: [Unit]) {
            for pick in picks where remaining > 0 && !kept.contains(pick.key) {
                cover(pick)
                remaining -= 1
            }
            pool.removeAll { kept.contains($0.key) }
        }

        /// Each burst's best remaining unit by the burst's own ranking, best score first.
        func heads(skippingCovered: Bool) -> [Unit] {
            var best: [CullContentID: Unit] = [:]
            for unit in pool where !(skippingCovered && coveredBursts.contains(unit.burstID)) {
                if let current = best[unit.burstID], !rankedHigher(unit.lead, current.lead) { continue }
                best[unit.burstID] = unit
            }
            return best.values.sorted { better($0.lead, $1.lead) }
        }

        // 1. The best photo of each species not yet kept, best first.
        if remaining > 0 {
            var seen = Set<String>()
            take(heads(skippingCovered: false).filter { unit in
                guard let species = unit.species, !coveredSpecies.contains(species) else { return false }
                return seen.insert(species).inserted
            })
        }
        // 2. The best photo of each species on each further day: round-robin, every species' next day before any
        //    species' day after that.
        if remaining > 0 {
            var perSpecies: [String: Int] = [:]
            var seen = Set<DayKey>()
            var picks: [(round: Int, unit: Unit)] = []
            for unit in heads(skippingCovered: false) {
                guard let species = unit.species else { continue }
                let key = DayKey(species: species, day: unit.lead.day)
                guard !coveredDays.contains(key), seen.insert(key).inserted else { continue }
                let round = perSpecies[species, default: 0]
                perSpecies[species] = round + 1
                picks.append((round, unit))
            }
            take(picks.sorted { $0.round != $1.round ? $0.round < $1.round : better($0.unit.lead, $1.unit.lead) }
                .map(\.unit))
        }
        // 3. One photo of each burst not yet represented (its own best usable photo), best first.
        if remaining > 0 {
            take(heads(skippingCovered: true))
        }
        // 4. The rest by their place in their burst (every burst's second frame before any third), then score.
        if remaining > 0 {
            take(pool.sorted { $0.lead.burstRank != $1.lead.burstRank
                ? $0.lead.burstRank < $1.lead.burstRank : better($0.lead, $1.lead) })
        }

        // Decisions, unit by unit.
        var keptFrames = Set<CullContentID>()
        var setAside = Set<CullContentID>()
        var changes: [CullContentID: CullDecision] = [:]
        var keptUnits = 0, setAsideUnits = 0, untouched = 0, keptGroups = 0
        var setAsideByKey: [CullContentID: Unit] = [:]
        for unit in units {
            if kept.contains(unit.key) {
                keptUnits += 1
                if unit.members.count > 1 { keptGroups += 1 }
                for member in unit.members {
                    if member.decision == .reject && !member.isProtected {
                        // The owner's own reject inside a kept stack stays (theirs to change).
                        setAside.insert(member.id)
                    } else {
                        keptFrames.insert(member.id)
                        if member.decision != .keep { changes[member.id] = .keep }
                    }
                }
            } else if unit.members.contains(where: { $0.standing == .unranked && $0.decision != .reject }) {
                // Not ranked yet: the whole unit is left as it is (part of a stack is never set aside alone).
                untouched += 1
            } else {
                setAsideUnits += 1
                setAsideByKey[unit.key] = unit
                for member in unit.members {
                    setAside.insert(member.id)
                    if member.decision != .reject { changes[member.id] = .reject }
                }
            }
        }

        // Rare sightings: the only burst of a species never ends rejected whole by this plan.
        var guarded = 0
        let rareBursts = Set(candidates.filter(\.rareSighting).map(\.burstID))
        for burstID in rareBursts.sorted() {
            let members = candidates.filter { $0.burstID == burstID }
            let decisions = Dictionary(members.map { ($0.id, $0.decision) }, uniquingKeysWith: { first, _ in first })
            // Its best frame that this plan would reject (the owner's own rejects stay theirs).
            guard let best = members.filter({ changes[$0.id] == .reject }).min(by: { rankedHigher($0, $1) })
            else { continue }
            let guardedChanges = RareSighting.guarded(changes, frameIDs: members.map(\.id), decisions: decisions,
                                                      best: best.id)
            guard guardedChanges[best.id] == nil, let unit = setAsideByKey[best.unitKey] else { continue }
            // The whole unit is left undecided (a stack is never split).
            for member in unit.members where changes[member.id] == .reject {
                changes[member.id] = nil
                setAside.remove(member.id)
            }
            setAsideByKey[best.unitKey] = nil
            setAsideUnits -= 1
            guarded += 1
        }

        let species = Set(units.filter { kept.contains($0.key) }.compactMap(\.species))
        return Plan(target: target, total: units.count, kept: keptFrames, setAside: setAside, keepCount: keptUnits,
                    setAsideCount: setAsideUnits, untouched: untouched, guardedCount: guarded, keptGroups: keptGroups,
                    protectedCount: protected.count, speciesCount: species.count, changes: changes)
    }

    /// Candidates grouped into units, in first-appearance order.
    private static func makeUnits(_ candidates: [Candidate]) -> [Unit] {
        var order: [CullContentID] = []
        var members: [CullContentID: [Candidate]] = [:]
        for candidate in candidates {
            let key = candidate.unitKey
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(candidate)
        }
        return order.compactMap { key in
            guard let list = members[key], let first = list.first else { return nil }
            let isProtected = list.contains(where: \.isProtected)
            let eligible = list.filter(\.isEligible)
            let leads = isProtected ? list.filter(\.isProtected) : (eligible.isEmpty ? list : eligible)
            let lead = leads.min(by: { rankedHigher($0, $1) }) ?? first
            return Unit(key: key, members: list, lead: lead, isProtected: isProtected, isEligible: !eligible.isEmpty)
        }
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
        if plan.keptGroups > 0 {
            let n = number(plan.keptGroups, locale: locale)
            notes.append(plan.keptGroups == 1
                         ? "1 focus stack is kept whole and counts as one photo."
                         : "\(n) focus stacks are kept whole and count as one photo each.")
        }
        if plan.guardedCount > 0 {
            let n = number(plan.guardedCount, locale: locale)
            notes.append(plan.guardedCount == 1
                         ? "1 photo is the only one of its species and is left for you to decide."
                         : "\(n) photos are the only ones of their species and are left for you to decide.")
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
