import Foundation

/// Burst Review's filmstrip size. Pure, so the rule is tested without a screen. (How the strip scrolls and
/// which frame it shows is `PhotoStripGeometry` and `PhotoStripSync`.)
enum CullFilmstripRule {
    /// Thumbnail height in Burst Review's strip for a review area of this size: 56 pt on a phone (and in any
    /// short area, such as a phone in landscape), 72 pt from 600 pt wide, 88 pt from 900 pt wide (a large
    /// iPad), so the frames are big enough to compare at a glance.
    static func thumbSize(width: Double, height: Double) -> Double {
        guard height >= 600 else { return 56 }
        if width >= 900 { return 88 }
        if width >= 600 { return 72 }
        return 56
    }
}
