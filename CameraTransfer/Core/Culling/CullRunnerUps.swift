import Foundation

// Explanations for kept frames that are not the burst's top pick (second and third choices, and frames
// the user kept). Built only from measured differences to the pick: subject sharpness, feature-print
// distance (how different the frame looks: pose or framing), capture-time difference, eye state, people
// smiling with eyes open, and whether the subject touches the frame edge. When nothing measured sets the
// frame apart, the text says so.

/// Measured differences between a kept frame and the burst's top pick.
struct CullRunnerUpFacts: Equatable, Sendable {
    /// 1 = second choice, 2 = third choice, more = "also kept".
    var choice: Int
    /// Subject sharpness of this frame / of the pick (nil when either was not measured).
    var sharpnessVsPick: Double?
    /// Feature-print distance to the pick (0...2; nil without feature prints).
    var distanceToPick: Double?
    /// Seconds after the pick (negative: before); nil without capture times.
    var secondsAfterPick: Double?
    var eye: EyeState?
    var pickEye: EyeState?
    /// People smiling with eyes open, here and in the pick (nil without faces).
    var smilingEyesOpen: Int?
    var pickSmilingEyesOpen: Int?
    var cutOff: Bool = false
    var pickCutOff: Bool = false
    /// Where sharpness was judged ("on the subject", "on the flower", "across the frame").
    var place: String = "on the subject"
}

enum CullRunnerUpExplainer {
    /// Distance above which the frame looks clearly different (pose or framing).
    static let differentLookDistance = 0.15
    /// Distance below which it is "almost identical" (at least the near-duplicate threshold).
    static func almostIdenticalDistance(_ config: CullConfig) -> Double {
        max(config.nearDuplicateDistance, 0.08)
    }
    /// Time gaps from this are mentioned ("a different moment 0.4 s later").
    static let momentGap = 0.2

    static func ordinal(_ choice: Int) -> String {
        switch choice {
        case 1: return "Second choice"
        case 2: return "Third choice"
        default: return "Also kept"
        }
    }

    /// "slightly softer on the subject than the pick", "as sharp on the subject as the pick", ...
    static func sharpnessPhrase(_ ratio: Double?, place: String = "on the subject") -> String? {
        guard let ratio, ratio.isFinite, ratio > 0 else { return nil }
        if ratio >= 1.03 { return "sharper \(place) than the pick" }
        if ratio >= 0.97 { return "as sharp \(place) as the pick" }
        if ratio >= 0.85 { return "slightly softer \(place) than the pick" }
        return "\(Int((ratio * 100).rounded()))% as sharp \(place) as the pick"
    }

    /// What measurably sets the frame apart from the pick, as short phrases.
    static func differences(_ facts: CullRunnerUpFacts, config: CullConfig) -> [String] {
        var result: [String] = []
        if facts.eye == .open && facts.pickEye != .open {
            result.append("eye open")
        }
        if let mine = facts.smilingEyesOpen, let pick = facts.pickSmilingEyesOpen, mine > pick {
            result.append("more people smiling with eyes open (\(mine) instead of \(pick))")
        }
        if facts.pickCutOff && !facts.cutOff {
            result.append("subject not cut off by the frame edge")
        }
        if let distance = facts.distanceToPick, distance >= differentLookDistance {
            result.append("a different pose or framing")
        }
        if let seconds = facts.secondsAfterPick, abs(seconds) >= momentGap {
            let value = String(format: "%.1f", abs(seconds))
            result.append("a different moment \(value) s \(seconds > 0 ? "later" : "earlier")")
        }
        return result
    }

    /// One sentence (two for frames the user kept against the suggestion).
    static func explanation(_ facts: CullRunnerUpFacts, config: CullConfig, keptByUser: Bool = false) -> String {
        let prefix = keptByUser ? "Kept by you. " : ""
        let sharpness = sharpnessPhrase(facts.sharpnessVsPick, place: facts.place)
        let differences = differences(facts, config: config)
        if !differences.isEmpty {
            let reasons = list(differences)
            if let sharpness {
                let joiner = (facts.sharpnessVsPick ?? 1) < 0.97 ? ", but " : ", with "
                return prefix + ordinal(facts.choice) + ": " + sharpness + joiner + reasons + "."
            }
            return prefix + ordinal(facts.choice) + ": " + reasons + "."
        }
        // Nothing measured sets it apart.
        let softness: String
        switch facts.sharpnessVsPick {
        case let ratio? where ratio >= 1.03: softness = "sharper on the subject, but ranked lower overall"
        case let ratio? where ratio >= 0.97: softness = "as sharp"
        case let ratio? where ratio >= 0.85: softness = "slightly softer"
        case let ratio?: softness = "\(Int((ratio * 100).rounded()))% as sharp"
        case nil: softness = "no sharpness difference measured"
        }
        if let distance = facts.distanceToPick, distance < almostIdenticalDistance(config) * 1.5 {
            return prefix + "Kept as a backup: almost identical to the pick, \(softness)."
        }
        return prefix + "Kept as a backup: nothing measured sets it apart from the pick (\(softness))."
    }

