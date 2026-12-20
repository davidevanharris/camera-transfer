import Foundation
import Photos

// "Show in All Photos": iOS gives an app no way to open Apple Photos at one photo, so this app shows
// the same thing itself: the library in time order around one photo. Read only; nothing leaves the device.

/// The window of the library around one photo, in time order (oldest first).
enum NearbyPhotosOrder {
    /// `before`: the photos taken before the target, newest first (as fetched). `after`: the photos
    /// taken at or after it, oldest first, which normally includes the target itself. The target is
    /// never listed twice and is always in the result.
    static func merge(before: [String], target: String, after: [String]) -> [String] {
        var seen: Set<String> = [target]
        var earlier: [String] = []
        for id in before.reversed() where seen.insert(id).inserted { earlier.append(id) }
        var later: [String] = []
        for id in after where seen.insert(id).inserted { later.append(id) }
        return earlier + [target] + later
    }

    /// "12 before, 30 after" for the screen's footer; "No other photos near this one" when alone.
    static func summary(ids: [String], target: String) -> String {
        guard let index = ids.firstIndex(of: target) else { return "" }
        let before = index
        let after = ids.count - index - 1
        if before == 0 && after == 0 { return "No other photos near this one." }
        return "\(before) before, \(after) after, by the time each was taken."
    }
}

enum NearbyPhotos {
    /// How many photos are shown on each side.
    static let perSide = 60

    /// The identifiers of the photos and videos around `identifier`, oldest first, or nil when the
    /// item is not in the library (deleted) or has no date. Blocking: call off the main thread.
    static func identifiers(around identifier: String, perSide: Int = NearbyPhotos.perSide) -> [String]? {
        guard let target = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
              let date = target.creationDate else { return nil }
        func fetch(_ format: String, ascending: Bool) -> [String] {
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: format, date as NSDate)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: ascending)]
            options.fetchLimit = perSide + 1
            var ids: [String] = []
            PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in ids.append(asset.localIdentifier) }
            return ids
        }
        let before = fetch("creationDate < %@", ascending: false)
        let after = fetch("creationDate >= %@", ascending: true)
        return NearbyPhotosOrder.merge(before: Array(before.prefix(perSide)), target: identifier, after: after)
    }
}
