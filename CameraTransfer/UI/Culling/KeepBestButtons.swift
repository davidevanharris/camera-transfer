import SwiftUI

/// "Keep Best 1 · rejects 23" and "Keep Best 2 · rejects 22" under the photo, in Burst Review and
/// One-Handed Review: one tap keeps the top frames by the existing rank, rejects the rest, and moves
/// on (the review's `onDone`). Side by side in one row of equal widths (a label may shrink a little or wrap
/// to two lines), stacked at accessibility text sizes. Hidden for a single photo and a focus stack; Keep
/// Best 2 is hidden for a burst of 2 (`CullKeepBestRule.isOffered`).
struct KeepBestButtons: View {
    let model: CullSessionModel
    let burst: CullBurstState
    /// Key letters on the buttons (iPad with a hardware keyboard).
    var showsKeyHints = false
    /// Called after a Keep Best changed something, with its Undo message.
    let onDone: (_ message: String) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// How the buttons are laid out.
    enum Layout: Equatable { case row, stacked }

    /// One row unless the text is at an accessibility size (two buttons that narrow would wrap past two
    /// lines). A single button is always a full-width row.
    static func layout(buttonCount: Int, isAccessibilitySize: Bool) -> Layout {
        buttonCount > 1 && isAccessibilitySize ? .stacked : .row
    }

    private var offered: [Int] {
        [1, 2].filter { CullKeepBestRule.isOffered(count: $0, burst: burst) }
    }

    var body: some View {
        let counts = offered
        if !counts.isEmpty {
            Group {
                switch Self.layout(buttonCount: counts.count, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize) {
                case .row:
                    HStack(alignment: .center, spacing: Spacing.s) { buttons(counts, inRow: counts.count > 1) }
                        .fixedSize(horizontal: false, vertical: true)
                case .stacked:
                    VStack(spacing: Spacing.xs) { buttons(counts, inRow: false) }
                }
            }
            .frame(maxWidth: 760)
        }
    }

    @ViewBuilder
    private func buttons(_ counts: [Int], inRow: Bool) -> some View {
        ForEach(counts, id: \.self) { count in
            button(count, inRow: inRow)
        }
    }

    private func button(_ count: Int, inRow: Bool) -> some View {
        let numbers = model.keepBestCounts(burst, count: count)
        let title = CullKeepBestRule.title(count: count, setsAside: numbers.setAside, isReady: burst.isReady, yours: numbers.yours)
        return Button {
            perform(count)
        } label: {
            Text(HardwareKeyboard.title(title, shortcut: CullKeepBestRule.keyHint(count: count), keyboard: showsKeyHints))
                .monospacedDigit()
                .minimumScaleFactor(inRow ? 0.85 : 1)
                // Both buttons in a row take the taller one's height.
                .frame(maxHeight: inRow ? .infinity : nil)
        }
        // Compact (44 pt) and tinted: under the four decisions, never competing with Keep or taking the
        // photo's room. Less padding beside the label in a row so it fits a half-width button.
        .buttonStyle(DSButtonStyle(kind: .tinted, fullWidth: true, compact: true, labelPadding: inRow ? Spacing.m : nil))
        .frame(maxHeight: inRow ? .infinity : nil)
        .disabled(numbers.keep + numbers.setAside == 0)
        .accessibilityLabel(CullKeepBestRule.accessibilityLabel(count: count, setsAside: numbers.setAside, yours: numbers.yours))
        .accessibilityHint(burst.isReady ? "Then shows the next burst." : "Available once this burst is analyzed.")
        .accessibilityIdentifier("cull.keepBest\(count)")
    }

    private func perform(_ count: Int) {
        // The burst as it is now (the view may hold the one it was drawn with).
        guard let current = model.burst(burst.id), let message = model.keepBest(current, count: count) else { return }
        onDone(message)
    }
}