    /// "a, b and c".
    static func list(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
    }

    /// Facts for `id` against `pick` from the analysis.
    static func facts(id: CullContentID, pick: CullContentID, choice: Int,
                      analyses: [CullContentID: FrameAnalysis],
                      ranks: [CullContentID: FrameRank],
                      dates: [CullContentID: Date]) -> CullRunnerUpFacts {
        let mine = analyses[id]
        let theirs = analyses[pick]
        var facts = CullRunnerUpFacts(choice: choice)
        if let a = mine?.subjectSharpness, let b = theirs?.subjectSharpness, a > 0, b > 0 {
            facts.sharpnessVsPick = a / b
        }
        if let a = mine?.featurePrint, let b = theirs?.featurePrint {
            facts.distanceToPick = FeaturePrintMath.distance(a, b)
        }
        if let a = dates[id], let b = dates[pick] {
            facts.secondsAfterPick = a.timeIntervalSince(b)
        }
        facts.eye = ranks[id]?.eye
        facts.pickEye = ranks[pick]?.eye
        facts.smilingEyesOpen = ranks[id]?.why.people?.smilingEyesOpen
        facts.pickSmilingEyesOpen = ranks[pick]?.why.people?.smilingEyesOpen
        if let words = ranks[id]?.why.words { facts.place = words.place }
        if ranks[id]?.why.kind?.kind.isScene == true {
            // Scenes: whole-frame detail, and no subject to cut off.
            if let a = mine?.scene?.frameDetail, let b = theirs?.scene?.frameDetail, a > 0, b > 0 {
                facts.sharpnessVsPick = a / b
            }
        } else {
            facts.cutOff = mine?.subjectTouchesEdge ?? false
            facts.pickCutOff = theirs?.subjectTouchesEdge ?? false
        }
        return facts
    }

    /// Explanation for every kept frame of a burst other than its top pick (kept = marked keep, or
    /// undecided and suggested as a keeper). Focus-stack frames keep their stack explanation.
    static func captions(frameIDs: [CullContentID],
                         picks: [CullContentID],
                         decisions: [CullContentID: CullDecision],
                         analyses: [CullContentID: FrameAnalysis],
                         ranks: [CullContentID: FrameRank],
                         dates: [CullContentID: Date],
                         config: CullConfig) -> [CullContentID: String] {
        guard let top = picks.first ?? frameIDs.max(by: { (ranks[$0]?.score ?? -10) < (ranks[$1]?.score ?? -10) }) else { return [:] }
        func suggestedKeep(_ id: CullContentID) -> Bool {
            let suggestion = ranks[id]?.suggestion
            return suggestion == .best || suggestion == .keep
        }
        func kept(_ id: CullContentID) -> Bool {
            switch decisions[id] {
            case .keep?: return true
            case .reject?: return false
            default: return suggestedKeep(id)
            }
        }
        let ordered = frameIDs.filter { $0 != top && kept($0) && ranks[$0]?.why.stack == nil }
            .sorted { lhs, rhs in
                let l = picks.firstIndex(of: lhs) ?? Int.max
                let r = picks.firstIndex(of: rhs) ?? Int.max
                if l != r { return l < r }
                return (ranks[lhs]?.score ?? 0) > (ranks[rhs]?.score ?? 0)
            }
        var result: [CullContentID: String] = [:]
        for (index, id) in ordered.enumerated() {
            let facts = facts(id: id, pick: top, choice: index + 1, analyses: analyses, ranks: ranks, dates: dates)
            result[id] = explanation(facts, config: config, keptByUser: decisions[id] == .keep && !suggestedKeep(id))
        }
        return result
    }
}

/// "Reject whole burst" (pure): the decisions it records and how fully rejected bursts are counted.
enum CullWholeBurst {
    /// Every frame rejected (one undoable change in the session).
    static func rejectAll(_ frameIDs: [CullContentID]) -> [CullContentID: CullDecision] {
        Dictionary(frameIDs.map { ($0, CullDecision.reject) }, uniquingKeysWith: { first, _ in first })
    }

    static func isFullyRejected(_ frameIDs: [CullContentID], decisions: [CullContentID: CullDecision]) -> Bool {
        !frameIDs.isEmpty && frameIDs.allSatisfy { decisions[$0] == .reject }
    }

    /// Bursts of two or more frames whose every frame is rejected.
    static func fullyRejectedCount(_ bursts: [[CullContentID]], decisions: [CullContentID: CullDecision]) -> Int {
        bursts.filter { $0.count > 1 && isFullyRejected($0, decisions: decisions) }.count
    }

    /// "3 bursts rejected entirely".
    static func summary(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 burst rejected entirely" : "\(count) bursts rejected entirely"
    }
}

