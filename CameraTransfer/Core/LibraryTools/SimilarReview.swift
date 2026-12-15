import Foundation

// Similar Photos review (pure): your Keep / Reject decisions per photo, what the list and the main
// button say, and "Accept Suggestions in All Groups". The main button counts only photos you rejected;
// the only final action puts them in an album. Nothing here can delete anything.

/// A photo-review decision (a mark on a photo, not an operation status).
enum LTDecision: String, Codable, Hashable, Sendable {
    case undecided
    case keep
    case reject
}

/// The words of a review source's final step. Similar Photos only ever offers an album.
enum LTReviewFinalAction: Equatable, Sendable {
    /// "Add 42 to Review Album".
    case addRejectedToAlbum(count: Int, albumTitle: String)
    case notNow
}

/// What the shared review workspace (burst review in Cull) needs from a source of groups, so Similar
/// Photos can be opened in it once that workspace takes sources. Identifiers are Photos local
/// identifiers. Decisions are app decisions only: they change nothing in Photos.
@MainActor
protocol LTReviewSource: AnyObject {
    /// "Similar Photos".
    var reviewTitle: String { get }
    var reviewGroupIDs: [String] { get }
    /// Photos of a group, the suggested one first.
    func reviewItems(inGroup groupID: String) -> [String]
    func reviewSuggestion(inGroup groupID: String) -> String?
    /// Evidence-worded reason for the suggestion, saying what was analysed.
    func reviewReason(inGroup groupID: String) -> String
    func reviewDecision(for itemID: String) -> LTDecision
    func setReviewDecision(_ decision: LTDecision, for itemID: String)
    /// After the last group: never a delete.
    var reviewFinalActions: [LTReviewFinalAction] { get }
    func performReviewFinalAction(_ action: LTReviewFinalAction)
}

/// The review state of all groups (pure).
struct LTSimilarReview: Equatable, Sendable {
    var decisions: [String: LTDecision] = [:]

    func decision(_ id: String) -> LTDecision { decisions[id] ?? .undecided }

    mutating func set(_ decision: LTDecision, for id: String) {
        decisions[id] = decision == .undecided ? nil : decision
    }

    /// Every photo of the group has a decision.
    func isReviewed(_ group: LTDuplicateGroup) -> Bool {
        group.members.allSatisfy { decision($0) != .undecided }
    }

    func reviewedCount(_ groups: [LTDuplicateGroup]) -> Int { groups.filter(isReviewed).count }

    /// Photos you rejected, in group order: the only ones the main button adds.
    func rejected(_ groups: [LTDuplicateGroup]) -> [String] {
        groups.flatMap { $0.members.filter { decision($0) == .reject } }
    }

    func rejectedBytes(_ groups: [LTDuplicateGroup], assets: [String: LTAsset]) -> Int64 {
        rejected(groups).reduce(0) { $0 + max(0, assets[$1]?.bytes ?? 0) }
    }

    /// "Accept Suggestions in All Groups…": keep the suggested photo and every protected one, reject the
    /// others. Groups you already decided are left as they are.
    mutating func acceptSuggestions(_ groups: [LTDuplicateGroup]) {
        for group in groups where group.members.allSatisfy({ decision($0) == .undecided }) {
            for id in group.members {
                set(group.suggested.contains(id) ? .reject : .keep, for: id)
            }
        }
    }

    /// The light section header: "4 photos · 54 MB", "1 kept · 3 rejected", "1 kept · 2 undecided".
    func header(_ group: LTDuplicateGroup) -> String {
        let kept = group.members.filter { decision($0) == .keep }.count
        let rejected = group.members.filter { decision($0) == .reject }.count
        let open = group.members.count - kept - rejected
        if kept == 0 && rejected == 0 {
            let size = group.totalBytes > 0 ? " \u{00B7} \(LTFormat.bytes(group.totalBytes))" : ""
            return "\(LTFormat.photos(group.members.count))\(size)"
        }
        var parts: [String] = []
        if kept > 0 { parts.append("\(kept) kept") }
        if rejected > 0 { parts.append("\(rejected) rejected") }
        if open > 0 { parts.append("\(open) undecided") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// The line under the thumbnails: the suggestion before review, the outcome after.
    func line(_ group: LTDuplicateGroup) -> String {
        guard isReviewed(group) else { return LTSimilarWording.suggestion(group) }
        let kept = Set(group.members.filter { decision($0) == .keep })
        let protected = Set(group.protected.keys)
        if kept.subtracting(protected) == [group.keeper] { return "Your choice matches the suggestion." }
        return kept.count == 1 ? "You kept 1." : "You kept \(kept.count)."
    }

    /// "Reviewed 5 of 23 groups · 11 rejected".
    func progress(_ groups: [LTDuplicateGroup]) -> String {
        "Reviewed \(reviewedCount(groups)) of \(LTFormat.count(groups.count)) \(groups.count == 1 ? "group" : "groups") \u{00B7} \(LTFormat.count(rejected(groups).count)) rejected"
    }

    /// The main button: nothing reviewed → "Review 23 Groups"; something rejected → "Add 11 to Review
    /// Album"; never an accept-all.
    func mainButton(_ groups: [LTDuplicateGroup], albumTitle: String) -> String? {
        guard !groups.isEmpty else { return nil }
        let count = rejected(groups).count
        if count > 0 { return "Add \(LTFormat.count(count)) to \(albumTitle)" }
        let left = groups.count - reviewedCount(groups)
        guard left > 0 else { return nil }
        return left == 1 ? "Review 1 Group" : "Review \(LTFormat.count(left)) Groups"
    }

    /// The first group still to review.
    func nextGroup(_ groups: [LTDuplicateGroup], after id: String? = nil) -> LTDuplicateGroup? {
        let start = id.flatMap { current in groups.firstIndex { $0.id == current }.map { $0 + 1 } } ?? 0
        let ordered = Array(groups[min(start, groups.count)...]) + Array(groups[..<min(start, groups.count)])
        return ordered.first { !isReviewed($0) && $0.id != id }
    }
}

enum LTSimilarWording {
    /// "Suggested: largest in group (6000 × 4000), has the RAW. Judged from file details."
    static func suggestion(_ group: LTDuplicateGroup) -> String {
        if group.keeperChosen { return "You chose a different photo to suggest." }
        return "Suggested: \(group.keeperReason). Judged from file details; the photos were grouped by comparing previews."
    }
}
