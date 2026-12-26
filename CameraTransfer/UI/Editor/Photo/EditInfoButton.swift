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
        .infoPopover(isPresented: $showing) {
            InfoTopicView(topic: topic)
        }
        .onAppear { if startsOpen || PhotoEditorSampleHost.openInfoTopic == topic { showing = true } }
    }
}

extension View {
    /// How every "i" opens its explanation: a popover on iPad, a half-height sheet on iPhone.
    func infoPopover<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        popover(isPresented: isPresented) {
            content()
                .presentationCompactAdaptation(.sheet)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.dsSurface)
                .preferredColorScheme(InstrumentTheme.colorScheme)
        }
    }
}

/// The same "i" for a place in the app (Home's Go To rows): its name and a few plain points of what you can
/// do there.
struct InfoPointsButton: View {
    let title: String
    let points: [String]
    let accessibilityLabel: String
    var accessibilityID: String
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
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityID)
        .infoPopover(isPresented: $showing) {
            InfoPointsView(title: title, points: points)
        }
        .onAppear { if startsOpen { showing = true } }
    }
}

/// A title and a short list of points; scrolls at the largest text sizes.
struct InfoPointsView: View {
    let title: String
    let points: [String]

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(idealWidth: 360, maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.primary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Spacing.s) {
                ForEach(points, id: \.self) { point in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        Text("\u{2022}").accessibilityHidden(true)
                        Text(point).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.dsSecondaryLabel)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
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
