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

extension CompactHeightLayout {
    /// A card, camera or other page pushed over the Import list on a phone on its side: the floating tab bar
    /// took about 60 of the screen's 400 points and covered the page's own bottom bar and fields. The page has a
    /// back button, so the tab bar steps aside there. Not on a Pro Max on its side (regular width), where the list
    /// stays beside the page and the tab bar is the only way to the other tabs.
    static func hidesTabBarOnPushedPage(compactHeight: Bool, compactWidth: Bool) -> Bool {
        compactHeight && compactWidth
    }
}

extension CompactHeightLayout {
    /// A sheet that shows a photo above its settings (Burst to Video, Make Live Photo): on a phone on its side
    /// the photo goes beside the settings instead, so it keeps the full height and the settings are not pushed
    /// below a 220–300 point picture on a 350 point screen. The photo's share of the width:
    static let sheetPreviewShare = 0.45
    static let sheetPreviewMinimum = 240.0

    static func sheetPreviewWidth(containerWidth: Double) -> Double {
        guard containerWidth > 0 else { return 0 }
        // The settings keep at least half the sheet.
        return min(containerWidth / 2, max(sheetPreviewMinimum, containerWidth * sheetPreviewShare)).rounded()
    }
}

extension CompactHeightLayout {
    /// Compare 2 side by side: each photo's chip ("A  Frame 3  ✓ Kept ⌄") says the decision in words only when its
    /// pane has room for it; B's chip also carries Previous and Next. In a phone's landscape panes (about 290
    /// points) the words pushed B's Next button against the screen's edge; the photo's coloured border still
    /// shows the decision, as in the stacked layout.
    static func compareChipShowsDecisionWord(paneWidth: Double, hasSteps: Bool) -> Bool {
        paneWidth >= (hasSteps ? 330 : 240)
    }
}

extension CompactHeightLayout {
    /// Photos Near This One, one photo full screen, on a phone on its side: Favorite, Crop and Edit stand in a
    /// column in the empty band beside the photo; in a row under the filmstrip they covered the bottom third of
    /// a 400 point tall photo.
    static func nearbyToolsInColumn(compactHeight: Bool) -> Bool { compactHeight }
}

extension CompactHeightLayout {
    /// The photo editor's tool column: the histogram's height. In the phone-landscape rail a 110 point histogram,
    /// its picker and its sentence filled the top half of the rail and pushed the tool grid's last row and every
    /// slider below the screen.
    static func inspectorHistogramHeight(compactHeight: Bool) -> Double { compactHeight ? 60 : 110 }
}

extension CompactHeightLayout {
    /// A cull's list of bursts on a phone on its side: Review and Finish go in the top bar instead of a bottom bar
    /// that sat on the tab bar, so the list keeps the height.
    static func cullListActionsInTopBar(compactHeight: Bool) -> Bool { compactHeight }
}

extension CompactHeightLayout {
    /// The burst list's bottom margin. With Review and Finish in the top bar there is no bar under the list, and
    /// its last rows sat under the floating tab bar: a margin as on the Cull root (56) lets them scroll clear.
    /// With the bottom bar the bar itself insets the list.
    static func cullListBottomMargin(actionsInTopBar: Bool) -> Double { actionsInTopBar ? 56 : 0 }

    /// Phone on its side with work running: the 54 point activity ring sits in the empty margin beside the screen's
    /// edge (about 62 points on an iPhone with a Dynamic Island) instead of over the end of the list's rows, where
    /// it covered chevrons and info buttons. Not on a phone without that margin (iPhone SE): there it stays in its
    /// corner above the content.
    static func activityRingInSideMargin(compactHeight: Bool, trailingSafeArea: Double) -> Bool {
        compactHeight && trailingSafeArea >= 54 + activityRingSideMarginPadding
    }

    /// The ring's distance from the screen's edge when it sits in the side margin.
    static let activityRingSideMarginPadding: Double = 4
}

extension CompactHeightLayout {
    /// Story Edit on a phone on its side: the player column's width. As wide as a 16:9 picture filling the height
    /// above the play row (52) would be, but never more than 58% of the width, so the timeline, tools and moments
    /// keep a usable column.
    static func storyPlayerColumnWidth(containerWidth: Double, height: Double) -> Double {
        let fillsHeight = max(0, height - 52) * 16 / 9
        return max(0, min(fillsHeight, containerWidth * 0.58))
    }
}

extension CompactHeightLayout {
    /// The photo editor's tool column on iPad. Upright (taller than wide) a 340 point column left a landscape photo
    /// about 480 by 320 in an 820 by 1100 area: the column narrows to 280 (360 at accessibility sizes), its tool grid
    /// and sliders unchanged, and the photo takes the rest. On its side the iPad keeps 340 (420).
    static func photoEditorInspectorWidth(workspaceWidth: Double, workspaceHeight: Double, accessibilitySize: Bool) -> Double {
        let upright = workspaceHeight > workspaceWidth
        if accessibilitySize { return upright ? 360 : 420 }
        return upright ? 280 : 340
    }
}

extension CompactHeightLayout {
    /// Story Edit side by side (player left, timeline and moments right): a phone on its side, and an iPad on its
    /// side, where the stacked layout left the player about 180 by 100 points in a 1180 point wide screen.
    static func storyEditorSideBySide(compactHeight: Bool, width: Double, height: Double) -> Bool {
        compactHeight || (width > height && width >= 900)
    }
}
