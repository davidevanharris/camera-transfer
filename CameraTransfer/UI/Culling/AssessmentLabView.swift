import SwiftUI

/// Tuning > Assessment lab: every signal from every assessor side by side for the photos of this session,
/// so you can judge on your own photos whether the models agree with your taste. Nothing here changes a
/// decision or a setting.
struct AssessmentLabView: View {
    let model: CullSessionModel

    enum SortKey: String, CaseIterable, Identifiable {
        case appleAesthetics
        case learnedAesthetic
        case learnedTechnical
        case sharpness
        case name

        var id: String { rawValue }
        var title: String {
            switch self {
            case .appleAesthetics: return "Apple aesthetics"
            case .learnedAesthetic: return "Aesthetic model"
            case .learnedTechnical: return "Image quality model"
            case .sharpness: return "Sharpness"
            case .name: return "Name"
            }
        }
    }

    @State private var sort = SortKey.learnedAesthetic
    @State private var limit = 60

    var body: some View {
        let ids = sortedIDs()
        List {
            Section {
                Picker("Sort by", selection: $sort) {
                    ForEach(SortKey.allCases) { Text($0.title).tag($0) }
                }
                ForEach(AssessmentModels.shared.models, id: \.info.id) { entry in
                    CullDetailRow(label: entry.info.title, value: status(entry))
                }
            } footer: {
                Text("Highest first. Compare the order with your own taste: only your photos can show whether a model helps. Models score the same downsized image the app analyses. A dash means the signal was not measured for that photo.")
            }
            Section(header: Text("\(ids.count) analyzed photos").sectionLabel()) {
                ForEach(ids.prefix(limit), id: \.self) { id in
                    AssessmentLabRow(model: model, id: id)
                }
                if ids.count > limit {
                    Button("Show 60 More") { limit += 60 }
                }
            }
        }
        .navigationTitle("Assessment Lab")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func status(_ entry: AssessmentModel) -> String {
        if !entry.isAvailable { return "not in this build" }
        if !AssessmentModels.shared.isEnabled(entry.info) { return "off" }
        if let failure = entry.failure { return failure }
        let scored = model.analyses.values.filter { $0.modelScores?[entry.info.signal.rawValue] != nil }.count
        return "\(scored) photos scored" + (entry.computeUnits.map { ", \($0)" } ?? "")
    }

    private func value(_ id: CullContentID) -> Double? {
        guard let a = model.analyses[id] else { return nil }
        switch sort {
        case .appleAesthetics: return a.aesthetics
        case .learnedAesthetic: return a.modelScores?[BestSignal.learnedAesthetic.rawValue]
        case .learnedTechnical: return a.modelScores?[BestSignal.learnedTechnical.rawValue]
        case .sharpness: return a.subjectSharpness
        case .name: return nil
        }
    }

    private func sortedIDs() -> [CullContentID] {
        let ids = model.analyses.keys.filter { model.item($0) != nil }
        if sort == .name {
            return ids.sorted { (model.item($0)?.name ?? "") < (model.item($1)?.name ?? "") }
        }
        return ids.sorted { lhs, rhs in
            switch (value(lhs), value(rhs)) {
            case let (l?, r?) where l != r: return l > r
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs < rhs
            }
        }
    }
}

/// One photo: thumbnail, kind and every signal.
struct AssessmentLabRow: View {
    let model: CullSessionModel
    let id: CullContentID

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                CullThumbnail(model: model, id: id, size: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .cullQuickLook(model: model, id: id)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.item(id)?.name ?? "").font(.headline)
                    Text(kindText).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let rank = model.burst(id)?.ranks[id] {
                        Text(rank.suggestion.label).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if let a = model.analyses[id] {
                ForEach(Array(lines(a).enumerated()), id: \.offset) { entry in
                    CullDetailRow(label: entry.element.0, value: entry.element.1)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var kindText: String {
        guard let kind = model.burst(id)?.kind else { return "Looks like: not analyzed yet" }
        return "Looks like: \(kind.kind.label)" + (kind.source == .you ? " (your choice)" : "")
    }

    private func f(_ value: Double?, _ format: String = "%.2f") -> String {
        value.map { String(format: format, $0) } ?? "–"
    }

    private func lines(_ a: FrameAnalysis) -> [(String, String)] {
        var result: [(String, String)] = [
            ("Apple aesthetics (−1 to 1)", f(a.aesthetics)),
            ("Aesthetic model (1 to 10)", f(a.modelScores?[BestSignal.learnedAesthetic.rawValue])),
            ("Image quality model (1 to 10)", f(a.modelScores?[BestSignal.learnedTechnical.rawValue])),
            ("Subject sharpness", f(a.subjectSharpness, "%.4f")),
            ("Whole-frame detail", f(a.scene?.frameDetail, "%.4f")),
            ("Clipped highlights / shadows", String(format: "%.1f%% / %.1f%%", a.clippedHighlights * 100, a.clippedShadows * 100)),
            ("Horizon tilt", f(a.scene?.horizonTilt, "%.1f°")),
            ("Verticals lean / converge", "\(f(a.scene?.verticalTilt, "%.1f°")) / \(f(a.scene?.verticalConvergence, "%.1f°"))"),
            ("Clipped sky", f(a.scene.map { $0.skyClipped * 100 }, "%.1f%%")),
            ("Contrast range", f(a.scene?.contrastRange)),
            ("Faces", "\(a.faceCount)")
        ]
        if let rank = model.burst(id)?.ranks[id] {
            result.append(("Score in its group", String(format: "%.3f", rank.score)))
        }
        if let millis = a.assessorMillis, !millis.isEmpty {
            result.append(("Time (ms)", millis.keys.sorted().map { String(format: "%@ %.0f", $0, millis[$0] ?? 0) }.joined(separator: ", ")))
        }
        return result
    }
}

/// Tuning > Best of the day > Assessment models: each bundled model with its licence, size and a switch,
/// plus the per-kind weights of the learned aesthetic score.
struct AssessmentModelsSection: View {
    @Binding var settings: BestOfDaySettings
    @State private var enabled: [String: Bool] = Dictionary(AssessmentModelInfo.all.map {
        ($0.resource, AssessmentModels.shared.isEnabled($0))
    }, uniquingKeysWith: { first, _ in first })

    var body: some View {
        Section {
            ForEach(AssessmentModelInfo.all) { info in
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(info.title, isOn: Binding(get: { enabled[info.resource] ?? true }, set: { value in
                        enabled[info.resource] = value
                        UserDefaults.standard.set(value, forKey: info.enabledKey)
                    }))
                    Text(info.summary).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("License \(info.licence), \(String(format: "%.1f", info.sizeMB)) MB, from \(info.source).\(AssessmentModels.shared.models.first { $0.info == info }?.isAvailable == false ? " Not in this build." : "")")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            weight("Aesthetic model: landscapes", \.modelWeights.landscape)
            weight("Aesthetic model: plants and macro", \.modelWeights.plant)
            weight("Aesthetic model: architecture", \.modelWeights.architecture)
            weight("Aesthetic model: animals", \.modelWeights.animal)
            weight("Aesthetic model: other photos", \.modelWeights.other)
            weight("Image quality model (all photos)", \.technicalWeight)
            weight("Level horizon / straight verticals", \.levelWeight)
        } header: {
            Text("Assessment models").sectionLabel()
        } footer: {
            Text("Open models that run on this device only. They are combined with Apple's aesthetics score and the measured signals, never instead of them; the aesthetic model never counts for photos of people. In burst culling it only breaks ties between frames that are equally sharp. A model that is switched off adds nothing; photos analyzed while it was off have no score until the analysis cache is cleared.")
        }
    }

    private func weight(_ title: String, _ path: WritableKeyPath<BestOfDaySettings, Double>) -> some View {
        VStack(alignment: .leading) {
            Text(String(format: "%@: %.1f", title, settings[keyPath: path]))
                .fixedSize(horizontal: false, vertical: true)
            Slider(value: Binding(get: { settings[keyPath: path] }, set: { settings[keyPath: path] = $0 }), in: 0...2, step: 0.1)
        }
    }
}
