import SwiftUI

/// "Keep Best 1 · sets 23 aside" and "Keep Best 2 · sets 22 aside" under the photo, in Burst Review and
/// One-Handed Review: one tap keeps the top frames by the existing rank, sets the rest aside, and moves
/// on (the review's `onDone`). Side by side when they fit, stacked at large text sizes. Hidden for a single
/// photo and a focus stack; Keep Best 2 is hidden for a burst of 2 (`CullKeepBestRule.isOffered`).
struct KeepBestButtons: View {
    let model: CullSessionModel
    let burst: CullBurstState
    /// Key letters on the buttons (iPad with a hardware keyboard).
    var showsKeyHints = false
    /// Called after a Keep Best changed something, with its Undo message.
    let onDone: (_ message: String) -> Void

    private var offered: [Int] {
        [1, 2].filter { CullKeepBestRule.isOffered(count: $0, burst: burst) }
    }

    var body: some View {
        let counts = offered
        if !counts.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) { buttons(counts) }
                VStack(spacing: Spacing.xs) { buttons(counts) }
            }
            .frame(maxWidth: 760)
        }
    }

    @ViewBuilder
    private func buttons(_ counts: [Int]) -> some View {
        ForEach(counts, id: \.self) { count in
            button(count)
        }
    }

    private func button(_ count: Int) -> some View {
        let numbers = model.keepBestCounts(burst, count: count)
        let title = CullKeepBestRule.title(count: count, setsAside: numbers.setAside, isReady: burst.isReady)
        return Button {
            perform(count)
        } label: {
            Text(HardwareKeyboard.title(title, shortcut: "\(count)", keyboard: showsKeyHints))
                .monospacedDigit()
        }
        // Compact (44 pt) and tinted: under the four decisions, never competing with Keep or taking the photo's room.
        .buttonStyle(.ds(.tinted, fullWidth: true, compact: true))
        .disabled(numbers.keep + numbers.setAside == 0)
        .accessibilityLabel(CullKeepBestRule.accessibilityLabel(count: count, setsAside: numbers.setAside))
        .accessibilityHint(burst.isReady ? "Then shows the next burst." : "Available once this burst is analyzed.")
        .accessibilityIdentifier("cull.keepBest\(count)")
    }

    private func perform(_ count: Int) {
        // The burst as it is now (the view may hold the one it was drawn with).
        guard let current = model.burst(burst.id), let message = model.keepBest(current, count: count) else { return }
        onDone(message)
    }
}
