import Foundation

extension CullKeepBestRule {
    /// Keep Best `count` for this burst. Never for a focus stack or an exposure bracket: both are handled
    /// as a set (`burst.stack`) with their own keep choice, not ranked as a burst.
    static func isOffered(count: Int, burst: CullBurstState) -> Bool {
        isOffered(count: count, frameCount: burst.count, isStack: burst.stack != nil)
    }
}

/// "Keep Best 1" / "Keep Best 2" (see `CullBulkDecisions.keepBest`). One undoable change, like the other
/// bulk actions; ranking and analysis are not touched.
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

    /// How many frames Keep Best `count` keeps and sets aside.
    /// `yours`: frames you kept yourself that are not among the best `count`, and stay kept.
    func keepBestCounts(_ burst: CullBurstState, count: Int) -> (keep: Int, setAside: Int, yours: Int) {
        let changes = keepBestChanges(burst, count: count)
        let ranked = CullBulkDecisions.rankOrder(frameIDs: burst.frameIDs, picks: burst.picks,
                                                 scores: burst.ranks.mapValues(\.score),
                                                 suggestions: burst.ranks.mapValues(\.suggestion))
        let yours = changes.isEmpty ? 0 : CullKeepBestRule.yours(count: count, ranked: ranked, frameIDs: burst.frameIDs, decisions: decisions)
        return (changes.values.filter { $0 == .keep }.count, changes.values.filter { $0 == .reject }.count, yours)
    }

    /// Applies Keep Best `count` (one undoable step) and returns the Undo message, nil when it changed nothing.
    @discardableResult
    func keepBest(_ burst: CullBurstState, count: Int) -> String? {
        let changes = keepBestChanges(burst, count: count)
        guard !changes.isEmpty else { return nil }
        let kept = changes.values.filter { $0 == .keep }.count
        let setAside = changes.values.filter { $0 == .reject }.count
        setDecisions(changes)
        return CullKeepBestRule.doneMessage(count: count, kept: kept, setAside: setAside)
    }
}
