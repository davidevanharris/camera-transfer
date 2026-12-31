import Foundation

extension CullKeepBestRule {
    /// Keep Best `count` for this burst. Never for a focus stack or an exposure bracket: both are handled
    /// as a set (`burst.stack`) with their own keep choice, not ranked as a burst.
    static func isOffered(count: Int, burst: CullBurstState) -> Bool {
        isOffered(count: count, frameCount: burst.count, isStack: burst.stack != nil)
    }
}

/// The keep buttons (`CullKeepChoices`) and Keep Best (see `CullBulkDecisions.keepBest`). One undoable change each, like
/// the other bulk actions; ranking and analysis are not touched.
extension CullSessionModel {
    /// What Keep Best `count` would change in this burst. Nothing for a burst still being analysed or
    /// ranked from an older analysis (as Accept Suggestions). The only burst of its species is never
    /// rejected whole (`RareSighting.guarded`).
    func keepBestChanges(_ burst: CullBurstState, count: Int) -> [CullContentID: CullDecision] {
        guard burst.isReady, CullKeepBestRule.isOffered(count: count, burst: burst),
              staleFrames.isEmpty || !burst.frameIDs.contains(where: staleFrames.contains) else { return [:] }
        let ranked = CullBulkDecisions.rankOrder(frameIDs: burst.frameIDs, picks: burst.picks,
                                                 scores: burst.ranks.mapValues(\.score),
                                                 suggestions: burst.ranks.mapValues(\.suggestion))
        let changes = CullBulkDecisions.keepBest(count: count, ranked: ranked, decisions: decisions, favorites: favorites)
        guard loneSpeciesBursts.contains(burst.id) else { return changes }
        return RareSighting.guarded(changes, frameIDs: burst.frameIDs, decisions: decisions, best: burst.bestID)
    }

    /// The keep buttons for this burst ("Keep Best 1", or "Keep Your 2" and "Keep Your 2 + Best 1"), in order. Their
    /// numbers wait while the burst is analysed or ranked from an older analysis.
    func keepChoices(_ burst: CullBurstState) -> [CullKeepChoice] {
        let fresh = staleFrames.isEmpty || !burst.frameIDs.contains(where: staleFrames.contains)
        let ranked = CullBulkDecisions.rankOrder(frameIDs: burst.frameIDs, picks: burst.picks,
                                                 scores: burst.ranks.mapValues(\.score),
                                                 suggestions: burst.ranks.mapValues(\.suggestion))
        let lone = loneSpeciesBursts.contains(burst.id)
        return CullKeepChoices.plan(frameIDs: burst.frameIDs, ranked: ranked, decisions: decisions, favorites: favorites,
                                    isStack: burst.stack != nil, isReady: burst.isReady && fresh) { [decisions] changes in
            lone ? RareSighting.guarded(changes, frameIDs: burst.frameIDs, decisions: decisions, best: burst.bestID) : changes
        }
    }

    /// Applies the keep button at `position` (0 = first) as the burst is now (one undoable step) and returns its Undo
    /// message; nil when there is no such button or it changes nothing.
    @discardableResult
    func applyKeepChoice(at position: Int, in burst: CullBurstState) -> String? {
        let choices = keepChoices(burst)
        guard choices.indices.contains(position) else { return nil }
        let choice = choices[position]
        guard !choice.changes.isEmpty else { return nil }
        setDecisions(choice.changes)
        return choice.doneMessage
    }

    /// Accept Suggestions is offered (in the menus and One-Handed Review) unless one of the keep buttons does exactly
    /// the same.
    func showsAcceptSuggestions(_ burst: CullBurstState) -> Bool {
        !CullKeepChoices.acceptIsRedundant(acceptChanges: suggestedChanges(burst), choices: keepChoices(burst))
    }

    /// Applies Keep Best `count` (one undoable step) and returns the Undo message, nil when it changed nothing.
    @discardableResult
    func keepBest(_ burst: CullBurstState, count: Int) -> String? {
        let changes = keepBestChanges(burst, count: count)
        guard !changes.isEmpty else { return nil }
        setDecisions(changes)
        return CullKeepChoice(kind: .best(count), changes: changes, isReady: true).doneMessage
    }
}
