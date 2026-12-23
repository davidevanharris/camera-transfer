import SwiftUI

/// "Check on your camera" with what to check.
struct CameraGuideCheckNote: View {
    let note: String?

    var body: some View {
        Label {
            Text(note.map { "\(CameraGuideWording.checkOnCamera): \($0)" } ?? CameraGuideWording.checkOnCamera)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .font(.footnote)
        .foregroundStyle(Color.dsWarning)
        .accessibilityElement(children: .combine)
    }
}

/// One cited source: a link that opens in Safari when it has a safe address (`CameraGuideSource.link`),
/// plain selectable text otherwise. The app itself fetches nothing.
struct CameraGuideSourceCitation: View {
    let source: CameraGuideSource
    /// Puts the kind ("Video") in front of the VoiceOver label, for lists that show it above.
    var showsKind = false
    var textStyle: HierarchicalShapeStyle = .secondary

    var body: some View {
        if let url = source.link {
            Link(destination: url) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(source.citation)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "safari")
                        .imageScale(.small)
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(CameraGuideWording.sourceLabel(source, kind: showsKind))
            .accessibilityAddTraits(.isLink)
        } else {
            Text(source.citation)
                .font(.footnote)
                .foregroundStyle(textStyle)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityLabel(CameraGuideWording.sourceLabel(source, kind: showsKind))
        }
    }
}

/// Every source of a guide with its kind ("Video") above it: the list at the end of a guide.
struct CameraGuideSourceList: View {
    let guide: CameraGuide

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(guide.sources) { source in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(source.kindLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    CameraGuideSourceCitation(source: source, showsKind: true, textStyle: .primary)
                }
            }
        }
    }
}

/// The sources an entry cites, collapsed to "Sources (3)" until tapped.
struct CameraGuideSourcesText: View {
    let sources: [CameraGuideSource]
    @State private var isExpanded = false

    var body: some View {
        if !sources.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: Spacing.xs) {
                        Text(sources.count == 1 ? "Source" : "Sources (\(sources.count))")
                        Image(systemName: "chevron.down")
                            .imageScale(.small)
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                            .accessibilityHidden(true)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                if isExpanded {
                    ForEach(sources) { source in
                        CameraGuideSourceCitation(source: source)
                    }
                }
            }
        }
    }
}

/// A quick-start item or tip: title and detail; expanded, where it is in the menus and the sources.
struct CameraGuideItemCard: View {
    let guide: CameraGuide
    let item: CameraGuideItem
    var number: Int?
    @Binding var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { isExpanded.toggle() }
            } label: {
                HStack(alignment: .top, spacing: Spacing.m) {
                    if let number {
                        Text("\(number)")
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 22, alignment: .trailing)
                    }
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(item.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(item.detail)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(isExpanded ? nil : 2)
                            .fixedSize(horizontal: false, vertical: isExpanded)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded {
                if let menu = item.menu, !menu.isEmpty {
                    Label(menu, systemImage: "list.bullet.indent")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if item.check { CameraGuideCheckNote(note: item.checkNote) }
                CameraGuideSourcesText(sources: guide.sources(for: item.sources))
            } else if item.check {
                CameraGuideCheckNote(note: nil)
            }
        }
        .guideCard()
    }
}

/// A look with its exact values.
struct CameraGuideLookCard: View {
    let guide: CameraGuide
    let look: CameraGuideLook

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(look.name).font(.body.weight(.semibold))
                Spacer()
                if !look.slot.isEmpty {
                    StatusPill(text: look.slot, symbol: "square.and.arrow.down")
                }
            }
            Text("Based on \(look.base)").font(.footnote).foregroundStyle(.secondary)
            Text(look.description).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: Spacing.m, verticalSpacing: Spacing.xs) {
                ForEach(look.parameters, id: \.self) { parameter in
                    GridRow {
                        Text(parameter.name).font(.subheadline).foregroundStyle(.secondary)
                        Text(parameter.value).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                }
            }
            .padding(Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.dsInset, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            if look.check { CameraGuideCheckNote(note: look.checkNote) }
            CameraGuideSourcesText(sources: guide.sources(for: look.sources))
        }
        .guideCard()
    }
}

/// One way to save or load settings, with its steps.
struct CameraGuideTransferCard: View {
    let guide: CameraGuide
    let option: CameraGuideTransfer.Option
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: Spacing.m) {
                    IconTile(symbol: option.kind.symbol, tint: option.kind == .notAvailable ? .gray : .teal, size: 36)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(option.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        Text("\(option.kind.title) · \(option.confidence.label)")
                            .font(.footnote)
                            .foregroundStyle(option.confidence == .unsure ? Color.dsWarning : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    ForEach(Array(option.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                            Text("\(index + 1).").font(.subheadline.weight(.semibold)).monospacedDigit()
                            Text(step).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                LearnParagraph(title: "Limits", text: option.limits)
                CameraGuideSourcesText(sources: guide.sources(for: option.sources))
            }
        }
        .guideCard()
    }
}

/// A checklist group with ticks that stay until cleared.
struct CameraGuideChecklistCard: View {
    let guideID: String
    let group: CameraGuide.ChecklistGroup
    @State private var ticked: Set<Int> = []

    private var key: String { "cameraGuideChecklist.\(guideID).\(group.title)" }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text(group.title).font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if !ticked.isEmpty {
                    Button("Clear") {
                        ticked = []
                        save()
                    }
                    .font(.subheadline)
                    .frame(minHeight: HitTarget.minimum)
                }
            }
            ForEach(Array(group.items.enumerated()), id: \.offset) { index, item in
                Button {
                    if ticked.contains(index) { ticked.remove(index) } else { ticked.insert(index) }
                    save()
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        Image(systemName: ticked.contains(index) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(ticked.contains(index) ? Color.dsSuccess : .secondary)
                        Text(item)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(ticked.contains(index) ? .isSelected : [])
            }
        }
        .guideCard()
        .onAppear {
            ticked = Set((UserDefaults.standard.array(forKey: key) as? [Int]) ?? [])
        }
    }

    private func save() {
        if ticked.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(Array(ticked), forKey: key)
        }
    }
}
