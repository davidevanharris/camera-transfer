import Foundation

// "Keep Best 1 per Burst": every burst that still needs review keeps its top-ranked frame and sets the rest
// aside as rejects, in one undoable step from the burst list's More menu. Pure and deterministic (unit-tested).
//
// Note for the lead: `CullBulkDecisions.keepBest(count:)` (CullRunnerUps.swift, another branch) is the same idea
// for one burst; this file has its own small per-burst rule so the branches do not depend on each other. They can
// be unified later: `perBurst` here is the count-1 case.
//
// Never changes a frame the person already decided, never rejects a favorite, and leaves frames that could not be
// analysed (or are still pending) undecided. A burst the person already kept a frame of (or hearted one) keeps
// that frame as its one: only its undecided frames are set aside.

enum CullKeepOnePerBurst {
    /// A burst as the rule sees it.
    struct Burst: Equatable, Sendable {
        var id: CullContentID
        /// Frames in capture order.
        var frameIDs: [CullContentID]
        /// Suggestion and score per frame (missing: not analysed yet).
        var suggestions: [CullContentID: CullSuggestion]
        var scores: [CullContentID: Double]
        /// The burst's suggested best frame (first suggested pick); nil when there is none.
        var bestID: CullContentID?
        /// Every frame analysed and the analysis current.
        var isReady: Bool
        /// Something is left to decide (not reviewed, not reviewed earlier, not finished).
        var needsReview: Bool
        /// A focus stack or bracket: its frames are meant to be used together.
        var isStack: Bool
        /// The only burst of its species in this cull.
        var isLoneSpecies: Bool
    }

    /// Why a burst is left alone.
    enum Skip: Equatable, Sendable {
        case reviewed, analysing, stack, loneSpecies, single
    }

    struct Plan: Equatable, Sendable {
        var changes: [CullContentID: CullDecision] = [:]
        /// Bursts the plan changes.
        var bursts: [CullContentID] = []
        var skipped: [Skip: Int] = [:]

        var burstCount: Int { bursts.count }
        var keepCount: Int { changes.values.filter { $0 == .keep }.count }
        var rejectCount: Int { changes.values.filter { $0 == .reject }.count }
        var isEmpty: Bool { changes.isEmpty }
    }

    /// The changes for one burst: the top-ranked frame kept, every other undecided analysed frame rejected.
    /// When a frame is already kept or a favorite, it is the burst's one and nothing new is kept.
    static func perBurst(_ burst: Burst, decisions: [CullContentID: CullDecision],
                         favorites: Set<CullContentID>) -> [CullContentID: CullDecision] {
        func undecided(_ id: CullContentID) -> Bool { (decisions[id] ?? .undecided) == .undecided }
        func usable(_ id: CullContentID) -> Bool {
            guard let suggestion = burst.suggestions[id] else { return false }
            return suggestion != .pending && suggestion != .failed
        }
        let hasOne = burst.frameIDs.contains { decisions[$0] == .keep || favorites.contains($0) }
        var keep: CullContentID?
        if !hasOne {
            if let best = burst.bestID, undecided(best), usable(best) {
                keep = best
            } else {
                keep = topRanked(burst.frameIDs.filter { undecided($0) && usable($0) }, burst: burst)
            }
        }
        var changes: [CullContentID: CullDecision] = [:]
        for id in burst.frameIDs where undecided(id) && usable(id) {
            if id == keep {
                changes[id] = .keep
            } else if !favorites.contains(id) {
                changes[id] = .reject
            }
        }
        // Nothing kept and nothing to keep: never reject a whole burst.
        if !hasOne && keep == nil { return [:] }
        return changes
    }

