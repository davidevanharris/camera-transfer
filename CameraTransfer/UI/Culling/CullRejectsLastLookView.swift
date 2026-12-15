import SwiftUI

/// "Rejects: Last Look": shown before rejects are moved aside, put in the Rejects album or deleted. Every
/// reject, the ones most likely rejected by mistake first, with the reason. One tap rescues a photo (it
/// becomes Keep, the review's own decision); nothing is moved or deleted here.
struct CullRejectsLastLookView: View {
    let model: CullSessionModel
    /// What happens next ("Move Rejected Photos"), for the Continue button.
    let actionTitle: String
    let onContinue: () -> Void
    let onCancel: () -> Void

    @State private var entries: [CullRejectsReview.Entry] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    private var rescued: Int { entries.filter { model.decision($0.id) == .keep }.count }
    private var stillRejected: Int { entries.filter { model.decision($0.id) == .reject }.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Before anything happens to your rejects, here they are, the ones most likely rejected by mistake first. Tap Rescue to keep a photo.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 150 : 108), spacing: 10)], spacing: 14) {
                        ForEach(entries, id: \.id) { entry in
                            cell(entry)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Rejects: Last Look")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel() }
                }
            }
            // The decision is in thumb reach.
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        onContinue()
                    } label: {
                        Text(stillRejected == 0 ? "Nothing Left to Act On" : "Continue: \(actionTitle)")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(stillRejected == 0)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(.bar)
            }
            .task {
                entries = model.rejectsForLastLook()
            }
        }
    }

    private var summary: String {
        var text = "\(stillRejected) rejected"
        if rescued > 0 { text += ", \(rescued) rescued (now kept)" }
        return text + ". The next step still asks you to confirm."
    }

    private func cell(_ entry: CullRejectsReview.Entry) -> some View {
        let isRescued = model.decision(entry.id) == .keep
        return VStack(alignment: .leading, spacing: 4) {
            CullThumbnail(model: model, id: entry.id, size: typeSize.isAccessibilitySize ? 150 : 108)
                .overlay(CullDecisionBorder(decision: model.decision(entry.id), lineWidth: 3))
                .opacity(isRescued ? 1 : 0.8)
                .cullQuickLook(model: model, id: entry.id)
            Text(model.item(entry.id)?.name ?? "")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            if !entry.reasons.isEmpty {
                Text(entry.reasons.joined(separator: " \u{00B7} "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                if isRescued {
                    model.setDecision(.reject, for: entry.id)
                    CullHaptics.decided(.reject)
                } else {
                    model.setDecision(.keep, for: entry.id)
                    CullHaptics.decided(.keep)
                }
            } label: {
                Label(isRescued ? "Rescued" : "Rescue", systemImage: isRescued ? "checkmark.circle.fill" : "arrow.uturn.up")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .tint(isRescued ? .green : .accentColor)
            .accessibilityLabel(isRescued ? "Rescued \(model.item(entry.id)?.name ?? ""). Tap to reject again." : "Rescue \(model.item(entry.id)?.name ?? "") (keep it)")
        }
    }
}
