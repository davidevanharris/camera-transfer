import SwiftUI

/// Where the Collections rows lead. One value, presented from the screen's root (`collectionsCovers`):
/// a cover attached to a section of a list is attached to each of its rows, and is dismissed when the
/// list rebuilds them.
enum CollectionsDestination: String, Identifiable {
    case best, print, wildlife
    var id: String { rawValue }
}

/// Collections on the Cull tab: Best Photos, Print Picks and the Wildlife Log. The screen that holds the list
/// owns `destination` and presents it with `.collectionsCovers($destination)` on its root.
struct CollectionsEntrySection: View {
    @Binding var destination: CollectionsDestination?

    var body: some View {
        Section {
            Button { destination = .best } label: {
                row("Best Photos", "sparkles", "The best photos and videos of any dates, judged on this device.")
            }
            .buttonStyle(.plain)
            Button { destination = .print } label: {
                row("Print Picks", "printer", "Which kept photos are likely to print well at a chosen size.")
            }
            .buttonStyle(.plain)
            Button { destination = .wildlife } label: {
                row("Wildlife Log", "bird", SpeciesSettings.modelInBuild ? "Animals in your bursts, by kind and species." : "Animals in your bursts, by kind.")
            }
            .buttonStyle(.plain)
        } header: {
            Text("Collections").sectionLabel()
        }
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
        .frame(minHeight: HitTarget.minimum)
        .contentShape(Rectangle())
    }
}

extension View {
    /// Presents the Collections screens from this view, which must be the screen's root and not a row.
    func collectionsCovers(_ destination: Binding<CollectionsDestination?>) -> some View {
        fullScreenCover(item: destination) { which in
            switch which {
            case .best: BestPhotosView(onClose: { destination.wrappedValue = nil })
            case .print: PrintPicksView(onClose: { destination.wrappedValue = nil })
            case .wildlife: WildlifeLogView(onClose: { destination.wrappedValue = nil })
            }
        }
    }
}
