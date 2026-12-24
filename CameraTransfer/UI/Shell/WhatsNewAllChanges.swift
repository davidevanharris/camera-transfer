import SwiftUI

/// What's New: every change of the version, grouped, folded away under "All Changes" so the card stays
/// short (its first three lines are the highlights).
struct WhatsNewAllChanges: View {
    let entry: WhatsNewEntry
    @State private var expanded = false

    var body: some View {
        if let sections = entry.sections, !sections.isEmpty {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                            ForEach(section.changes, id: \.self) { line in
                                Label {
                                    Text(line).fixedSize(horizontal: false, vertical: true)
                                } icon: {
                                    Image(systemName: "circle.fill")
                                        .font(.system(size: 6))
                                        .foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                    }
                }
                .padding(.top, Spacing.s)
            } label: {
                Text("All Changes (\(entry.sectionLineCount.formatted()))")
                    .font(.headline)
                    .frame(minHeight: HitTarget.minimum, alignment: .leading)
            }
            .accessibilityHint(expanded ? "Hides the full list" : "Shows every change in this version, by area")
        }
    }
}