/// What a frame shows: the effective decision first (the user's decision always wins over the
/// machine's suggestion), the suggestion only while the frame is undecided.
enum CullFrameMark: Equatable, Sendable {
    case keptByYou
    case rejectedByYou
    case suggestedBest
    case suggestedKeep
    case suggestedReject
    case none

    static func of(suggestion: CullSuggestion?, decision: CullDecision) -> CullFrameMark {
        switch decision {
        case .keep: return .keptByYou
        case .reject: return .rejectedByYou
        case .undecided: break
        }
        switch suggestion {
        case .best?: return .suggestedBest
        case .keep?: return .suggestedKeep
        case .nearDuplicate?, .stackExtra?, .soft?, .unusable?: return .suggestedReject
        case .pending?, .failed?, nil: return .none
        }
    }

    /// SF Symbol: filled for your decisions, outlined for suggestions; X for reject, check for keep.
    var symbol: String? {
        switch self {
        case .keptByYou: return "checkmark.circle.fill"
        case .rejectedByYou: return "xmark.circle.fill"
        case .suggestedBest: return "star.circle"
        case .suggestedKeep: return "checkmark.circle"
        case .suggestedReject: return "xmark.circle"
        case .none: return nil
        }
    }

    var isUserDecision: Bool { self == .keptByYou || self == .rejectedByYou }

    var isKeep: Bool { self == .keptByYou || self == .suggestedBest || self == .suggestedKeep }

    var label: String {
        switch self {
        case .keptByYou: return "Kept by you"
        case .rejectedByYou: return "Rejected by you"
        case .suggestedBest: return "Suggested best pick"
        case .suggestedKeep: return "Suggested keep"
        case .suggestedReject: return "Suggested reject"
        case .none: return "Undecided"
        }
    }

    /// For the legend in the tuning sheet.
    static let legend: [CullFrameMark] = [.keptByYou, .rejectedByYou, .suggestedBest, .suggestedKeep, .suggestedReject]
}

/// Bulk actions never change a frame the user already decided.
enum CullBulkDecisions {
    /// "Reject the rest": undecided picks become keep, every other undecided analysed frame reject.
    /// Frames already kept or rejected stay as they are.
    static func rejectRest(frameIDs: [CullContentID], picks: [CullContentID],
                           suggestions: [CullContentID: CullSuggestion],
                           decisions: [CullContentID: CullDecision]) -> [CullContentID: CullDecision] {
        let pickSet = Set(picks)
        var changes: [CullContentID: CullDecision] = [:]
        for id in frameIDs where (decisions[id] ?? .undecided) == .undecided {
            guard let suggestion = suggestions[id], suggestion != .pending, suggestion != .failed else { continue }
            changes[id] = pickSet.contains(id) ? .keep : .reject
        }
        return changes
    }

    /// "Accept suggestions" for undecided frames only.
    static func acceptSuggestions(frameIDs: [CullContentID], suggestions: [CullContentID: CullSuggestion],
                                  decisions: [CullContentID: CullDecision]) -> [CullContentID: CullDecision] {
        var changes: [CullContentID: CullDecision] = [:]
        for id in frameIDs where (decisions[id] ?? .undecided) == .undecided {
            guard let decision = suggestions[id]?.suggestedDecision, decision != .undecided else { continue }
            changes[id] = decision
        }
        return changes
    }

    /// "Reject the Other N": once the person has kept frames of a burst themselves, every frame they
    /// have not decided becomes reject, suggested picks and keep candidates included. Kept and rejected
    /// frames stay as they are, and a favorite is never rejected. Empty when nothing was kept.
    static func keepOnlyKept(frameIDs: [CullContentID], decisions: [CullContentID: CullDecision],
                             favorites: Set<CullContentID> = []) -> [CullContentID: CullDecision] {
        guard frameIDs.contains(where: { decisions[$0] == .keep }) else { return [:] }
        var changes: [CullContentID: CullDecision] = [:]
        for id in frameIDs where (decisions[id] ?? .undecided) == .undecided && !favorites.contains(id) {
            changes[id] = .reject
        }
        return changes
    }

    /// Frames the user kept that are not picks (they survive "Reject the rest").
    static func manualKeeps(frameIDs: [CullContentID], picks: [CullContentID], decisions: [CullContentID: CullDecision]) -> Int {
        let pickSet = Set(picks)
        return frameIDs.filter { decisions[$0] == .keep && !pickSet.contains($0) }.count
    }

    /// "Reject the rest (keeps your 3 manual keeps)" / "Reject all but picks".
    static func rejectRestTitle(manualKeeps: Int) -> String {
        switch manualKeeps {
        case 0: return "Reject all but picks"
        case 1: return "Reject the rest (keeps your manual keep)"
        default: return "Reject the rest (keeps your \(manualKeeps) manual keeps)"
        }
    }
}
