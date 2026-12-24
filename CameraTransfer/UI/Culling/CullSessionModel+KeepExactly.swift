import Foundation

/// Keep Exactly: the session's photos as `CullKeepExactly` candidates, and applying a plan as one undoable step.
extension CullSessionModel {
    /// Every photo the burst list can show (all bursts, whatever the filter), with its rank in its burst, a score
    /// comparable across bursts, the species its burst shows (cached, person-guarded evidence only), its day, the
    /// owner's marks, its focus stack and whether its burst is the only one of its species.
    func keepExactlyCandidates(calendar: Calendar = .current) -> [CullKeepExactly.Candidate] {
        var candidates: [CullKeepExactly.Candidate] = []
        let speciesOn = speciesKindEvidenceInUse
        for burst in visibleBursts {
            let species = speciesOn
                ? BestSpeciesVariety.key(guardedSpeciesEvidence(for: burst)).map { "\($0.rank.rawValue)|\($0.name)" }
                : nil
            let rare = loneSpeciesBursts.contains(burst.id)
            // A focus stack is one photo: its frames are kept or set aside together.
            let stackFrames = Set(burst.stack?.frameIDs ?? [])
            // The burst's own order: its suggested picks first, then the rest by their in-burst score.
            let picks = burst.picks
            let pickSet = Set(picks)
            let rest = burst.frameIDs.filter { !pickSet.contains($0) }
                .sorted { (burst.ranks[$0]?.score ?? -10, $1.rawValue) > (burst.ranks[$1]?.score ?? -10, $0.rawValue) }
            for (position, id) in (picks + rest).enumerated() {
                let rank = burst.ranks[id]
                candidates.append(CullKeepExactly.Candidate(
                    id: id, burstID: burst.id, burstRank: position,
                    score: Self.keepExactlyScore(aesthetics: analyses[id]?.aesthetics), species: species,
                    day: item(id)?.captureDate.map { calendar.startOfDay(for: $0) },
                    decision: decision(id), favorite: isFavorite(id),
                    standing: Self.keepExactlyStanding(rank?.suggestion),
                    unitID: stackFrames.contains(id) ? burst.id : nil,
                    rareSighting: rare))
            }
        }
        return candidates
    }

    /// The ranker's score is relative to its own burst, so across bursts the cached overall aesthetics score
    /// (-1...1, mapped to 0...1) is used; without one a neutral 0.5, and the burst's own order decides.
    nonisolated static func keepExactlyScore(aesthetics: Double?) -> Double {
        guard let aesthetics, aesthetics.isFinite else { return 0.5 }
        return min(1, max(0, (aesthetics + 1) / 2))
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
    func applyKeepExactly(_ count: Int, center: UndoCenter = .shared) -> Bool {
        applyKeepExactly(keepExactlyPlan(count), center: center)
    }

    /// Applies a plan already shown (what the preview said is what happens) as one undoable step.
    @discardableResult
    func applyKeepExactly(_ plan: CullKeepExactly.Plan, center: UndoCenter = .shared) -> Bool {
        guard !plan.changes.isEmpty else { return false }
        let topBefore = history.topID
        setDecisions(plan.changes)
        // setDecisions records nothing when every change was already in place.
        guard history.topID != topBefore else { return false }
        appendLog("Keep exactly \(plan.target): kept \(plan.keepCount), set \(plan.setAsideCount) aside")
        postUndo(CullKeepExactlyWording.done(plan), center: center)
        return true
    }
}
