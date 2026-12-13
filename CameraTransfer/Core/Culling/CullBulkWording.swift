import Foundation

/// Words for the per-burst bulk action, with its numbers, so it never reads as "everything".
enum CullBulkWording {
    /// "Accept: Keep 3, Reject 9"; "Suggestions Accepted" when there is nothing left to change.
    static func acceptTitle(_ counts: (keep: Int, reject: Int)) -> String {
        if counts.keep == 0 && counts.reject == 0 { return "Suggestions Accepted" }
        var parts: [String] = []
        if counts.keep > 0 { parts.append("Keep \(counts.keep)") }
        if counts.reject > 0 { parts.append("Reject \(counts.reject)") }
        return "Accept: " + parts.joined(separator: ", ")
    }
}
