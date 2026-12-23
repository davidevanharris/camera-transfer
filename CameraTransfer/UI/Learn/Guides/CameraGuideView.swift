import SwiftUI

/// One camera's guide: setups, the things to set first, tips (filtered by kind of photography), looks,
/// saving and loading settings, the checklist and the sources.
struct CameraGuideView: View {
    let guide: CameraGuide
    /// An item to open and scroll to (a search hit).
    var focus: String?
    @State private var genre: Genre?
    @State private var expanded: Set<String> = []
    @State private var situation: CameraGuideSituation?
    @State private var showAllSources = false

    init(guide: CameraGuide, focus: String? = nil) {
        self.guide = guide
        self.focus = focus
        _expanded = State(initialValue: focus.map { [$0] } ?? [])
    }

    /// The kinds of photography the tips cover, in the enum's order.
    private var genres: [Genre] {
        let used = Set(guide.tips.flatMap(\.genres))
        return Genre.allCases.filter(used.contains)
    }

    private var shownTips: [CameraGuideItem] {
        guard let genre else { return guide.tips }
        return guide.tips.filter { $0.genres.contains(genre) || $0.genres.contains(.general) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            CardScroll {
                introCard
                setUpSection
                section(CameraGuideWording.quickStartHeader, items: guide.quickStart, numbered: true)
                tipsSection
                if !guide.looks.isEmpty { looksSection }
                transferSection
                checklistSection
                sourcesSection
            }
            .onAppear {
                if let focus {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        proxy.scrollTo(focus, anchor: .top)
                    }
                }
            }
        }
        .navigationTitle(guide.shortName)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                // A toolbar menu (on the screen root, never in a row).
                Menu {
                    Picker("Kind of photography", selection: $genre) {
                        Text("All tips").tag(Genre?.none)
                        ForEach(genres) { genre in
                            Text(genre.title).tag(Genre?.some(genre))
                        }
                    }
                } label: {
                    Label("Filter Tips", systemImage: genre == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
            }
        }
        .navigationDestination(item: $situation) { situation in
            CameraGuideSituationView(guide: guide, situation: situation)
        }
    }

    // MARK: Sections

    private var introCard: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(guide.camera).font(.headline)
            Text(guide.intro).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Text(guide.firmware).font(.footnote).foregroundStyle(.secondary)
            Label {
                Text(CameraGuideWording.notChecked).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "checkmark.seal")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            ForEach(guide.variants, id: \.self) { variant in
                Label {
                    Text("\(variant.name): \(variant.note)").fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .guideCard()
    }

    @ViewBuilder
    private var setUpSection: some View {
        DSSectionHeader(title: CameraGuideWording.setUpHeader, subtitle: "Pick what you're shooting")
        VStack(spacing: Spacing.s) {
            ForEach(guide.situations) { item in
                Button {
                    situation = item
                } label: {
                    NavigationRowLabel(title: item.title, subtitle: item.summary, symbol: CameraGuideStyle.symbol(item.genre),
                                       tint: CameraGuideStyle.tint(guide), value: item.slot.isEmpty ? nil : item.slot)
                        .padding(.horizontal, Spacing.l)
                        .padding(.vertical, Spacing.s)
                        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
                .buttonStyle(.plain)
                .id(item.id)
            }
        }
    }

    @ViewBuilder
    private var tipsSection: some View {
        DSSectionHeader(title: CameraGuideWording.tipsHeader,
                        subtitle: genre.map { "\($0.title) · \(shownTips.count) tips" } ?? "\(guide.tips.count) tips")
        ForEach(CameraGuideItem.Topic.allCases, id: \.self) { topic in
            let items = shownTips.filter { $0.topic == topic }
            if !items.isEmpty {
                Text(topic.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(items) { item in
                    CameraGuideItemCard(guide: guide, item: item, isExpanded: expansion(item.id))
                        .id(item.id)
                }
            }
        }
    }

    private func section(_ title: String, items: [CameraGuideItem], numbered: Bool) -> some View {
        Group {
            DSSectionHeader(title: title)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                CameraGuideItemCard(guide: guide, item: item, number: numbered ? index + 1 : nil, isExpanded: expansion(item.id))
                    .id(item.id)
            }
        }
    }

    @ViewBuilder
    private var looksSection: some View {
        DSSectionHeader(title: CameraGuideWording.looksHeader, subtitle: "Exact values to enter on the camera")
        ForEach(guide.looks) { look in
            CameraGuideLookCard(guide: guide, look: look)
                .id(look.id)
        }
    }

    @ViewBuilder
    private var transferSection: some View {
        DSSectionHeader(title: CameraGuideWording.transferHeader)
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(guide.settingsTransfer.summary).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Label {
                Text(guide.settingsTransfer.whyNot).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "lock.shield")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .guideCard()
        ForEach(guide.settingsTransfer.options) { option in
            CameraGuideTransferCard(guide: guide, option: option, isExpanded: expansion(option.id))
                .id(option.id)
        }
    }

    @ViewBuilder
    private var checklistSection: some View {
        DSSectionHeader(title: CameraGuideWording.checklistHeader) {
            ShareLink(item: CameraGuideText.checklist(guide)) {
                Label("Share or Print", systemImage: "square.and.arrow.up")
                    .frame(minHeight: HitTarget.minimum)
            }
        }
        ForEach(guide.checklist, id: \.self) { group in
            CameraGuideChecklistCard(guideID: guide.id, group: group)
        }
    }

    @ViewBuilder
    private var sourcesSection: some View {
        DSSectionHeader(title: CameraGuideWording.sourcesHeader, subtitle: CameraGuideWording.noLinks)
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button {
                showAllSources.toggle()
            } label: {
                HStack {
                    Text(showAllSources ? "Hide the list" : "Show all \(guide.sources.count) sources")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(showAllSources ? 0 : -90))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showAllSources {
                ForEach(guide.sources) { source in
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(source.kindLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(source.citation)
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .guideCard()
    }

    private func expansion(_ id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { isOn in
                    if isOn { expanded.insert(id) } else { expanded.remove(id) }
                })
    }
}

extension CameraGuideStyle {
    static func symbol(_ genre: Genre) -> String {
        switch genre {
        case .birds: return "bird"
        case .wildlife: return "pawprint"
        case .macro: return "ladybug"
        case .landscape: return "mountain.2"
        case .astro: return "moon.stars"
        case .street: return "figure.walk"
        case .portrait: return "person.crop.square"
        case .family: return "figure.2.and.child.holdinghands"
        case .kids: return "figure.run"
        case .sports: return "sportscourt"
        case .travel: return "suitcase"
        case .architecture: return "building.columns"
        case .food: return "fork.knife"
        case .blackAndWhite: return "circle.lefthalf.filled"
        case .longExposure: return "water.waves"
        case .video: return "video"
        case .lowLight: return "moon"
        case .underwater: return "drop"
        case .general: return "camera"
        }
    }
}

extension View {
    /// The card look used across the guide screens.
    func guideCard() -> some View {
        padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// Plain-text versions for sharing or printing.
enum CameraGuideText {
    static func checklist(_ guide: CameraGuide) -> String {
        var lines = ["\(guide.camera): checklist", ""]
        for group in guide.checklist {
            lines.append(group.title)
            lines += group.items.map { "[ ] \($0)" }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    static func situation(_ guide: CameraGuide, _ situation: CameraGuideSituation) -> String {
        var lines = ["\(guide.camera): \(situation.title)", situation.summary, ""]
        for setting in situation.settings {
            var line = "[ ] \(setting.name): \(setting.value)"
            if let menu = setting.menu, !menu.isEmpty { line += " (\(menu))" }
            if setting.check { line += " (check on your camera)" }
            lines.append(line)
        }
        if !situation.slot.isEmpty { lines += ["", "Save to \(situation.slot)."] }
        return lines.joined(separator: "\n")
    }
}
