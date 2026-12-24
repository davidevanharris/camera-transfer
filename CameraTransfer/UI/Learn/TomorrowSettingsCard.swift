import SwiftUI

/// Tomorrow's settings under a finished Cull and on the Learn home: the day's most common fault in numbers and
/// one matching setup from that camera's guide (`TomorrowSettings`). Under Cull it is worked out from the
/// session's cached analysis and decisions, off the main thread, and saved for the Learn home; on the Learn
/// home the saved one is shown. With nothing honest to say it takes no space.
struct TomorrowSettingsSlot: View {
    enum Source {
        /// A finished cull: works the card out and saves it for the Learn home.
        case session(CullSessionModel)
        /// The Learn home: the latest saved card (up to a week old).
        case saved
    }

    let source: Source
    /// A card of its own on this surface (a screen); nil inside a list row, which is the card already.
    var surface: Color?
    /// Space above the card, only when there is one.
    var spacingAbove: CGFloat = 0
    /// Opens the setup in the screen's own navigation; nil presents it in a sheet.
    var openSetup: ((CameraGuideRoute) -> Void)?

    @State private var finding: TomorrowSettings.Finding?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presented: PresentedRoute?

    var body: some View {
        Group {
            if let finding {
                let card = TomorrowSettings.card(finding)
                let content = TomorrowSettingsCard(card: card, open: open) {
                    TomorrowSettingsStore().hide(signature: card.signature)
                    withAnimation(reduceMotion ? nil : .default) { self.finding = nil }
                }
                Group {
                    if let surface {
                        content
                            .padding(Spacing.l)
                            .background(surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                            .padding(.horizontal, Spacing.screen)
                    } else {
                        content
                    }
                }
                .padding(.top, spacingAbove)
            } else {
                // Takes no space; it is here so the card is looked up.
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
        }
        .task(id: taskKey) { await load() }
        .sheet(item: $presented) { item in
            NavigationStack {
                CameraGuideDestination(library: .shared, route: item.route)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { presented = nil }
                        }
                    }
            }
        }
    }

    private var taskKey: String {
        switch source {
        case .session(let model): return "session|\(model.scopedItems.count)|\(model.decisions.count)"
        case .saved: return "saved"
        }
    }

    private func open(_ route: CameraGuideRoute) {
        if let openSetup { openSetup(route) } else { presented = PresentedRoute(route: route) }
    }

    @MainActor
    private func load() async {
        if SampleMode.isActive {
            finding = TomorrowSettingsSamples.finding()
            return
        }
        switch source {
        case .saved:
            finding = await Task.detached(priority: .utility) { TomorrowSettingsStore().latest() }.value
        case .session(let model):
            let items = model.scopedItems
            var ranks: [CullContentID: FrameRank] = [:]
            var burstKinds: [CullContentID: SubjectKindEvidence] = [:]
            for burst in model.bursts {
                ranks.merge(burst.ranks) { current, _ in current }
                if let kind = burst.kind {
                    for id in burst.frameIDs { burstKinds[id] = kind }
                }
            }
            let analyses = model.analyses
            let decisions = model.decisions
            finding = await Task.detached(priority: .utility) {
                let frames = TomorrowSettings.frames(items: items, ranks: ranks, burstKinds: burstKinds,
                                                     frameKinds: analyses.compactMapValues(\.kind), decisions: decisions)
                guard let finding = TomorrowSettings.finding(frames) else { return nil }
                let store = TomorrowSettingsStore()
                guard !store.isHidden(finding) else { return nil }
                store.save(finding)
                return finding
            }.value
        }
    }

    private struct PresentedRoute: Identifiable {
        let route: CameraGuideRoute
        var id: CameraGuideRoute { route }
    }
}

/// The fault in numbers, one setup to try with its key settings, and a button that opens it.
struct TomorrowSettingsCard: View {
    let card: TomorrowSettings.Card
    let open: (CameraGuideRoute) -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Label {
                    Text(card.title).font(.subheadline.weight(.semibold))
                } icon: {
                    Image(systemName: "sunrise").foregroundStyle(Color.accentColor)
                }
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .padding(.vertical, -Spacing.m)
                .accessibilityLabel(TomorrowSettings.Wording.hide)
            }
            Text(card.headline)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if let suggestion = card.suggestion {
                Text(suggestion)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !card.settings.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    ForEach(card.settings, id: \.name) { setting in
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                                Text(setting.name).foregroundStyle(.secondary)
                                Spacer(minLength: Spacing.s)
                                Text(setting.value).multilineTextAlignment(.trailing)
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(setting.name).foregroundStyle(.secondary)
                                Text(setting.value).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .font(.footnote)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(Spacing.s)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
            }
            if let slotNote = card.slotNote {
                Text(slotNote).font(.footnote).foregroundStyle(.secondary)
            }
            if let guideID = card.guideID, let situationID = card.situationID {
                Button {
                    open(.situation(guide: guideID, situation: situationID))
                } label: {
                    Label(TomorrowSettings.Wording.openSetup, systemImage: "book.pages")
                }
                .buttonStyle(.ds(.tinted, fullWidth: false, compact: true))
                .accessibilityHint("Opens this setup in the camera guide")
                .padding(.top, Spacing.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Screenshot mode and previews: a made-up finding (no real photos).
enum TomorrowSettingsSamples {
    static func finding(now: Date = Date()) -> TomorrowSettings.Finding {
        TomorrowSettings.Finding(outcome: .fault, day: Calendar.current.startOfDay(for: now), count: 38, total: 120,
                                 subject: .bird, fault: .motionBlur, slowShutter: 1.0 / 500, cameraLabel: nil,
                                 guideID: "om-3", situationID: "birds-in-flight", madeAt: now)
    }
}

#Preview("Tomorrow's settings") {
    List {
        Section(header: Text("Result").sectionLabel()) {
            TomorrowSettingsCard(card: TomorrowSettings.card(TomorrowSettingsSamples.finding()), open: { _ in }, dismiss: {})
        }
    }
}
