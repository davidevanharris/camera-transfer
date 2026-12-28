import CoreGraphics

/// How the card screen (`ImportTabView`) arranges itself for the space it has. Pure, so the rules are
/// tested (ImportScreenLayoutTests).
///
/// iPhone in landscape is short (compact height, about 400 points with the nav bar and the tab bar
/// taking a third of it): a status pinned above the grid and a button pinned below it left a strip of
/// about 100 points for the photos. There the screen uses its width instead: the photos on the left,
/// the status, its sentences and the button in a column on the right. Portrait iPhone and iPad keep
/// their layouts.
struct ImportScreenLayout: Equatable {
    enum StatusPlacement: Equatable {
        /// Above the grid, on the bar background (portrait iPhone, below the accessibility sizes).
        case pinnedTop
        /// In a column beside the grid, with the button at its bottom (iPad, and iPhone in landscape).
        case sideColumn
        /// In the scrolling content (accessibility sizes; landscape with no photos to show).
        case scrolls
        /// No status to show.
        case none
    }

    var status: StatusPlacement
    /// The status button sits in the bottom slot under the content (not in the column or the scroll view).
    var buttonInBottomSlot: Bool
    /// The photo preview pane beside the grid (wide screens with no status).
    var showsPreviewPane: Bool
    /// Short screen: one-row bars and side-by-side buttons, so the content keeps the height.
    var compactBars: Bool

    /// - Parameters:
    ///   - width: the screen's width in points.
    ///   - regularWidth: horizontal size class is regular (iPad, large iPhones in landscape).
    ///   - short: vertical size class is compact (iPhone in landscape).
    ///   - accessibilityText: an accessibility text size.
    ///   - hasStatus: an import status block shows.
    ///   - hasPhotos: the grid shows photos.
    static func make(width: CGFloat, regularWidth: Bool, short: Bool, accessibilityText: Bool,
                     hasStatus: Bool, hasPhotos: Bool) -> ImportScreenLayout {
        let wide = width >= 700
        // A regular-width screen too narrow for the column and a useful grid (a portrait iPad with the Import
        // list beside the card: about 520 points) pins the status above instead. Width 0: not known yet.
        let roomForColumn = short || width <= 0 || width >= minimumWidthForColumn
        let side = hasStatus && hasPhotos && (regularWidth || short) && roomForColumn
        let status: StatusPlacement
        if !hasStatus {
            status = .none
        } else if side {
            status = .sideColumn
        } else if accessibilityText || short {
            status = .scrolls
        } else {
            status = .pinnedTop
        }
        return ImportScreenLayout(status: status,
                                  // At accessibility sizes (not in a column) the button is in the scroll view.
                                  buttonInBottomSlot: hasStatus && !side && !accessibilityText,
                                  // Short: the pane's fixed details list would leave the photo no room.
                                  showsPreviewPane: wide && !side && !short && hasPhotos,
                                  compactBars: short)
    }

    /// Below this width a regular-width screen pins the status instead of giving it a column (320 points of
    /// column, at least 320 of photos).
    static let minimumWidthForColumn: CGFloat = 640

    /// The width of the status column beside the grid.
    static func sideColumnWidth(screenWidth: CGFloat, short: Bool) -> CGFloat {
        short ? min(400, max(300, screenWidth * 0.42)) : min(460, max(320, screenWidth * 0.45))
    }
}
