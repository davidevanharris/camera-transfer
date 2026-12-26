import Foundation

/// How Burst Review shares its column between the photo and the controls. Pure, so the split is tested without a
/// screen. The photo comes first: it takes every point the controls do not need; the text block under it is capped
/// (it scrolls past the cap), and the filmstrip and decisions sit at the bottom at their own height.
enum CullReviewLayout {
    /// Height of the open Close-ups strip (88 pt crops, a caption line, padding), at the default text size.
    static let closeUpsStrip = 118.0
    /// The text block (name, facts, flags, reason, view tools, the Close-ups row) is capped at this share of the
    /// column (more at accessibility sizes, where it scrolls sooner otherwise) ...
    static let detailsShare = 0.18
    /// A narrow column (a phone, iPad split view) wraps the same text onto more lines.
    static let detailsShareNarrow = 0.26
    static let detailsShareAccessibility = 0.3
    /// ... and never below this many points.
    static let detailsMinimum = 96.0

    /// The most height the text block may take before it scrolls.
    static func detailsMaxHeight(columnHeight: Double, sizeIndex: Int, closeUpsExpanded: Bool, columnWidth: Double = 1000) -> Double {
        let share = ControlLayout.isAccessibilitySize(sizeIndex) ? detailsShareAccessibility
            : (columnWidth < 700 ? detailsShareNarrow : detailsShare)
        let strip = closeUpsExpanded ? closeUpsStrip * min(1.6, ControlLayout.textScale(sizeIndex: sizeIndex)) : 0
        return max(detailsMinimum, columnHeight * share) + strip
    }

    /// The bottom controls share one row (Keep / Reject, Keep Best and a Burst Actions menu) and the filmstrip uses
    /// its small size when the column is wide and short: an iPad in landscape, where every row taken from the photo
    /// shows.
    static func compactBottom(columnWidth: Double, columnHeight: Double, sizeIndex: Int) -> Bool {
        columnWidth >= 700 && columnHeight < 900 && !ControlLayout.isAccessibilitySize(sizeIndex)
    }

    /// Approximate height of the filmstrip and decisions at this size (for the split; the screen uses the real
    /// heights): the strip with its padding, the Keep / Reject bar, Keep Best and the burst actions (one row when
    /// `compactBottom`), scaled with the text.
    static func bottomHeight(columnWidth: Double, columnHeight: Double, sizeIndex: Int) -> Double {
        let compact = compactBottom(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex)
        let strip = filmstripThumb(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex) + 16
        let scale = min(2.0, ControlLayout.textScale(sizeIndex: sizeIndex))
        let decisions = 68.0
        let rows = compact ? 0 : 100.0
        return strip + decisions + rows * scale + 16
    }

    /// The filmstrip's thumbnail height: `CullFilmstripRule`, small in a compact bottom.
    static func filmstripThumb(columnWidth: Double, columnHeight: Double, sizeIndex: Int) -> Double {
        compactBottom(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex)
            ? 56 : CullFilmstripRule.thumbSize(width: columnWidth, height: columnHeight)
    }

    /// Approximate natural height of the text block at this size (name, two fact lines, a flag, a two-line reason,
    /// the view tools beside or under it, the Close-ups row).
    static func detailsNaturalHeight(columnWidth: Double, sizeIndex: Int, closeUpsExpanded: Bool) -> Double {
        let scale = ControlLayout.textScale(sizeIndex: sizeIndex)
        let text = (20 + 18 + 18 + 2 * 18) * scale + 16
        let tools: Double = columnWidth >= 700 ? 0 : 52
        let closeUps = 44 * scale + (closeUpsExpanded ? closeUpsStrip * min(1.6, scale) : 0)
        return text + tools + closeUps
    }

    /// The photo's height in a column of this size: everything the bottom controls and the (capped) text block
    /// leave, and never less than `ControlLayout.minimumImageShare` of the column (the text block scrolls first).
    static func photoHeight(columnWidth: Double, columnHeight: Double, sizeIndex: Int, closeUpsExpanded: Bool) -> Double {
        let details = min(detailsNaturalHeight(columnWidth: columnWidth, sizeIndex: sizeIndex, closeUpsExpanded: closeUpsExpanded),
                          detailsMaxHeight(columnHeight: columnHeight, sizeIndex: sizeIndex, closeUpsExpanded: closeUpsExpanded,
                                           columnWidth: columnWidth))
        let left = columnHeight - bottomHeight(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex) - details
        return max(columnHeight * ControlLayout.minimumImageShare(sizeIndex: sizeIndex), left)
    }
}
