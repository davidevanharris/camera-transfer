import SwiftUI
import UIKit

/// "Family Picks" (design spec 10): the best photos with people from the last 7 days of what is open,
/// spread over the week, ready for the Shared Album share sheet. Faces are only detected to score the
/// photos; the screen does not talk about faces, and nobody is recognised or named.
struct CullWeeklyPicksView: View {
    let model: CullSessionModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picks: [CullContentID] = []
    @State private var leftOut: Set<CullContentID> = []
    @State private var shareTarget: CullShareTarget?
    @State private var loaded = false
    @State private var weekTotal = 0
    @State private var looking: CullLookTarget?
    @State private var viewing: GroupCompositeTarget?
    /// Set by Look's "view" and opened once the Look sheet has gone: a full-screen cover presented
    /// while a sheet is still dismissing is often dropped.
    @State private var pendingView: GroupCompositeTarget?

    private var chosen: [CullContentID] { picks.filter { !leftOut.contains($0) } }

    var body: some View {
        NavigationStack {
            Group {
                if loaded && picks.isEmpty {
                    ContentUnavailableView("No Family Picks This Week", systemImage: "person.2",
                                           description: Text(model.isRunning
                                                             ? "Photos with people from the last 7 days appear here once they are analyzed."
                                                             : "Nothing open here has people in it from the last 7 days."))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(picks.count < 3
                                 ? "Not much this week: \(CountText.of(picks.count, "pick")) from \(CountText.of(weekTotal, "photo"))."
                                 : "\(picks.count.formatted()) picked from \(CountText.of(weekTotal, "photo")) this week. Tap one to leave it out.")
                                .font(.body)
                                .monospaced()
                                .fixedSize(horizontal: false, vertical: true)
                            Label("Chosen from what was found: people in the photo, appears sharp, at most 3 a day, one from each burst. Rejected photos are left out.",
                                  systemImage: "sparkles")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if model.isRunning {
                                Label("Still analyzing: the picks may change.", systemImage: "hourglass")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: typeSize.isAccessibilitySize ? 1 : 3), spacing: 6) {
                                ForEach(picks, id: \.self) { id in
                                    cell(id)
                                }
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Family Picks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { CloseButton { dismiss() } }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !picks.isEmpty {
                    BottomActionBar {
                        Button {
                            shareTarget = CullShareTarget(ids: chosen)
                        } label: {
                            Label(chosen.count == 1 ? "Share 1 Photo\u{2026}" : "Share \(chosen.count) Photos\u{2026}", systemImage: "square.and.arrow.up")
                                .font(.headline)
                        }
                        .buttonStyle(.dsPrimary)
                        .frame(maxWidth: CGFloat(BottomActionPairLayout.maxWidth))
                        .disabled(chosen.isEmpty)
                    }
                }
            }
            .sheet(item: $shareTarget) { target in
                CullSharedAlbumSheet(model: model, ids: target.ids)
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
            .task {
                let now = Date()
                picks = CullWeeklyPicks.select(model.weeklyPickCandidates(), now: now)
                weekTotal = model.photoCount(lastDays: 7, now: now)
                loaded = true
            }
        }
    }

    private func cell(_ id: CullContentID) -> some View {
        let included = !leftOut.contains(id)
        return Button {
            if included { leftOut.insert(id) } else { leftOut.remove(id) }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            GeometryReader { geometry in
                CullThumbnail(model: model, id: id, size: geometry.size.width, showsFormat: false)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .opacity(included ? 1 : 0.55)
            .overlay(alignment: .topTrailing) {
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(included ? Color.black : Color.white, included ? Color.accentColor : Color.black.opacity(0.4))
                    .padding(6)
            }
        }
        .buttonStyle(.plain)
        .cullQuickLook(model: model, id: id)
        .overlay(alignment: .topLeading) {
            CullLookButton { looking = CullLookTarget(id: id, among: picks) }
        }
        .accessibilityLabel("\(model.item(id)?.name ?? "Photo"), \(included ? "included" : "left out")")
        .accessibilityAction(named: "Look") { looking = CullLookTarget(id: id, among: picks) }
        .accessibilityHint(included ? "Leaves it out." : "Puts it back in.")
    }
}
