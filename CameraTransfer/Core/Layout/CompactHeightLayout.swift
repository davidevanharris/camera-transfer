import Foundation

/// A phone turned on its side (compact vertical size class): the screen is short and wide, so every row stacked
/// under a photo comes straight out of the photo, while a photo fitted to the height leaves empty bands at the
/// sides. Photo screens there put their controls in a rail beside the photo instead of under it: the photo keeps
/// nearly its whole height and the rail uses width that was empty. Pure, so the decisions are tested without a
/// screen. Portrait and iPad never use the rail.
enum CompactHeightLayout {
    /// Controls beside the photo: only with a compact height and a screen wider than tall.
    static func usesSideRail(compactHeight: Bool, width: Double, height: Double) -> Bool {
        compactHeight && width > height && height > 0
    }

    /// The rail's share of the width, and its limits: wide enough for Keep and Reject side by side (and Keep Best
    /// under them), narrow enough that the photo keeps most of the screen.
    static let railShare = 0.34
    static let railMinimum = 260.0
    static let railMaximum = 340.0
    /// At accessibility text sizes the rail is wider so its buttons keep their words.
    static let railShareAccessibility = 0.45
    static let railMaximumAccessibility = 420.0

    static func railWidth(containerWidth: Double, sizeIndex: Int) -> Double {
        let large = ControlLayout.isAccessibilitySize(sizeIndex)
        let share = large ? railShareAccessibility : railShare
        let maximum = large ? railMaximumAccessibility : railMaximum
        let width = min(maximum, max(railMinimum, containerWidth * share))
        // Never more than half the screen: the photo leads.
        return min(width, containerWidth / 2).rounded()
    }

    /// A photo of this aspect (width / height) fitted into a box.
    static func fitted(boxWidth: Double, boxHeight: Double, aspect: Double) -> (width: Double, height: Double) {
        guard boxWidth > 0, boxHeight > 0, aspect > 0 else { return (0, 0) }
        let width = min(boxWidth, boxHeight * aspect)
        return (width, width / aspect)
    }

    /// The photo's share of the screen's area with the rail beside it.
    static func photoAreaShareWithRail(width: Double, height: Double, aspect: Double, sizeIndex: Int) -> Double {
        guard width > 0, height > 0 else { return 0 }
        let box = width - railWidth(containerWidth: width, sizeIndex: sizeIndex)
        let photo = fitted(boxWidth: box, boxHeight: height, aspect: aspect)
        return photo.width * photo.height / (width * height)
    }

    /// The photo's share of the screen's area with `controlsHeight` points of controls stacked under it.
    static func photoAreaShareStacked(width: Double, height: Double, aspect: Double, controlsHeight: Double) -> Double {
        guard width > 0, height > 0 else { return 0 }
        let photo = fitted(boxWidth: width, boxHeight: max(0, height - controlsHeight), aspect: aspect)
        return photo.width * photo.height / (width * height)
    }

    /// A screen's pinned bottom actions (`BottomActionBar`) sit side by side in one row in landscape: stacked, two
    /// buttons and their padding take about a third of the screen's height.
    static func bottomActionsInOneRow(compactHeight: Bool) -> Bool { compactHeight }
}
