import SwiftUI

/// Settings › Sharing: one row that opens the creator and copyright page.
struct CreatorCreditSettingsSection: View {
    @AppStorage(CreatorCredit.Key.creator) private var creator = ""
    @AppStorage(CreatorCredit.Key.copyright) private var copyright = ""

    var body: some View {
        Section {
            NavigationLink {
                CreatorCreditPage()
            } label: {
                LabeledContent {
                    Text(summary).lineLimit(1)
                } label: {
                    SettingsLabel(title: "Name on Shared Copies", symbol: "signature", tint: .brown)
                }
            }
        } header: {
            Text("Sharing").sectionLabel()
        } footer: {
            Text("Adds your name and copyright to copies you share or save. Originals are not changed.")
        }
    }

    private var summary: String {
        CreatorCredit(creator: creator, copyright: copyright).isEmpty ? "Off" : "On"
    }
}

/// Creator, copyright and the optional watermark for shared copies.
struct CreatorCreditPage: View {
    @AppStorage(CreatorCredit.Key.creator) private var creator = ""
    @AppStorage(CreatorCredit.Key.copyright) private var copyright = ""
    @AppStorage(CreatorCredit.Key.watermarkOn) private var watermarkOn = false
    @AppStorage(CreatorCredit.Key.corner) private var corner: WatermarkCorner = .bottomRight
    @AppStorage(CreatorCredit.Key.size) private var size: WatermarkSize = .small

    private var credit: CreatorCredit {
        CreatorCredit(creator: creator, copyright: copyright, watermarkOn: watermarkOn, corner: corner, size: size)
    }

    var body: some View {
        Form {
            Section {
                TextField("Creator", text: $creator, prompt: Text("Your name"))
                    .textContentType(.name)
                    .autocorrectionDisabled()
                    .frame(minHeight: HitTarget.minimum)
                    .accessibilityLabel("Creator")
                TextField("Copyright", text: $copyright, prompt: Text("For example, \u{00A9} 2026 Your Name"))
                    .autocorrectionDisabled()
                    .frame(minHeight: HitTarget.minimum)
                    .accessibilityLabel("Copyright")
            } header: {
                Text("Creator and Copyright").sectionLabel()
            } footer: {
                Text("Written into the details of every copy this app shares, exports or saves as a new photo. Leave both empty to add nothing. Your originals are never changed.")
            }

            Section {
                Toggle("Watermark", isOn: $watermarkOn)
                    .frame(minHeight: HitTarget.minimum)
                    .onChange(of: watermarkOn) { old, new in
                        SettingsUndo.record(key: CreatorCredit.Key.watermarkOn, title: new ? "Watermark On" : "Watermark Off") {
                            UserDefaults.standard.set(old, forKey: CreatorCredit.Key.watermarkOn)
                        }
                    }
                if watermarkOn {
                    Picker("Corner", selection: $corner) {
                        ForEach(WatermarkCorner.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Size", selection: $size) {
                        ForEach(WatermarkSize.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Watermark size")
                    CreatorWatermarkPreview(credit: credit)
                }
            } header: {
                Text("Watermark").sectionLabel()
            } footer: {
                Text(watermarkFooter)
            }
        }
        .navigationTitle("Name on Shared Copies")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var watermarkFooter: String {
        if watermarkOn && credit.watermarkText == nil {
            return "Type a name or copyright above to show a watermark."
        }
        return "Small text in a corner of shared photo copies. Videos and RAW files get the details only."
    }
}

/// A sketch of where the watermark goes, at the chosen corner and size.
private struct CreatorWatermarkPreview: View {
    let credit: CreatorCredit

    var body: some View {
        let frameSize = CGSize(width: 300, height: 200)
        let fontSize = max(8, CreatorWatermark.fontSize(imageSize: frameSize, size: credit.size) * 1.6)
        let alignment: Alignment = {
            switch credit.corner {
            case .topLeft: return .topLeading
            case .topRight: return .topTrailing
            case .bottomLeft: return .bottomLeading
            case .bottomRight: return .bottomTrailing
            }
        }()
        RoundedRectangle(cornerRadius: 8)
            .fill(LinearGradient(colors: [.teal.opacity(0.7), .indigo.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .aspectRatio(3 / 2, contentMode: .fit)
            .overlay(alignment: alignment) {
                if let text = credit.watermarkText {
                    Text(text)
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(Spacing.s)
                }
            }
            .padding(.vertical, Spacing.xs)
            .accessibilityElement()
            .accessibilityLabel(credit.watermarkText.map { "Preview: \($0), \(credit.corner.title.lowercased())" } ?? "Preview")
    }
}
