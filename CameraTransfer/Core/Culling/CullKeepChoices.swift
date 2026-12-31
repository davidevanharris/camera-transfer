import Foundation

// The keep buttons under the photo in Burst Review and One-Handed Review. "Best" is the app's ranking; "Your" is the
// frames you kept by hand. Pure, so the titles, the numbers and the changes can be tested together.
//
// You have kept no frame of the burst by hand:
//   "Keep Best 1"  rejects the other 9        "Keep Best 2"  rejects the other 8
// You have kept K frames by hand (kept by you, whether or not they are also the app's picks):
//   "Keep Your K"  rejects the other R        "Keep Your K + Best 1"  keeps K+1, rejects R   (and + Best 2)
// "Best M" there is always M frames in addition to yours, so the title's numbers add up to "keeps", and
// keeps + rejects + frames already rejected = the burst. Every number is counted from the change itself.

/// One keep button: what it is, the decisions it makes, and its words.
struct CullKeepChoice: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The `count` best frames (no frame kept by hand yet).
        case best(Int)
        /// Only the frames you kept.
        case yours(kept: Int)
        /// Yours and the `best` best frames you have not decided.
        case yoursPlusBest(kept: Int, best: Int)
    }

    let kind: Kind
    /// Decisions it makes (only frames you have not decided).
    let changes: [CullContentID: CullDecision]
    /// The burst is analysed: without that the numbers are not known and the button waits ("Analyzing…").
    let isReady: Bool

    var newKeeps: Int { changes.values.filter { $0 == .keep }.count }
    var rejects: Int { changes.values.filter { $0 == .reject }.count }

    /// Frames kept when it is done: yours plus the new keeps.
    var keeps: Int {
        switch kind {
        case .best: return newKeeps
        case .yours(let kept): return kept
        case .yoursPlusBest(let kept, _): return kept + newKeeps
        }
    }

    var title: String {
        switch kind {
        case .best(let count): return "Keep Best \(count)"
        case .yours(let kept): return "Keep Your \(kept)"
        case .yoursPlusBest(let kept, let best): return "Keep Your \(kept) + Best \(best)"
        }
    }

    /// The small line under the title, in lower case: "rejects the other 9", "keeps 3, rejects 7". nil before the
    /// burst is analysed, and when there is nothing to say.
    var secondLine: String? {
        guard isReady else { return nil }
        switch kind {
        case .best, .yours:
            return rejects > 0 ? "rejects the other \(rejects)" : nil
        case .yoursPlusBest:
            return rejects > 0 ? "keeps \(keeps), rejects \(rejects)" : "keeps \(keeps)"
        }
    }

    /// Read aloud, as a sentence.
    var accessibilityLabel: String {
        let keep: String
        switch kind {
        case .best(let count):
            keep = count == 1 ? "Keep the best photo" : "Keep the best \(count) photos"
        case .yours(let kept):
            keep = kept == 1 ? "Keep the photo you kept" : "Keep the \(kept) photos you kept"
        case .yoursPlusBest(let kept, let best):
            let yours = kept == 1 ? "the photo you kept" : "the \(kept) photos you kept"
            let more = best == 1 ? "the best other photo" : "the best \(best) other photos"
            keep = "Keep \(yours) and \(more), \(keeps) in all"
        }
        guard isReady else { return keep + ". Available once this burst is analyzed." }
        guard rejects > 0 else { return keep + "." }
        return keep + ", and reject the other " + (rejects == 1 ? "photo." : "\(rejects).")
    }

    /// The Undo message: "Kept your 1 and the best 1, rejected 8".
    var doneMessage: String {
        guard !changes.isEmpty else { return "Nothing changed" }
        let keep: String
        switch kind {
        case .best(let count): keep = "Kept the best \(count)"
        case .yours(let kept): keep = "Kept your \(kept)"
        case .yoursPlusBest(let kept, let best): keep = "Kept your \(kept) and the best \(best)"
        }
        return rejects > 0 ? keep + ", rejected \(rejects)" : keep
    }
}

enum CullKeepChoices {
    /// Never more buttons than this.
    static let maximum = 3

    /// The buttons for a burst, in order.
    /// - Parameters:
    ///   - ranked: analysed frames best first (`CullBulkDecisions.rankOrder`).
    ///   - guardBest: applied to Keep Best's changes (the only burst of its species is never rejected whole).
    static func plan(frameIDs: [CullContentID], ranked: [CullContentID],
                     decisions: [CullContentID: CullDecision], favorites: Set<CullContentID>,
                     isStack: Bool, isReady: Bool,
                     guardBest: ([CullContentID: CullDecision]) -> [CullContentID: CullDecision] = { $0 }) -> [CullKeepChoice] {
        let yours = frameIDs.filter { decisions[$0] == .keep }
        guard !yours.isEmpty else {
            var best: [CullKeepChoice] = []
            for count in [1, 2] where CullKeepBestRule.isOffered(count: count, frameCount: frameIDs.count, isStack: isStack) {
                let changes = isReady ? guardBest(CullBulkDecisions.keepBest(count: count, ranked: ranked, decisions: decisions,
                                                                              favorites: favorites)) : [:]
                // Keep Best 2 that would do what Keep Best 1 does (one frame left to keep) is not offered.
                if isReady, let previous = best.last, previous.changes == changes { continue }
                best.append(CullKeepChoice(kind: .best(count), changes: changes, isReady: isReady))
            }
            return best
        }
        // Your K: every frame you have not decided is rejected (as "Reject the Other N" did).
        let rejectRest = CullBulkDecisions.keepOnlyKept(frameIDs: frameIDs, decisions: decisions, favorites: favorites)
        guard !rejectRest.isEmpty else { return [] }
        var result = [CullKeepChoice(kind: .yours(kept: yours.count), changes: rejectRest, isReady: true)]
        guard isReady, !isStack else { return result }
        // Your K + Best M: the M best frames you have not decided are kept as well.
        let candidates = ranked.filter { (decisions[$0] ?? .undecided) == .undecided && rejectRest[$0] != nil }
        for best in 1...2 where candidates.count >= best && result.count < maximum {
            var changes = rejectRest
            for id in candidates.prefix(best) { changes[id] = .keep }
            let choice = CullKeepChoice(kind: .yoursPlusBest(kept: yours.count, best: best), changes: changes, isReady: true)
            guard choice.changes != result.last?.changes else { continue }
            result.append(choice)
        }
        return result
    }

    /// Accept Suggestions is hidden where it would make exactly the same changes as one of the buttons.
    static func acceptIsRedundant(acceptChanges: [CullContentID: CullDecision], choices: [CullKeepChoice]) -> Bool {
        !acceptChanges.isEmpty && choices.contains { $0.changes == acceptChanges }
    }
}

/// The frame's marks in the filmstrip and on the large photo: your decision, and the app's pick beside it when a
/// frame you kept is also the app's pick (so a choice that matched the suggestion shows as both).
extension CullFrameMark {
    static func marks(suggestion: CullSuggestion?, decision: CullDecision) -> [CullFrameMark] {
        let mark = of(suggestion: suggestion, decision: decision)
        if mark == .keptByYou, suggestion == .best { return [.keptByYou, .suggestedBest] }
        return [mark]
    }
}
