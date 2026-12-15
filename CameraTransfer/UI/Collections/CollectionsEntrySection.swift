import SwiftUI

/// Collections on the Cull tab: Best Photos, Print Picks and the Wildlife Log.
struct CollectionsEntrySection: View {
    @State private var showBest = false
    @State private var showPrint = false
    @State private var showWildlife = false

    var body: some View {
        Section {
            Button { showBest = true } label: {
                row("Best Photos", "sparkles", "The best photos and videos of any dates, judged on this device.")
            }
            .buttonStyle(.plain)
            Button { showPrint = true } label: {
                row("Print Picks", "printer", "Which kept photos are likely to print well at a chosen size.")
            }
            .buttonStyle(.plain)
            Button { showWildlife = true } label: {
                row("Wildlife Log", "bird", "Bursts with possible animals, by general kind.")
            }
            .buttonStyle(.plain)
        } header: {
            Text("Collections")
        }
        .fullScreenCover(isPresented: $showBest) { BestPhotosView(onClose: { showBest = false }) }
        .fullScreenCover(isPresented: $showPrint) { PrintPicksView(onClose: { showPrint = false }) }
        .fullScreenCover(isPresented: $showWildlife) { WildlifeLogView(onClose: { showWildlife = false }) }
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
