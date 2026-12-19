import CoreGraphics
import Foundation

// What decides whether a tile or a day of tiles must be drawn again. Neither includes progress, a count of
// analysed photos or anything else that changes with every analysis step, so scrolling the results while
// photos are still being analysed does not redraw them. Pure and unit-tested.

struct BestPhotosTileKey: Equatable {
    var id: CullContentID
    var side: CGFloat
    /// A favorite before this run (the quiet caption).
    var earlierFavorite: Bool
}

struct BestPhotosDayKey: Equatable {
    var day: BestPhotosPlan.Day
    /// Only the photos of this day that were favorites before the run.
    var earlier: Set<CullContentID>
    var reason: String?
}

/// The saved picks of a reopened run against what the library has now.
enum BestPhotosRunPicks {
    /// The saved picks that are still there, in their order, and how many are gone.
    static func resolve(_ saved: [CullContentID], isPresent: (CullContentID) -> Bool) -> (shown: [CullContentID], missing: Int) {
        let shown = saved.filter(isPresent)
        return (shown, saved.count - shown.count)
    }
}
