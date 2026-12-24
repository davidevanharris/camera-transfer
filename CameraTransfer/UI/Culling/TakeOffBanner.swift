import SwiftUI

/// "Take-off · frame 23 of 60" with Go There and Keep 3 Before and 5 After. Advisory: it only reports taps through
/// its callbacks and never changes a decision by itself.
struct TakeOffBanner: View {
    let index: Int
    let count: Int
    var onGoThere: () -> Void
    var onKeepAround: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label(TakeOffWording.title(index: index, count: count), systemImage: "bird")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityLabel("Take-off found at frame \(index + 1) of \(count)")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) { buttons }
                VStack(alignment: .leading, spacing: Spacing.s) { buttons }
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityHint(TakeOffWording.footnote)
    }

    @ViewBuilder private var buttons: some View {
        Button("Go There", action: onGoThere)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .frame(minHeight: HitTarget.minimum)
            .accessibilityHint("Shows frame \(index + 1)")
        if let keep = TakeOffWording.keepButton(index: index, count: count) {
            Button(keep, action: onKeepAround)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .frame(minHeight: HitTarget.minimum)
                .accessibilityHint("Marks those frames as kept. Other frames are not changed.")
        }
    }
}

/// The banner wired to a burst in Burst Review: runs the finder on the cached analyses and, when there is a
/// take-off, shows the banner. Keep marks the frames around it as kept (one undoable change); nothing is rejected.
struct TakeOffBannerSlot: View {
    let model: CullSessionModel
    let frameIDs: [CullContentID]
    /// Shows a frame (Burst Review sets its current frame).
    var onGoTo: (CullContentID) -> Void
    /// Offers Undo with this message (Burst Review's `showToast`).
    var onUndoMessage: (String) -> Void

    var body: some View {
        if let found = TakeOffFinder.find(items: frameIDs.map { model.item($0) },
                                          analyses: frameIDs.map { model.analyses[$0] }) {
            TakeOffBanner(index: found.index, count: frameIDs.count,
                          onGoThere: { onGoTo(frameIDs[found.index]) },
                          onKeepAround: { keepAround(found.index) })
        }
    }

    private func keepAround(_ index: Int) {
        guard let range = TakeOffFinder.keepRange(around: index, count: frameIDs.count) else { return }
        let ids = range.map { frameIDs[$0] }
        let before = ids.map { model.decision($0) }
        model.setDecisions(Dictionary(ids.map { ($0, CullDecision.keep) }, uniquingKeysWith: { first, _ in first }))
        // No Undo message when nothing changed (it would undo an earlier change under this name).
        guard ids.map({ model.decision($0) }) != before else { return }
        onUndoMessage(TakeOffWording.keptMessage(frames: ids.count))
    }
}
