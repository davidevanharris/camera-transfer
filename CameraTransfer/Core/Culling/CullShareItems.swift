import Foundation

// Cull's shares (Finish, Best of Day, Family Picks) go through the same sharing flow as Best Photos
// (`ShareFlowView`: where to, Review Before Sharing, caption drafts). This maps the shots to what that
// flow shares. Pure: no PhotoKit, no files read.

/// Whether a share may fetch an original from iCloud: only a share started from Cull, and only while
/// Cull's "allow iCloud download" setting is on (as the share sheet before it). Otherwise a photo that
/// is not on this device is reported as "not on this device". Pure.
enum CullShareNetworkRule {
    static func allowsNetwork(fromCull: Bool, setting: Bool) -> Bool {
        fromCull && setting
    }
}

enum CullShareItems {
    /// One shot as a share item: a Photos shot is its asset (the primary one; a separately added RAW of
    /// the same shot is not shared twice); a card, folder or Library shot is its JPEG / HEIF file (the RAW
    /// only when there is nothing else). Nil when the shot has neither.
    static func item(for shot: CullItem) -> ShareItem? {
        if let asset = shot.allAssetIdentifiers.first {
            return .asset(asset, isVideo: false)
        }
        if let file = CullSharePlanner.shareFile(for: shot) {
            return .file(file.url, isVideo: false)
        }
        return nil
    }

    /// The shots in order, each once; ids the session no longer has are skipped.
    static func items(for ids: [CullContentID], lookup: (CullContentID) -> CullItem?) -> [ShareItem] {
        var seen = Set<String>()
        var result: [ShareItem] = []
        for id in ids {
            guard let shot = lookup(id), let item = item(for: shot), seen.insert(item.id).inserted else { continue }
            result.append(item)
        }
        return result
    }

    /// Facts for Caption Drafts from what the session already knows (the earliest capture date and the
    /// count). No new analysis: scenes and wildlife stay empty.
    static func captionFacts(for ids: [CullContentID], lookup: (CullContentID) -> CullItem?) -> CaptionFacts? {
        let shots = ids.compactMap(lookup)
        guard !shots.isEmpty else { return nil }
        var facts = CaptionFacts()
        facts.date = shots.compactMap(\.captureDate).min()
        facts.photos = items(for: ids, lookup: lookup).count
        return facts.photos > 0 ? facts : nil
    }
}

/// Wording of Finish's share buttons.
enum CullShareWording {
    /// "Share 1 Favorite…" / "Share 12 Favorites…"
    static func favorites(_ count: Int) -> String {
        count == 1 ? "Share 1 Favorite\u{2026}" : "Share \(count) Favorites\u{2026}"
    }

    /// "Share 1 Kept…" / "Share 42 Kept…"
    static func kept(_ count: Int) -> String {
        "Share \(count) Kept\u{2026}"
    }
}
