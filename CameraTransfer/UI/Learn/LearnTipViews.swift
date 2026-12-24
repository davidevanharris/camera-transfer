import SwiftUI
import Photos
import ImageIO

/// One tip: the headline and what the app saw; expanded, the evidence, examples, why it matters, what to
/// try (set apart in its own box), "Going further" for someone who knows the skill well, how the app will
/// know it improved, the matching guide setup, "Look it up in the manual" (the page in your own manual that
/// names the setting) or "Open in Manual", and "Got it" / "Not useful".
struct LearnTipCard: View {
    let tip: LearnTip
    @Binding var isExpanded: Bool
    var manual: LearnManual?
    var openManual: ((LearnManual, String?) -> Void)?
    var feedback: ((LearnFeedback.Verdict) -> Void)?
    /// Personal: why this tip is near the top, a "Why this works" explanation, and whether to show the basics.
    var reason: String? = nil
    var explainer: String? = nil
    var showsWhy = true
    /// Opens the matching setup in this camera's guide (Camera Guides), when there is one.
    var openSetup: ((CameraGuideRoute) -> Void)? = nil
    /// "Going further": the next step for someone who knows this skill well (from the quiz).
    var advancedTip: String? = nil
    /// Opens your manual at the page that names the tip's setting, with the setting's name.
    var openManualPage: ((LearnManualPageMatch, String) -> Void)? = nil
    /// The page of your manual that names the tip's setting, when there is one (looked up off the main thread).
    @State private var manualPage: LearnManualPageMatch?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { isExpanded.toggle() }
            } label: {
                header
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(isExpanded ? "Hides the details" : "Shows the evidence and what to try")
            if isExpanded {
                details
                    .transition(.opacity)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .task(id: "\(tip.id)|\(manual?.id.uuidString ?? "")") {
            guard openManualPage != nil, tip.kind != .goingWell, let term = tip.manualSearch else {
                manualPage = nil
                return
            }
            manualPage = await LearnManualLookup.pageAsync(cameraKey: tip.camera.key, phrase: term)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            // At accessibility sizes the symbol leaves the text its whole width.
            if !typeSize.isAccessibilitySize {
                Image(systemName: LearnTipStyle.symbol(tip))
                    .font(.title3)
                    .foregroundStyle(LearnTipStyle.tint(tip))
                    .frame(width: 28)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(tip.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(tip.camera.name) · \(tip.topic.title)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                LearnSeenLine(text: tip.finding)
                if let reason {
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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

    @ViewBuilder
    private var details: some View {
        Text(tip.basis)
            .font(.footnote)
            .foregroundStyle(.secondary)
        if !tip.evidence.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.s) {
                ForEach(tip.evidence, id: \.self) { evidence in
                    LearnEvidenceBar(evidence: evidence)
                }
            }
        }
        if let chart = tip.chart {
            LearnBarChart(chart: chart)
        }
        if !tip.examples.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Examples from your photos").font(.subheadline.weight(.semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.s) {
                        ForEach(tip.examples, id: \.self) { ref in
                            LearnThumbnail(ref: ref)
                                .frame(width: 88, height: 88)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                        }
                    }
                }
            }
        }
        if let explainer {
            LearnParagraph(title: "Why this works", text: explainer)
        }
        if showsWhy {
            LearnParagraph(title: "Why it matters", text: tip.why)
        }
        LearnTryThisBox(title: tip.kind == .goingWell ? "Next" : "Try next time", text: tip.tryThis)
        if let advancedTip {
            LearnParagraph(title: "Going further", text: advancedTip)
        }
        if !tip.check.isEmpty {
            Label {
                Text(tip.check).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "checkmark.seal").foregroundStyle(.secondary)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("How you'll know: \(tip.check)")
        }
        if let openSetup, tip.kind != .goingWell, let match = LearnTipSetup.match(for: tip) {
            Button {
                openSetup(.situation(guide: match.guide.id, situation: match.situation.id))
            } label: {
                Label("Setup: \(match.situation.title)", systemImage: "book.pages")
            }
            .buttonStyle(.ds(.tinted, fullWidth: false, compact: true))
            .accessibilityHint("Opens the settings for this in the \(match.guide.shortName) guide")
        }
        actions
    }

    @ViewBuilder
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.s) { actionButtons }
            VStack(alignment: .leading, spacing: Spacing.s) { actionButtons }
        }
        if manual == nil, manualPage == nil, let term = tip.manualSearch, tip.kind != .goingWell {
            Text("Add this camera's manual in Camera Manuals to jump to \u{201C}\(term)\u{201D}.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if let manualPage, let openManualPage, let term = tip.manualSearch {
            Button {
                openManualPage(manualPage, term)
            } label: {
                Label("Look it up in the manual", systemImage: "book")
            }
            .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
            .accessibilityHint("Opens \(manualPage.manual.title) at \(manualPage.pageLabel.lowercased())")
        } else if let manual, let openManual, tip.manualSearch != nil {
            Button {
                openManual(manual, tip.manualSearch)
            } label: {
                Label("Open in Manual", systemImage: "book")
            }
            .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
        }
        if let feedback {
            Button("Got It") { feedback(.gotIt) }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            Button("Not Useful") { feedback(.notUseful) }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
        }
    }
}

