import SwiftUI

/// What happens after Last Look, said for where the photos are (the consequence differs: Photos has
/// Recently Deleted and iCloud sync; a card has neither).
struct CullLastLookAction {
    /// "Delete 35 Photos…" for the number still rejected.
    let title: (Int) -> String
    /// One sentence about where the photos go and how to get them back.
    let consequence: String
    /// Where the photos are: "in Photos", "on the card", "stored in this app".
    let place: String
    /// Deleting (red label); moving or filing is not.
    let deletes: Bool
}

/// "Last Look" (design spec 06): shown every time before rejected photos are moved, filed in the Rejects
/// album or deleted. The ones most likely rejected by mistake come first; Keep rescues a photo (the
/// review's own decision). Nothing is moved or deleted on this screen.
struct CullRejectsLastLookView: View {
    let model: CullSessionModel
    let action: CullLastLookAction
    let onContinue: () -> Void
    let onCancel: () -> Void

    @State private var entries: [CullRejectsReview.Entry] = []
    @State private var viewing: GroupCompositeTarget?
    /// Opened once the Look sheet has gone (a cover presented while a sheet dismisses is often dropped).
    @State private var pendingView: GroupCompositeTarget?
    @State private var looking: CullLookTarget?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isCompactHeight) private var compactHeight

    private var rescued: Int { entries.filter { model.decision($0.id) != .reject }.count }
    private var stillRejected: Int { entries.filter { model.decision($0.id) == .reject }.count }
    private var secondLook: [CullRejectsReview.Entry] { Array(entries.filter(\.worthASecondLook).prefix(8)) }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView("No Rejected Photos", systemImage: "checkmark.circle",
                                           description: Text("Nothing to move or delete."))
                } else {
                    list
                }
            }
            .navigationTitle("Last Look")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloseButton { onCancel() }
                }
            }
            // Pinned at the bottom; from AX1 it scrolls with the photos so they stay visible (design rules).
            .safeAreaInset(edge: .bottom) {
                if !entries.isEmpty && !typeSize.isAccessibilitySize { footer }
            }
            .task {
                entries = model.rejectsForLastLook()
            }
            .sheet(item: $looking, onDismiss: {
                viewing = pendingView
                pendingView = nil
            }) { target in
                CullLookView(model: model, target: target) { id in
                    pendingView = GroupCompositeTarget(id: id)
                    looking = nil
                }
            }
            .fullScreenCover(item: $viewing) { target in
                if let burst = model.burst(target.id) {
                    CullFullScreenViewer(model: model, burstID: burst.id, start: CullFullScreenPanes(single: target.id)) { _ in
                        viewing = nil
                    }
                }
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(CountText.of(entries.count, "rejected photo").capitalizedFirst) \(action.place). Nothing has been deleted. "
                     + (secondLook.isEmpty ? "Tap a photo to look at it; you can keep it from there." : "Tap Keep to rescue one, or a photo to look at it."))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if !secondLook.isEmpty {
                    Text("Worth a Second Look \u{00B7} \(secondLook.count)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(secondLook, id: \.id) { entry in
                        card(entry)
                    }
                }
                Text("All Rejected \u{00B7} \(entries.count)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 6) {
                    ForEach(entries, id: \.id) { entry in
                        tile(entry)
                    }
                }
                if typeSize.isAccessibilitySize {
                    footer
                        .padding(.horizontal, -16)
                }
            }
            .padding()
        }
    }

    private func card(_ entry: CullRejectsReview.Entry) -> some View {
        let kept = model.decision(entry.id) != .reject
        // At the accessibility sizes the reason and Keep go under the photo, at full width ("Ke…" otherwise).
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                                  : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button {
                viewing = GroupCompositeTarget(id: entry.id)
            } label: {
                CullThumbnail(model: model, id: entry.id, size: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .cullQuickLook(model: model, id: entry.id)
            .accessibilityLabel("Look at \(model.item(entry.id)?.name ?? "the photo")")
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.reasons.first ?? "")
                    .font(.subheadline.weight(.semibold))
                if let detail = entry.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            keepButton(entry, kept: kept)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private func tile(_ entry: CullRejectsReview.Entry) -> some View {
        let kept = model.decision(entry.id) != .reject
        return Button {
            viewing = GroupCompositeTarget(id: entry.id)
        } label: {
            GeometryReader { geometry in
                CullThumbnail(model: model, id: entry.id, size: geometry.size.width, showsFormat: false)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .opacity(kept ? 1 : 0.42)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: kept ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.body.weight(.semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(kept ? Color.black : Color.white, kept ? Color.white : Color.black.opacity(0.7))
                    .padding(4)
            }
        }
        .buttonStyle(.plain)
        .cullQuickLook(model: model, id: entry.id)
        .overlay(alignment: .topLeading) {
            CullLookButton { looking = CullLookTarget(id: entry.id, among: entries.map(\.id)) }
        }
        .accessibilityLabel("\(model.item(entry.id)?.name ?? "Photo"), \(kept ? "Kept" : "Rejected")")
        .accessibilityAction(named: "Look") { looking = CullLookTarget(id: entry.id, among: entries.map(\.id)) }
        .accessibilityHint("Opens it full screen, with Keep and Reject.")
        .accessibilityAction(named: kept ? "Reject" : "Keep") { toggle(entry.id) }
    }

    private func keepButton(_ entry: CullRejectsReview.Entry, kept: Bool) -> some View {
        Button {
            toggle(entry.id)
        } label: {
            Label(kept ? "Kept" : "Keep", systemImage: kept ? "checkmark" : "arrow.uturn.up")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 72, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(kept ? "Kept \(model.item(entry.id)?.name ?? ""). Tap to reject again." : "Keep \(model.item(entry.id)?.name ?? "")")
    }

    private func toggle(_ id: CullContentID) {
        if model.decision(id) == .reject {
            model.setDecision(.keep, for: id)
            CullHaptics.decided(.keep)
        } else {
            model.setDecision(.reject, for: id)
            CullHaptics.decided(.reject)
        }
    }

    /// Phone landscape: the note, the move button and Not Now on one row, so the photos keep the screen.
    private var footer: some View {
        let oneRow = CompactHeightLayout.bottomActionsInOneRow(compactHeight: compactHeight)
        let layout = oneRow ? AnyLayout(HStackLayout(spacing: Spacing.m)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            Text((rescued > 0 ? "\(rescued) rescued. " : "") + action.consequence)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(oneRow ? .leading : .center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: oneRow ? .infinity : nil, alignment: .leading)
            Button {
                onContinue()
            } label: {
                Label(action.title(stillRejected), systemImage: action.deletes ? "trash" : "folder")
                    .font(.headline)
            }
            // The app's standard 50 pt capsule (a system bordered button around a 50 pt label was about 64 pt).
            .buttonStyle(DSButtonStyle(kind: action.deletes ? .destructive : .secondary))
            .frame(maxWidth: CGFloat(oneRow ? 300 : BottomActionPairLayout.maxWidth))
            .disabled(stillRejected == 0)
            // Not "Keep": that word is the Keep mark, and this button marks nothing (it only closes Last Look).
            Button("Not Now") { onCancel() }
                .font(.body)
                .frame(minHeight: 44)
                .fixedSize()
        }
        .padding(.horizontal)
        .padding(.vertical, oneRow ? 6 : 10)
        .background(.bar)
    }
}
