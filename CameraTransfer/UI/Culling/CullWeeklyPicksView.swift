import SwiftUI
import UIKit

/// "This Week's Family Photos": the best photos with people from the last 7 days of what is open, spread
/// over the week, ready to send with the Shared Album share sheet. Faces are only detected (smiles, eyes
/// open); nobody is recognised or named.
struct CullWeeklyPicksView: View {
    let model: CullSessionModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picks: [CullContentID] = []
    @State private var leftOut: Set<CullContentID> = []
    @State private var shareTarget: CullShareTarget?
    @State private var loaded = false

    private var chosen: [CullContentID] { picks.filter { !leftOut.contains($0) } }

    var body: some View {
        NavigationStack {
            Group {
                if loaded && picks.isEmpty {
                    ContentUnavailableView("No Family Photos This Week", systemImage: "person.2",
                                           description: Text(model.isRunning
                                                             ? "Photos with people from the last 7 days appear here once they are analysed."
                                                             : "Nothing open here has people in it from the last 7 days."))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("The best photos with people from the last 7 days: at most 3 a day and one per burst, rejects left out. Tap a photo to leave it out.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if model.isRunning {
                                Label("Still analysing: the picks may change.", systemImage: "hourglass")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 150 : 104), spacing: 8)], spacing: 8) {
                                ForEach(picks, id: \.self) { id in
                                    cell(id)
                                }
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("This Week's Family Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                if !picks.isEmpty {
                    Button {
                        shareTarget = CullShareTarget(ids: chosen)
                    } label: {
                        Label("Share \(chosen.count) to a Shared Album\u{2026}", systemImage: "rectangle.stack.badge.person.crop")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(chosen.isEmpty)
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .background(.bar)
                }
            }
            .sheet(item: $shareTarget) { target in
                CullSharedAlbumSheet(model: model, ids: target.ids)
            }
            .task {
                picks = CullWeeklyPicks.select(model.weeklyPickCandidates(), now: Date())
                loaded = true
            }
        }
    }

    private func cell(_ id: CullContentID) -> some View {
        let included = !leftOut.contains(id)
        let size: CGFloat = typeSize.isAccessibilitySize ? 150 : 104
        return Button {
            if included { leftOut.insert(id) } else { leftOut.remove(id) }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            CullThumbnail(model: model, id: id, size: size)
                .opacity(included ? 1 : 0.35)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: included ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(included ? Color.accentColor : .white)
                        .background(Circle().fill(.black.opacity(0.4)))
                        .padding(4)
                }
        }
        .buttonStyle(.plain)
        .cullQuickLook(model: model, id: id)
        .accessibilityLabel("\(model.item(id)?.name ?? "Photo"), \(included ? "included" : "left out")")
        .accessibilityHint(included ? "Leaves it out of the share." : "Puts it back in.")
    }
}
