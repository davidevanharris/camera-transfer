import Foundation

/// Keeps the review on a burst the person can see. When grouping changes during analysis (a burst is
/// split because the scene changed, or merged), the selected id can end up naming a group that is now
/// a hidden single photo; the review would then show a "burst" of one frame. Pure, so it is tested.
enum CullSelection {
    /// - Parameters:
    ///   - selected: the selected burst id (a burst's id is its first frame).
    ///   - bursts: every group, in order, with its frames.
    ///   - visible: ids of the groups the review shows.
    static func resolve(_ selected: CullContentID?, bursts: [(id: CullContentID, frames: [CullContentID])],
                        visible: Set<CullContentID>) -> CullContentID? {
        guard let selected else { return nil }
        if visible.contains(selected) { return selected }
        // The visible group that now holds the selected frame.
        if let holder = bursts.first(where: { visible.contains($0.id) && $0.frames.contains(selected) }) {
            return holder.id
        }
        // Otherwise the next visible group after where the selection was.
        guard let position = bursts.firstIndex(where: { $0.id == selected || $0.frames.contains(selected) }) else {
            return bursts.first { visible.contains($0.id) }?.id
        }
        return bursts[position...].first { visible.contains($0.id) }?.id
            ?? bursts[..<position].last { visible.contains($0.id) }?.id
    }
}
