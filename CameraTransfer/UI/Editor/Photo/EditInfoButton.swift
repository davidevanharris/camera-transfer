import SwiftUI

/// A small "i" beside an editor or Save-sheet control: a popover on iPad, a half-height sheet on iPhone,
/// with the topic's title and a few plain sentences (`EditHelpTopic`).
struct InfoButton: View {
    let topic: EditHelpTopic
    /// Opens with the explanation showing (sample screens).
    var startsOpen = false
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Image(systemName: "info.circle")
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("About \(topic.title)")
        .accessibilityIdentifier("editInfo.\(topic.rawValue)")
        .popover(isPresented: $showing) {
            InfoTopicView(topic: topic)
                .presentationCompactAdaptation(.sheet)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.dsSurface)
                .preferredColorScheme(InstrumentTheme.colorScheme)
        }
        .onAppear { if startsOpen || PhotoEditorSampleHost.openInfoTopic == topic { showing = true } }
    }
}

/// The explanation itself: scrolls at the largest text sizes.
struct InfoTopicView: View {
    let topic: EditHelpTopic

    var body: some View {
        // Natural height in an iPad popover; scrolls when the text is larger than the space.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(idealWidth: 360, maxWidth: 420)
        // Top-aligned on the whole sheet (iPhone); the popover keeps its natural size.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(topic.title)
                .font(.headline)
                .foregroundStyle(Color.primary)
                .accessibilityAddTraits(.isHeader)
            Text(topic.body)
                .font(.subheadline)
                .foregroundStyle(Color.dsSecondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
