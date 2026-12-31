import SwiftUI

/// The keep buttons under the photo, in Burst Review and One-Handed Review (`CullKeepChoices`): "Keep Best 1" /
/// "rejects the other 9" before you kept a frame yourself; "Keep Your 2" and "Keep Your 2 + Best 1" / "keeps 3,
/// rejects 7" after. One tap makes the change and moves on (the review's `onDone`). Side by side in one row of equal
/// widths (three: the first across, the other two below, when one row is too narrow), stacked at accessibility text
/// sizes. Hidden for a single photo; Keep Best is hidden for a focus stack (`CullKeepBestRule.isOffered`).
struct KeepBestButtons: View {
    let model: CullSessionModel
    let burst: CullBurstState
    /// Key letters on the buttons (iPad with a hardware keyboard).
    var showsKeyHints = false
    /// Called after a keep button changed something, with its Undo message.
    let onDone: (_ message: String) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// How the buttons are laid out.
    enum Layout: Equatable { case row, stacked }

    /// One row unless the text is at an accessibility size (two buttons that narrow would wrap past two
    /// lines). A single button is always a full-width row.
    static func layout(buttonCount: Int, isAccessibilitySize: Bool) -> Layout {
        buttonCount > 1 && isAccessibilitySize ? .stacked : .row
    }

    var body: some View {
        let choices = model.keepChoices(burst)
        if !choices.isEmpty {
            Group {
                switch Self.layout(buttonCount: choices.count, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize) {
                case .row where choices.count == 3:
                    // Three: in one row when their words fit, else "Keep Your K" across and the two "+ Best" below.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: Spacing.s) { buttons(choices, from: 0, inRow: true) }
                            .fixedSize(horizontal: false, vertical: true)
                        VStack(spacing: Spacing.xs) {
                            button(choices[0], position: 0, inRow: false)
                            HStack(alignment: .center, spacing: Spacing.s) { buttons(Array(choices.dropFirst()), from: 1, inRow: true) }
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                case .row:
                    HStack(alignment: .center, spacing: Spacing.s) { buttons(choices, from: 0, inRow: choices.count > 1) }
                        .fixedSize(horizontal: false, vertical: true)
                case .stacked:
                    VStack(spacing: Spacing.xs) { buttons(choices, from: 0, inRow: false) }
                }
            }
            .frame(maxWidth: 760)
        }
    }

    @ViewBuilder
    private func buttons(_ choices: [CullKeepChoice], from first: Int, inRow: Bool) -> some View {
        ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
            button(choice, position: first + index, inRow: inRow)
        }
    }

    private func button(_ choice: CullKeepChoice, position: Int, inRow: Bool) -> some View {
        let hint = CullKeepBestRule.keyHint(position: position)
        return Button {
            perform(position)
        } label: {
            // The title, then the result in small words ("rejects the other 9").
            VStack(spacing: 0) {
                Text(hint.map { HardwareKeyboard.title(choice.title, shortcut: $0, keyboard: showsKeyHints) } ?? choice.title)
                    .lineLimit(1)
                if let line = choice.secondLine {
                    Text(line)
                        .font(.caption)
                        .lineLimit(1)
                        .opacity(0.85)
                }
            }
            .monospacedDigit()
            .minimumScaleFactor(inRow ? 0.75 : 1)
            // Buttons in a row take the tallest one's height.
            .frame(maxHeight: inRow ? .infinity : nil)
        }
        // Compact (44 pt) and tinted: under the four decisions, never competing with Keep or taking the
        // photo's room. Less padding beside the label in a row so it fits a half-width button.
        .buttonStyle(DSButtonStyle(kind: .tinted, fullWidth: true, compact: true, labelPadding: inRow ? Spacing.s : nil))
        .frame(maxHeight: inRow ? .infinity : nil)
        .disabled(choice.changes.isEmpty)
        .accessibilityLabel(choice.accessibilityLabel)
        .accessibilityHint(choice.isReady ? "Then shows the next burst." : "")
        .accessibilityIdentifier(Self.identifier(choice, position: position))
    }

    /// "cull.keepBest1" for Keep Best (as the UI tests know it), "cull.keepChoice2" for the others by place.
    static func identifier(_ choice: CullKeepChoice, position: Int) -> String {
        if case .best(let count) = choice.kind { return "cull.keepBest\(count)" }
        return "cull.keepChoice\(position + 1)"
    }

    private func perform(_ position: Int) {
        // The burst as it is now (the view may hold the one it was drawn with).
        guard let current = model.burst(burst.id), let message = model.applyKeepChoice(at: position, in: current) else { return }
        onDone(message)
    }
}