    /// The best of these frames: suggested best, then keep candidates, then the rest; higher score first; capture
    /// order breaks ties.
    static func topRanked(_ ids: [CullContentID], burst: Burst) -> CullContentID? {
        func tier(_ id: CullContentID) -> Int {
            switch burst.suggestions[id] {
            case .best?: return 0
            case .keep?: return 1
            case .stackExtra?, .nearDuplicate?: return 2
            default: return 3
            }
        }
        return ids.enumerated().min { a, b in
            let (ta, tb) = (tier(a.element), tier(b.element))
            if ta != tb { return ta < tb }
            let (sa, sb) = (burst.scores[a.element] ?? 0, burst.scores[b.element] ?? 0)
            if sa != sb { return sa > sb }
            return a.offset < b.offset
        }?.element
    }

    /// Why a burst is left alone, or nil when the rule applies to it.
    static func skipReason(_ burst: Burst) -> Skip? {
        if burst.frameIDs.count < 2 { return .single }
        if !burst.needsReview { return .reviewed }
        if !burst.isReady { return .analysing }
        if burst.isStack { return .stack }
        if burst.isLoneSpecies { return .loneSpecies }
        return nil
    }

    /// The whole step over every burst shown.
    static func plan(_ bursts: [Burst], decisions: [CullContentID: CullDecision],
                     favorites: Set<CullContentID>) -> Plan {
        var plan = Plan()
        for burst in bursts {
            if let skip = skipReason(burst) {
                // Singles are not bursts: not counted as skipped.
                if skip != .single { plan.skipped[skip, default: 0] += 1 }
                continue
            }
            let changes = perBurst(burst, decisions: decisions, favorites: favorites)
            guard !changes.isEmpty else { continue }
            plan.changes.merge(changes) { _, new in new }
            plan.bursts.append(burst.id)
        }
        return plan
    }
}

/// Wording for Keep Best 1 per Burst.
enum CullKeepOnePerBurstWording {
    static let menuTitle = "Keep Best 1 per Burst\u{2026}"

    static func bursts(_ count: Int) -> String { count == 1 ? "1 Burst" : "\(count.formatted()) Bursts" }

    /// "Keep Best 1 in 14 Bursts" (title and button of the confirmation).
    static func actionTitle(_ plan: CullKeepOnePerBurst.Plan) -> String {
        "Keep Best 1 in \(bursts(plan.burstCount))"
    }

    /// What it does and what it leaves alone, with counts.
    static func message(_ plan: CullKeepOnePerBurst.Plan) -> String {
        var lines: [String] = []
        if plan.isEmpty {
            lines.append("No burst needs it now.")
        } else {
            let keeps = plan.keepCount == 1 ? "1 photo" : "\(plan.keepCount.formatted()) photos"
            let rejects = plan.rejectCount == 1 ? "1 photo" : "\(plan.rejectCount.formatted()) photos"
            lines.append("Keeps \(keeps) and rejects \(rejects). Photos you kept or hearted stay. Undo puts it back.")
        }
        var skipped: [String] = []
        func add(_ skip: CullKeepOnePerBurst.Skip, _ one: String, _ many: String) {
            guard let count = plan.skipped[skip], count > 0 else { return }
            skipped.append(count == 1 ? one : "\(count.formatted()) \(many)")
        }
        add(.reviewed, "1 burst already reviewed", "bursts already reviewed")
        add(.analysing, "1 burst still being analyzed", "bursts still being analyzed")
        add(.stack, "1 focus stack", "focus stacks")
        add(.loneSpecies, "the only burst of a species", "bursts that are the only one of their species")
        if !skipped.isEmpty {
            lines.append("Skips " + ListFormatter.localizedString(byJoining: skipped) + ".")
        }
        return lines.joined(separator: " ")
    }

    /// The Undo message.
    static func undoTitle(_ plan: CullKeepOnePerBurst.Plan) -> String {
        // "Kept the best 1 in 14 bursts" read as one photo in all of them.
        plan.burstCount == 1 ? "Kept the best photo in 1 burst"
            : "Kept the best photo in each of \(bursts(plan.burstCount).lowercased())"
    }
}
