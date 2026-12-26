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

    /// The photo never gets less than this share of the column, at any text size: the text block scrolls first.
    static let minimumPhotoShare = 0.45

    /// The photo's height in a column of this size: everything the controls leave, and never less than
    /// `minimumPhotoShare` of the column (the text block scrolls first). In the band the Close-ups strip opens over
    /// the bottom of the photo, so it takes nothing from it.
    static func photoHeight(columnWidth: Double, columnHeight: Double, sizeIndex: Int, closeUpsExpanded: Bool) -> Double {
        let left: Double
        switch arrangement(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex) {
        case .band:
            left = columnHeight - bandHeight(sizeIndex: sizeIndex)
        case .stacked:
            let details = min(detailsNaturalHeight(columnWidth: columnWidth, sizeIndex: sizeIndex, closeUpsExpanded: closeUpsExpanded),
                              detailsMaxHeight(columnHeight: columnHeight, sizeIndex: sizeIndex, closeUpsExpanded: closeUpsExpanded,
                                               columnWidth: columnWidth))
            left = columnHeight - bottomHeight(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex) - details
        }
        return max(columnHeight * minimumPhotoShare, left)
    }

    // MARK: Photo first: arrangement and carousel

    /// How the column is arranged.
    enum Arrangement: Equatable, Sendable {
        /// Wide and short (an iPad in landscape, with or without the burst list): the photo carousel takes the
        /// full width; under it one compact band: a line of name, facts and reason with the view tools and the
        /// Close-ups switch beside it, the filmstrip, and one row of decisions (Undo, Reject, Keep, Favorite,
        /// Keep Best and a Burst Actions menu). A trailing rail of controls was weighed and left out: at
        /// 1000 x 690 it gives a 4:3 photo only a few points more height and leaves no room for the frames
        /// before and after.
        case band
        /// Everything else (iPad portrait, a phone, accessibility text sizes): photo on top, the capped text block,
        /// the filmstrip and the decisions under it.
        case stacked
    }

    static func arrangement(columnWidth: Double, columnHeight: Double, sizeIndex: Int) -> Arrangement {
        compactBottom(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex) ? .band : .stacked
    }

    /// Heights in the band, at the default text size: the line of name, facts and reason beside the view tools
    /// (two text lines or the 44 pt tools, with padding), the filmstrip with its padding, and the decision row
    /// (48 pt buttons in their floating group, with padding).
    static let bandInspector = 54.0
    static let bandFilmstrip = 56.0 + 8
    static let bandDecisions = 48.0 + 12 + 12
    /// Height of the decision row's buttons in the band.
    static let bandButtonHeight = 48.0

    /// Approximate height of the whole band at this text size (the band is used up to xxxLarge).
    static func bandHeight(sizeIndex: Int) -> Double {
        let scale = min(1.4, ControlLayout.textScale(sizeIndex: sizeIndex))
        return max(bandInspector, 2 * 18 * scale + 16) + bandFilmstrip + bandDecisions
    }

    /// Space between the current photo and the frames beside it.
    static let neighbourGap = 10.0
    /// A neighbour shows only when at least this much of it is visible; a thinner sliver reads as a glitch.
    static let minimumPeek = 32.0
    /// The neighbours are dimmed, so the current photo leads.
    static let neighbourOpacity = 0.45

    /// Where the current photo sits in its box and how much of the frames before and after shows beside it, as in
    /// Photos while you swipe: the photo aspect-fit and centred; the previous frame in the spare width on the left,
    /// the next on the right, each at the photo's height, cut at the box's edges. Nothing peeks when the spare width
    /// is a sliver (a 4:3 photo in a tall column fills the width), when zoomed in (the whole box is the photo's), in
    /// Compare, or before the photo's shape is known; the current photo is never made smaller to make room.
    struct Carousel: Equatable, Sendable {
        /// The current photo's rectangle in the box (aspect-fit).
        var photoX: Double
        var photoY: Double
        var photoWidth: Double
        var photoHeight: Double
        /// Width of the photo's own view: the photo's width when neighbours peek, else the whole box.
        var paneWidth: Double
        /// Whether the layout leaves room beside the photo for neighbours (also at the first or last frame,
        /// where that side stays empty).
        var peeks: Bool
        /// Visible width of the previous and next frames (0 = not shown).
        var previousVisible: Double
        var nextVisible: Double
    }

    static func carousel(boxWidth: Double, boxHeight: Double, aspect: Double?, hasPrevious: Bool, hasNext: Bool,
                         zoomed: Bool = false, comparing: Bool = false) -> Carousel {
        let width = max(0, boxWidth), height = max(0, boxHeight)
        guard let aspect, aspect > 0, width > 0, height > 0 else {
            return Carousel(photoX: 0, photoY: 0, photoWidth: width, photoHeight: height, paneWidth: width,
                            peeks: false, previousVisible: 0, nextVisible: 0)
        }
        let photoWidth = min(width, height * aspect)
        let photoHeight = photoWidth / aspect
        let x = (width - photoWidth) / 2
        let side = x - neighbourGap
        let peeks = !zoomed && !comparing && side >= minimumPeek
        return Carousel(photoX: x, photoY: (height - photoHeight) / 2, photoWidth: photoWidth, photoHeight: photoHeight,
                        paneWidth: peeks ? photoWidth : width, peeks: peeks,
                        previousVisible: peeks && hasPrevious ? side : 0,
                        nextVisible: peeks && hasNext ? side : 0)
    }

    /// Everything decided for one column: the arrangement, the photo's box and where the photo sits in it, the
    /// filmstrip's thumbnail height.
    struct Plan: Equatable, Sendable {
        var arrangement: Arrangement
        var photoBoxWidth: Double
        var photoBoxHeight: Double
        var carousel: Carousel
        var filmstripThumb: Double

        /// The current photo's share of the column's height and of its area.
        func heightShare(columnHeight: Double) -> Double { carousel.photoHeight / columnHeight }
        func areaShare(columnWidth: Double, columnHeight: Double) -> Double {
            carousel.photoWidth * carousel.photoHeight / (columnWidth * columnHeight)
        }
    }

    static func plan(columnWidth: Double, columnHeight: Double, sizeIndex: Int, closeUpsExpanded: Bool = false,
                     aspect: Double?, hasPrevious: Bool = true, hasNext: Bool = true) -> Plan {
        let box = photoHeight(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex,
                              closeUpsExpanded: closeUpsExpanded)
        return Plan(arrangement: arrangement(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex),
                    photoBoxWidth: columnWidth, photoBoxHeight: box,
                    carousel: carousel(boxWidth: columnWidth, boxHeight: box, aspect: aspect,
                                       hasPrevious: hasPrevious, hasNext: hasNext),
                    filmstripThumb: filmstripThumb(columnWidth: columnWidth, columnHeight: columnHeight, sizeIndex: sizeIndex))
    }
}
