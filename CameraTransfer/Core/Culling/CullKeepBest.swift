import Foundation

/// "Keep Best 1" / "Keep Best 2": one tap keeps the top frames of a burst by the existing rank and rejects
/// every other undecided frame. Unlike Accept Suggestions it does not also keep frames scored close
/// to the best (`CullConfig.keepMargin`), so a burst ends with exactly the keepers asked for (plus any you
/// kept or favorited yourself). Pure, so it can be tested with synthetic ids.
extension CullBulkDecisions {
    /// The burst's frames best first: the suggested picks in their order (a focus stack's result first, as
    /// `CullBurstState.picks`), then every other analysed frame by score. Frames not analysed yet (or that
    /// failed) are left out: there is nothing to rank them by. Ties keep the burst's order.
    static func rankOrder(frameIDs: [CullContentID], picks: [CullContentID],
                          scores: [CullContentID: Double],
                          suggestions: [CullContentID: CullSuggestion]) -> [CullContentID] {
        func analysed(_ id: CullContentID) -> Bool {
            guard let suggestion = suggestions[id] else { return false }
            return suggestion != .pending && suggestion != .failed
        }
        let members = Set(frameIDs)
        let head = picks.filter { members.contains($0) && analysed($0) }
        let headSet = Set(head)
        let position = Dictionary(frameIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let tail = frameIDs.filter { !headSet.contains($0) && analysed($0) }
            .sorted { lhs, rhs in
                let l = scores[lhs] ?? -.greatestFiniteMagnitude
                let r = scores[rhs] ?? -.greatestFiniteMagnitude
                if l != r { return l > r }
                return (position[lhs] ?? 0) < (position[rhs] ?? 0)
            }
        return head + tail
    }

    /// What "Keep Best `count`" changes. The `count` best frames you have not rejected (in `ranked` order)
    /// become keep; every other undecided ranked frame becomes reject. Frames you kept or rejected stay as
    /// they are, a favorite is never rejected, and frames not in `ranked` (not analysed) are not touched.
    /// Empty when nothing is ranked or `count` is below 1.
    static func keepBest(count: Int, ranked: [CullContentID],
                         decisions: [CullContentID: CullDecision],
                         favorites: Set<CullContentID> = []) -> [CullContentID: CullDecision] {
        guard count > 0, !ranked.isEmpty else { return [:] }
        let chosen = Set(ranked.filter { (decisions[$0] ?? .undecided) != .reject }.prefix(count))
        var changes: [CullContentID: CullDecision] = [:]
        for id in ranked where (decisions[id] ?? .undecided) == .undecided {
            if chosen.contains(id) {
                changes[id] = .keep
            } else if !favorites.contains(id) {
                changes[id] = .reject
            }
        }
        return changes
    }
}

/// When the Keep Best buttons show, and their words.
enum CullKeepBestRule {
    /// Keep Best `count` is offered for a burst of more than `count` frames (Keep Best 2 is hidden for a
    /// burst of 2, where it would reject nothing). Focus stacks and exposure brackets (both carried as
    /// `CullBurstState.stack`) keep their own Stack choices and Accept Suggestions, as today: no Keep Best there.
    static func isOffered(count: Int, frameCount: Int, isStack: Bool) -> Bool {
        count > 0 && !isStack && frameCount > count
    }

    /// How many frames you kept yourself that are not among the `count` best: Keep Best leaves them kept,
    /// so the button says so and its numbers add up to the burst.
    static func yours(count: Int, ranked: [CullContentID], frameIDs: [CullContentID],
                      decisions: [CullContentID: CullDecision]) -> Int {
        let chosen = Set(ranked.filter { (decisions[$0] ?? .undecided) != .reject }.prefix(max(count, 0)))
        return frameIDs.filter { decisions[$0] == .keep && !chosen.contains($0) }.count
    }

    /// "Keep Best 1 · rejects 23"; "Keep Best 1" when it rejects nothing (only analysed frames are
    /// counted, so the number is never more than it does). "Keep Best 1 · keeps 2, rejects 9" when you
    /// kept a frame yourself that is not the best: it stays kept as well, and the total says so.
    static func title(count: Int, setsAside: Int, isReady: Bool, yours: Int = 0) -> String {
        var base = "Keep Best \(count)"
        guard isReady else { return base }
        guard yours > 0 else { return setsAside > 0 ? base + " \u{00B7} rejects \(setsAside)" : base }
        base += " \u{00B7} keeps \(count + yours)"
        return setsAside > 0 ? base + ", rejects \(setsAside)" : base
    }

    /// Read aloud: "Keep the best photo and reject the other 23".
    static func accessibilityLabel(count: Int, setsAside: Int, yours: Int = 0) -> String {
        var keep = count == 1 ? "Keep the best photo" : "Keep the best \(count) photos"
        if yours > 0 { keep += yours == 1 ? " and the 1 you kept" : " and the \(yours) you kept" }
        guard setsAside > 0 else { return keep }
        return keep + " and reject the other \(setsAside == 1 ? "photo" : "\(setsAside)")"
    }

    /// The Undo message: "Kept the best photo, rejected 23".
    static func doneMessage(count: Int, kept: Int, setAside: Int) -> String {
        let keep = count == 1 ? "Kept the best photo" : "Kept the best \(count)"
        guard setAside > 0 else { return kept > 0 ? keep : "Nothing changed" }
        return keep + ", rejected \(setAside)"
    }
}
