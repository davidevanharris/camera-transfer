import Foundation

/// Shots decided on in an earlier Cull session (on this card, folder or Photos range, or on the same
/// files somewhere else): kept, rejected, or left undecided in a burst the person finished. When the
/// same source is opened again their bursts are "Reviewed earlier", not offered as new to review.
enum CullReviewedEarlier {
    /// Leaving a burst counts as finishing it only when something in it was decided: a burst that was
    /// only looked at stays new.
    static func wasStarted(decisions: [CullDecision]) -> Bool {
        decisions.contains { $0 != .undecided }
    }

    /// Ids of the shots of `items` decided on before this session: a decision Cull still holds for the
    /// shot, or the per-file record (any of its files; Photos shots by asset, else by their files' name
    /// and capture time).
    static func items(_ items: [CullItem], decisions: [CullContentID: CullDecision], index: ReviewHistoryIndex?) -> Set<CullContentID> {
        var result: Set<CullContentID> = []
        for item in items {
            if let decision = decisions[item.id], decision != .undecided {
                result.insert(item.id)
                continue
            }
            guard let index, !index.isEmpty else { continue }
            if verdict(for: item, index: index) != nil { result.insert(item.id) }
        }
        return result
    }

    /// The earlier verdict for one shot, from the per-file record.
    static func verdict(for item: CullItem, index: ReviewHistoryIndex) -> ReviewVerdict? {
        if item.files.isEmpty {
            var verdicts: [ReviewVerdict] = []
            for asset in item.allAssetIdentifiers {
                if let verdict = index.verdict(assetIdentifier: asset, stem: item.name, captureDate: item.captureDate) {
                    verdicts.append(verdict)
                }
            }
            if item.allAssetIdentifiers.isEmpty,
               let verdict = index.verdict(assetIdentifier: nil, stem: item.name, captureDate: item.captureDate) {
                verdicts.append(verdict)
            }
            return ReviewHistoryIndex.strongest(verdicts)
        }
        let verdicts = item.files.compactMap { file in
            index.verdict(for: ContentIdentity(filename: file.filename, size: file.size, captureDate: item.captureDate,
                                               path: file.relativePath, modified: file.modified))
        }
        return ReviewHistoryIndex.strongest(verdicts)
    }

    /// A burst is reviewed earlier when every frame was decided on before (and the person has not
    /// opened it again this session).
    static func isReviewedEarlier(frameIDs: [CullContentID], earlier: Set<CullContentID>, reopened: Set<CullContentID>) -> Bool {
        guard !frameIDs.isEmpty else { return false }
        return frameIDs.allSatisfy { earlier.contains($0) && !reopened.contains($0) }
    }

    /// "Reviewed earlier · 2 kept · 6 rejected" (the burst list's status line).
    static func statusLine(kept: Int, rejected: Int) -> String {
        var parts = ["Reviewed earlier"]
        if kept > 0 || rejected > 0 {
            parts.append("\(kept) kept")
            parts.append("\(rejected) rejected")
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}