/// The guide setup a tip opens: the situation that lists the tip's rule, else the one the rule names for
/// this camera's guide.
enum LearnTipSetup {
    static func match(for tip: LearnTip, library: CameraGuideLibrary = .shared) -> (guide: CameraGuide, situation: CameraGuideSituation)? {
        if let listed = library.setup(forRule: tip.ruleID, camera: tip.camera) { return listed }
        guard let guide = library.guide(for: tip.camera), let id = tip.setups[guide.id],
              let situation = guide.situation(id) else { return nil }
        return (guide, situation)
    }
}

/// "What the app saw": the finding, with an icon that marks it as evidence from your own photos.
struct LearnSeenLine: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "chart.bar.xaxis")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("What the app saw: \(text)")
    }
}

/// "Try next time": the suggestion, in its own tinted box so it never reads as part of the evidence.
struct LearnTryThisBox: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Label(title, systemImage: "lightbulb")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

enum LearnTipStyle {
    static func symbol(_ tip: LearnTip) -> String {
        switch tip.kind {
        case .problem: return tip.topic.symbol
        case .feature: return "lightbulb"
        case .goingWell: return "checkmark.circle.fill"
        }
    }

    static func tint(_ tip: LearnTip) -> Color {
        switch tip.kind {
        case .problem: return .orange
        case .feature: return .accentColor
        case .goingWell: return .green
        }
    }
}

struct LearnParagraph: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A labelled share bar ("Blurred at 1/250 s or slower — 31 of 80 (39%)").
struct LearnEvidenceBar: View {
    let evidence: LearnEvidence

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(evidence.label)
                    Spacer(minLength: Spacing.s)
                    Text(evidence.detail).monospacedDigit().foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(evidence.label)
                    Text(evidence.detail).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.dsFill)
                    Capsule().fill(Color.accentColor)
                        .frame(width: max(4, proxy.size.width * min(1, max(0, evidence.share))))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A small histogram: one bar per bin, the bins a tip is about in the accent colour.
struct LearnBarChart: View {
    let chart: LearnChart
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let maxValue = max(chart.values.max() ?? 0, 1)
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(chart.title).font(.subheadline.weight(.semibold))
            if chart.values.count == 24 && !typeSize.isAccessibilitySize {
                columns(maxValue: maxValue, showEvery: 6)
            } else {
                rows(maxValue: maxValue)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chart.title)
        .accessibilityValue(zip(chart.labels, chart.values).filter { $0.1 > 0 }.map { "\($0.0): \($0.1)" }.joined(separator: ", "))
    }

    /// Horizontal bars with labels (readable at every text size).
    private func rows(maxValue: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            ForEach(Array(chart.values.enumerated()), id: \.offset) { index, value in
                if value > 0 || chart.highlighted.contains(index) {
                    HStack(spacing: Spacing.s) {
                        Text(index < chart.labels.count ? chart.labels[index] : "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 90, alignment: .leading)
                        GeometryReader { proxy in
                            Capsule()
                                .fill(chart.highlighted.contains(index) ? Color.accentColor : Color.secondary.opacity(0.4))
                                .frame(width: max(3, proxy.size.width * CGFloat(value) / CGFloat(maxValue)))
                        }
                        .frame(height: 8)
                        Text(LearnText.count(value))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                }
            }
        }
    }

    /// Vertical columns (the 24 hours).
    private func columns(maxValue: Int, showEvery: Int) -> some View {
        VStack(spacing: Spacing.xxs) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(chart.values.enumerated()), id: \.offset) { index, value in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(chart.highlighted.contains(index) ? Color.accentColor : Color.secondary.opacity(0.4))
                        .frame(height: max(2, 60 * CGFloat(value) / CGFloat(maxValue)))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 60, alignment: .bottom)
            HStack(spacing: 2) {
                ForEach(Array(chart.labels.enumerated()), id: \.offset) { index, label in
                    Text(index % showEvery == 0 ? label : "")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

/// A local thumbnail of an example photo: Photos (on this device only, never from iCloud) or a file
/// kept in this app.
struct LearnThumbnail: View {
    let ref: LearnPhotoRef
    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        ZStack {
            Color.dsFill
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if missing {
                Image(systemName: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .accessibilityLabel("Example photo")
        .task(id: ref) {
            let loaded = await LearnThumbnailLoader.load(ref, size: 200)
            image = loaded
            missing = loaded == nil
        }
    }
}

enum LearnThumbnailLoader {
    /// Sample mode draws these.
    @MainActor static var sampleImages: [LearnPhotoRef: UIImage] = [:]

    @MainActor
    static func load(_ ref: LearnPhotoRef, size: CGFloat) async -> UIImage? {
        if let sample = sampleImages[ref] { return sample }
        switch ref {
        case .photos(let identifier):
            guard PhotoAccess.hasFullLibrary(),
                  let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return nil }
            let result = await PhotosImageRequest.request(asset, targetSize: CGSize(width: size * 3, height: size * 3),
                                                          deliveryMode: .opportunisticSingle, network: false)
            return result.image.map { UIImage(cgImage: $0) }
        case .file(let relative):
            let url = LibraryStore.shared.documentsURL.appendingPathComponent(relative)
            return await Task.detached(priority: .utility) { () -> UIImage? in
                let options = [kCGImageSourceShouldCache: false] as CFDictionary
                guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: Int(size * 3)
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary).map { UIImage(cgImage: $0) }
            }.value
        }
    }
}
