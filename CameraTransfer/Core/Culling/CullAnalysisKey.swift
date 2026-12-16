import Foundation

/// Keys of the analysis cache for Photos assets and for files.
///
/// A result belongs to what the pixels are. A Photos asset's modification date also moves when the app
/// (or anyone) sets a Favorite, a star rating, a keyword, a capture time or a location, none of which
/// changes the pixels. So an asset without adjustments is keyed by its local identifier alone; an asset
/// with adjustments (an edit, a crop, a filter) adds the modification stamp, so a new edit is analysed
/// again. The first format ("P|id|stamp") is still read, and a hit under it is stored under the new key.
enum CullAnalysisKey {
    /// "P2|<id>" or, for an adjusted asset, "P2|<id>|<modification stamp>".
    static func photos(identifier: String, modified: Date?, hasAdjustments: Bool) -> String {
        hasAdjustments ? "P2|\(identifier)|\(stamp(modified))" : "P2|\(identifier)"
    }

    /// The format before the pixels-only key: "P|<id>|<modification stamp>" for every asset.
    static func photosLegacy(identifier: String, modified: Date?) -> String {
        "P|\(identifier)|\(stamp(modified))"
    }

    /// Milliseconds since 1970, or "-" when the asset has no modification date.
    static func stamp(_ date: Date?) -> String {
        date.map { String(Int64($0.timeIntervalSince1970 * 1000)) } ?? "-"
    }
}

extension CullMetadataCache {
    /// Key by where the file sits on its card or folder, not by the absolute path: the mount path of a
    /// card or the app's container path changes between connections and installs.
    static func key(volume: String, relativePath: String, size: Int64, modified: Date) -> String {
        "M2|\(volume)|\(relativePath)|\(size)|\(Int64(modified.timeIntervalSince1970.rounded(.down)))"
    }
}
