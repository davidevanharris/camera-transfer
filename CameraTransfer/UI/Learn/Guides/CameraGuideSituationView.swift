import SwiftUI

/// One setup: the full settings table, why, what to watch for, where to save it, and "Set Up Step by Step".
struct CameraGuideSituationView: View {
    let guide: CameraGuide
    let situation: CameraGuideSituation
    @State private var showFlow = false

    var body: some View {
        CardScroll {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(guide.camera).font(.footnote).foregroundStyle(.secondary)
                Text(situation.title)
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(situation.summary).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                if !situation.slot.isEmpty {
                    Label("Save it to \(situation.slot)", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.medium))
                }
                Button(CameraGuideWording.stepByStep) { showFlow = true }
                    .buttonStyle(.ds(.primary))
                Text(CameraGuideWording.noWriting)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .guideCard()

            DSSectionHeader(title: "Settings") {
                ShareLink(item: CameraGuideText.situation(guide, situation)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(minHeight: HitTarget.minimum)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(situation.settings.enumerated()), id: \.offset) { index, setting in
                    if index > 0 { Divider() }
                    CameraGuideSettingRow(setting: setting)
                        .padding(.vertical, Spacing.s)
                }
            }
            .guideCard()

            VStack(alignment: .leading, spacing: Spacing.m) {
                LearnParagraph(title: "Why", text: situation.why)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Watch for").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(situation.watchFor, id: \.self) { warning in
                        Label {
                            Text(warning).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "eye")
                        }
                        .font(.subheadline)
                    }
                }
                CameraGuideSourcesText(sources: guide.sources(for: situation.sources))
            }
            .guideCard()
        }
        // The full title is in the first card; long titles would be cut short as a large title.
        .navigationTitle(situation.title)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showFlow) {
            CameraGuideSetupFlowView(guide: guide, situation: situation)
        }
    }
}

/// "Focus mode — C-AF", with where it is and any check note.
struct CameraGuideSettingRow: View {
    let setting: CameraGuideSetting

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            // Name above value, always: long values read in full and every row looks the same.
            Text(setting.name).font(.subheadline).foregroundStyle(.secondary)
            Text(setting.value).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            if let menu = setting.menu, !menu.isEmpty {
                Text(menu).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if setting.check { CameraGuideCheckNote(note: setting.checkNote) }
        }
        .accessibilityElement(children: .combine)
    }
}
