import Foundation

/// Keep Exactly: the session's photos as `CullKeepExactly` candidates, and applying a plan as one undoable step.
extension CullSessionModel {
    /// Every photo the burst list shows (all bursts, whatever the filter), with its rank in its burst, the
    /// species its burst shows (cached evidence only), its day and the owner's marks.
    func keepExactlyCandidates(calendar: Calendar = .current) -> [CullKeepExactly.Candidate] {
        var candidates: [CullKeepExactly.Candidate] = []
        for burst in visibleBursts {
            let species = BestSpeciesVariety.groupKey(burst.frameIDs, analyses: analyses)
                .map { "\($0.rank.rawValue)|\($0.name)" }
            // The burst's own order: its suggested picks first, then the rest by score.
            let picks = burst.picks
            let rest = burst.frameIDs.filter { !picks.contains($0) }
                .sorted { (burst.ranks[$0]?.score ?? -10, $1.rawValue) > (burst.ranks[$1]?.score ?? -10, $0.rawValue) }
            for (position, id) in (picks + rest).enumerated() {
                let rank = burst.ranks[id]
                candidates.append(CullKeepExactly.Candidate(
                    id: id, burstID: burst.id, burstRank: position, score: rank?.score ?? -10, species: species,
                    day: item(id)?.captureDate.map { calendar.startOfDay(for: $0) },
                    decision: decision(id), favorite: isFavorite(id),
                    standing: Self.keepExactlyStanding(rank?.suggestion)))
            }
        }
        return candidates
    }

    nonisolated static func keepExactlyStanding(_ suggestion: CullSuggestion?) -> CullKeepExactly.Standing {
        switch suggestion {
        case .unusable: return .unusable
        case .pending, .failed, nil: return .unranked
        default: return .usable
        }
    }

    /// What keeping exactly `count` photos would do now.
    func keepExactlyPlan(_ count: Int) -> CullKeepExactly.Plan {
        CullKeepExactly.plan(keepExactlyCandidates(), target: count)
    }

    /// Applies the plan for `count` as one step the shell's Undo can take back. False when nothing changed.
    @discardableResult
    func applyKeepExactly(_ count: Int) -> Bool {
        let plan = keepExactlyPlan(count)
        guard !plan.changes.isEmpty else { return false }
        setDecisions(plan.changes)
        appendLog("Keep exactly \(count): kept \(plan.keepCount), set \(plan.setAsideCount) aside")
        postUndo(CullKeepExactlyWording.done(plan))
        return true
    }
}
