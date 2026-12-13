import Foundation

/// How a row of buttons fits the space it has, decided from the width and the text size, so a row
/// never squeezes N buttons into narrow columns where labels break mid-word. Pure (no UI types), so the
/// decision is unit-tested and cannot regress silently.
///
/// Order of preference: every button with its label on one line → two rows of labelled buttons →
/// icons only (only where the symbols are standard; each keeps its accessibility label) → one labelled
/// menu that lists every action as a full-width row.
enum ControlLayout {
    enum Arrangement: Equatable, Sendable {
        /// One row, every label on one line.
        case labelled
        /// Two rows of labelled buttons; the first row holds `firstRow` buttons.
        case twoRows(firstRow: Int)
        case iconsOnly
        case menu
    }

    /// Text sizes in order, as iOS names them (index 0 = xSmall … 3 = Large, the default … 11 = AX5).
    static let sizeNames = ["xSmall", "Small", "Medium", "Large", "xLarge", "xxLarge", "xxxLarge",
                            "AX1", "AX2", "AX3", "AX4", "AX5"]

    /// Approximate scale of body-style text at each size relative to Large (Apple's Dynamic Type table).
    static func textScale(sizeIndex: Int) -> Double {
        let scales: [Double] = [0.82, 0.88, 0.94, 1.0, 1.12, 1.24, 1.35, 1.65, 1.94, 2.35, 2.76, 3.12]
        return scales[max(0, min(scales.count - 1, sizeIndex))]
    }

    static func isAccessibilitySize(_ sizeIndex: Int) -> Bool { sizeIndex >= 7 }

    /// Conservative width of a bordered button with an icon and a one-line label, at 15 pt text (Subheadline).
    static func labelledWidth(_ title: String, scale: Double, pointSize: Double = 15) -> Double {
        let characters = Double(title.count) * pointSize * 0.55 * scale
        let iconAndPadding = (20 + 6) * scale + 28
        return characters + iconAndPadding
    }

    /// Width of an icon-only button: at least 44 pt, growing with the symbol.
    static func iconWidth(scale: Double) -> Double {
        max(44, 30 * scale)
    }

    /// The arrangement for buttons with these titles in `available` points.
    static func arrangement(titles: [String], available: Double, spacing: Double = 8, sizeIndex: Int,
                            allowsIconsOnly: Bool = true) -> Arrangement {
        guard !titles.isEmpty else { return .labelled }
        let scale = textScale(sizeIndex: sizeIndex)
        let widths = titles.map { labelledWidth($0, scale: scale) }
        func fits(_ part: ArraySlice<Double>) -> Bool {
            part.reduce(0, +) + spacing * Double(max(0, part.count - 1)) <= available
        }
        if fits(widths[...]) { return .labelled }
        if titles.count >= 2 {
            // Fill the first row as far as it goes, the rest on the second (as text wraps).
            var first = 0
            while first < titles.count && fits(widths[..<(first + 1)]) { first += 1 }
            if first > 0 && first < titles.count && fits(widths[first...]) { return .twoRows(firstRow: first) }
        }
        let icons = iconWidth(scale: scale) * Double(titles.count) + spacing * Double(titles.count - 1)
        if allowsIconsOnly && icons <= available && (!isAccessibilitySize(sizeIndex) || titles.count <= 2) {
            return .iconsOnly
        }
        return .menu
    }

    /// Height kept for the photo in a review: at least this share of the screen; controls give way first.
    static func minimumImageShare(sizeIndex: Int) -> Double {
        isAccessibilitySize(sizeIndex) ? 0.4 : 0.45
    }
}
