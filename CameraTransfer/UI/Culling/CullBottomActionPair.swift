import SwiftUI

/// Cull's bottom bar: Review (the main action) and Finish… as `BottomActionPairLayout` decides, side by side
/// with Review about two thirds wide, stacked when the labels would not fit, or Review alone from AX3 (Finish
/// is then in the More menu). Standard 50 pt controls growing with the text, the app's rounded-rectangle buttons (a dark
/// label on amber, amber on a faint amber fill), capped in width on iPad. Put it in a `BottomActionBar`.
///
/// The arrangement is decided from the width the bar offers, inside a `Layout`. It is never measured from the
/// buttons themselves: an earlier version kept the measured width in state and gave the buttons fixed widths
/// from it, so once the bar had been wide (landscape, a wide first pass, an iPad column) its own buttons held
/// it that wide. The bar then pushed the whole burst list wider than the screen, cut off on both sides.
struct CullBottomActionPair: View {
    let primary: BottomPairAction
    let secondary: BottomPairAction?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let index = typeSize.layoutIndex
        let height = CGFloat(BottomActionPairLayout.height(sizeIndex: index))
        // From AX3 only the main action is pinned (a matter of text size, not of width).
        let shown = BottomActionPairLayout.pinsSecondary(sizeIndex: index) ? secondary : nil
        BottomActionPairRow(primaryTitle: primary.title, primaryHasSymbol: primary.symbol != nil,
                            secondaryTitle: shown?.title, sizeIndex: index) {
            button(primary, kind: .primary, height: height)
            if let shown { button(shown, kind: .tinted, height: height) }
        }
        .frame(maxWidth: .infinity)
    }

    private func button(_ item: BottomPairAction, kind: DSButtonStyle.Kind, height: CGFloat) -> some View {
        Button(action: item.action) {
            Group {
                if let symbol = item.symbol {
                    Label(item.title, systemImage: symbol)
                } else {
                    Text(item.title)
                }
            }
            .font(.headline)
            .lineLimit(1)
        }
        .buttonStyle(DSButtonStyle(kind: kind, labelPadding: CGFloat(BottomActionPairLayout.labelPadding), minHeight: height))
        .disabled(!item.isEnabled)
        .accessibilityHint(item.accessibilityHint ?? "")
        // Takes the width it is given (a long label is cut short, never wider than its slot).
        .frame(maxWidth: .infinity)
    }
}

/// Places one or two buttons in the width offered, never wider: side by side at the widths
/// `BottomActionPairLayout` gives, or stacked full width. Its width never depends on its buttons.
struct BottomActionPairRow: Layout {
    let primaryTitle: String
    let primaryHasSymbol: Bool
    let secondaryTitle: String?
    let sizeIndex: Int
    /// A phone's bar, for the rare caller that asks for an ideal size without offering a width.
    static let fallbackWidth: CGFloat = 343

    /// The width the pair uses when `proposed` is offered: all of it, up to the iPad cap.
    static func width(for proposed: CGFloat?) -> CGFloat {
        let offered = proposed ?? fallbackWidth
        guard offered.isFinite else { return CGFloat(BottomActionPairLayout.maxWidth) }
        return max(0, min(offered, CGFloat(BottomActionPairLayout.maxWidth)))
    }

    private func arrangement(width: CGFloat, count: Int) -> BottomActionPairLayout.Arrangement {
        guard count > 1 else { return .primaryOnly }
        return BottomActionPairLayout.arrangement(primary: primaryTitle, primaryHasSymbol: primaryHasSymbol,
                                                  secondary: secondaryTitle, available: Double(width), sizeIndex: sizeIndex)
    }

    /// Each button's frame (origin and width; the heights come from the buttons) for a bar `width` wide.
    private func slots(width: CGFloat, subviews: Subviews) -> [CGRect] {
        guard !subviews.isEmpty else { return [] }
        switch arrangement(width: width, count: subviews.count) {
        case .sideBySide(let primary, let secondary):
            let primaryWidth = min(CGFloat(primary), width)
            let secondaryWidth = max(0, min(CGFloat(secondary), width - primaryWidth - CGFloat(BottomActionPairLayout.spacing)))
            let heights = [subviews[0].sizeThatFits(ProposedViewSize(width: primaryWidth, height: nil)).height,
                           subviews[1].sizeThatFits(ProposedViewSize(width: secondaryWidth, height: nil)).height]
            let rowHeight = heights.max() ?? 0
            let used = primaryWidth + CGFloat(BottomActionPairLayout.spacing) + secondaryWidth
            let leading = max(0, (width - used) / 2)
            var frames = [CGRect(x: leading, y: 0, width: primaryWidth, height: rowHeight),
                          CGRect(x: leading + primaryWidth + CGFloat(BottomActionPairLayout.spacing), y: 0,
                                 width: secondaryWidth, height: rowHeight)]
            // Anything beyond two buttons is not shown.
            frames += Array(repeating: .zero, count: max(0, subviews.count - 2))
            return frames
        case .stacked:
            var y: CGFloat = 0
            return subviews.map { subview in
                let height = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                defer { y += height + Spacing.s }
                return CGRect(x: 0, y: y, width: width, height: height)
            }
        case .primaryOnly:
            let height = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            return [CGRect(x: 0, y: 0, width: width, height: height)]
                + Array(repeating: .zero, count: subviews.count - 1)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = Self.width(for: proposal.width)
        let height = slots(width: width, subviews: subviews).map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = Self.width(for: bounds.width)
        let leading = bounds.minX + max(0, (bounds.width - width) / 2)
        for (subview, slot) in zip(subviews, slots(width: width, subviews: subviews)) {
            subview.place(at: CGPoint(x: leading + slot.minX, y: bounds.minY + slot.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: slot.width, height: slot.height))
        }
    }
}
