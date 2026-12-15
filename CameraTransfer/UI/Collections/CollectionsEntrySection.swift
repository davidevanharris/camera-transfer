import SwiftUI

/// Collections on the Cull tab: Best Photos (and, as they are added, Print Picks and the Wildlife Log).
struct CollectionsEntrySection: View {
    @State private var showBest = false

    var body: some View {
        Section {
            Button { showBest = true } label: {
                row("Best Photos", "sparkles", "The best photos and videos of any dates, judged on this device.")
            }
            .buttonStyle(.plain)
        } header: {
            Text("Collections")
        }
        .fullScreenCover(isPresented: $showBest) { BestPhotosView(onClose: { showBest = false }) }
    }

    private func row(_ title: String, _ symbol: String, _ detail: String) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.tint).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
