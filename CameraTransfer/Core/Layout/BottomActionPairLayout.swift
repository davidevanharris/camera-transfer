import Foundation

/// A bottom bar with one main action and one second action (Cull's Review and Finish…), sized like the
/// best photo apps do it: a standard 50 pt control, the main action clearly wider, the pair never
/// stretched across an iPad, and labels never cut off at large text. Pure (no UI types), so the sizes
/// are unit-tested and cannot regress silently.
enum BottomActionPairLayout {
    enum Arrangement: Equatable, Sendable {
        /// One row: the main action `primary` points wide, the second action `secondary` points wide.
        case sideBySide(primary: Double, secondary: Double)
        /// The main action above the second one, each the full width of the bar.
        case stacked
        /// Only the main action is pinned; the second action moves into the screen's menu (largest text sizes,
        /// where two tall buttons would take too much of the screen).
        case primaryOnly
    }

    /// Height of a bar button at the default text size (HIG: a large button; never below the 44 pt target).
    static let controlHeight: Double = 50
    /// Widest the pair grows (iPad: a compact group in the centre, not two slabs across a 13-inch screen).
    static let maxWidth: Double = 520
    static let spacing: Double = 10
    /// The main action's share of the row when side by side (its label still has to fit).
    static let primaryShare: Double = 2.0 / 3.0
    /// Padding on each side of a label inside its button.
    static let labelPadding: Double = 14
    /// Point size of the label (Headline) at the default text size.
    static let labelPointSize: Double = 17

    /// From AX3 (index 9) only the main action stays pinned (same threshold as `BottomActionLayout`).
    static func pinsSecondary(sizeIndex: Int) -> Bool { sizeIndex < 9 }

    /// Minimum height of a bar button: 50 pt at the default size, growing with the text (one line of
    /// Headline plus 12 pt above and below).
    static func height(sizeIndex: Int) -> Double {
        let scale = ControlLayout.textScale(sizeIndex: sizeIndex)
        let line = labelPointSize * 1.3 * scale
        return max(controlHeight, (line + 24).rounded(.up))
    }

    /// Conservative width a button needs to show `title` (and its symbol) on one line.
    static func neededWidth(_ title: String, hasSymbol: Bool, scale: Double) -> Double {
        let characters = Double(title.count) * labelPointSize * 0.58 * scale
        let symbol = hasSymbol ? (labelPointSize + 6) * scale : 0
        return characters + symbol + labelPadding * 2
    }

    /// The width the pair actually uses in `available` points.
    static func barWidth(available: Double) -> Double { min(available, maxWidth) }

    static func arrangement(primary: String, primaryHasSymbol: Bool = true, secondary: String?,
                            available: Double, sizeIndex: Int) -> Arrangement {
        guard let secondary else { return .primaryOnly }
        guard pinsSecondary(sizeIndex: sizeIndex) else { return .primaryOnly }
        let scale = ControlLayout.textScale(sizeIndex: sizeIndex)
        let inner = barWidth(available: available) - spacing
        let needPrimary = neededWidth(primary, hasSymbol: primaryHasSymbol, scale: scale)
        let needSecondary = neededWidth(secondary, hasSymbol: false, scale: scale)
        // The second action gets its third, or what its label needs if that is more; the rest is the main one's.
        let secondaryWidth = max(inner * (1 - primaryShare), needSecondary)
        let primaryWidth = inner - secondaryWidth
        // The main action must fit its label and stay the wider of the two, or the pair stacks.
        if primaryWidth >= needPrimary && primaryWidth > secondaryWidth {
            return .sideBySide(primary: primaryWidth.rounded(.down), secondary: secondaryWidth.rounded(.down))
        }
        return .stacked
    }
}
