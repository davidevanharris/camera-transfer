import SwiftUI
import UniformTypeIdentifiers

/// The taste file, for Export / Import through Files.
struct TasteFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText, .json, .data] }
    static var writableContentTypes: [UTType] { [.plainText] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Tuning > Your Taste: what was learned from your choices, with switches, reset, export and import.
struct TasteView: View {
    let model: CullSessionModel

    @AppStorage(TasteLearner.enabledKey) private var enabled = true
    @AppStorage(TasteLearner.applyKey) private var applied = true
    @State private var learned = TasteLearner.shared.current
    @State private var resetTarget: ResetTarget?
    @State private var exporting = false
    /// Built when Export is tapped, not on every render (reading and encoding the file is not free).
    @State private var exportDocument: TasteFileDocument?
    @State private var importing = false
    @State private var note: String?

    enum ResetTarget: Identifiable {
        case all
        case kind(SubjectKind)

        var id: String {
            switch self {
            case .all: return "all"
            case .kind(let kind): return kind.rawValue
            }
        }
    }

    private var config: TasteConfig { TasteLearner.shared.config }

    var body: some View {
        Form {
            Section {
                Toggle("Learn from My Choices", isOn: $enabled)
                Toggle("Use What Was Learned", isOn: $applied)
                    .disabled(!enabled)
            } footer: {
                Text("When you keep a frame the app did not pick, reject its pick, heart a frame, mark blur as intentional, correct what a photo shows, or swap or dismiss a Best Photos suggestion, the app records the measured numbers of the frames involved. Turn off Use What Was Learned to see the app's own ranking again; nothing recorded is lost.")
            }
            if let aside = TasteLearner.shared.store.movedAside {
                Section {
                    Text("The taste file could not be read, so a new one was started. The old file was kept as \(aside.lastPathComponent).")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(SubjectKind.allCases) { kind in
                kindSection(kind)
            }
            Section {
                Button("Export Taste File…") {
                    exportDocument = TasteFileDocument(data: TasteLearner.shared.store.exportData())
                    exporting = true
                }
                Button("Import Taste File…") { importing = true }
                Button("Reset Everything That Was Learned…", role: .destructive) { resetTarget = .all }
                if let note {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                Text("The taste file stays on this device and contains numbers only: no photos, file names or places. Export it to Files to move it between your iPhone and iPad; importing adds its choices to the ones here.")
            }
        }
        .navigationTitle("Your Taste")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .onChange(of: enabled) { _, _ in model.regroup() }
        .onChange(of: applied) { _, _ in model.regroup() }
        .confirmationDialog(resetTitle, isPresented: Binding(get: { resetTarget != nil }, set: { if !$0 { resetTarget = nil } }),
                            titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                switch resetTarget {
                case .all?: TasteLearner.shared.store.reset()
                case .kind(let kind)?: TasteLearner.shared.store.reset(kind: kind)
                case nil: break
                }
                resetTarget = nil
                note = "Reset. Suggestions use the app's defaults for what was reset."
                refit()
            }
            Button("Cancel", role: .cancel) { resetTarget = nil }
        } message: {
            Text("The recorded choices are deleted from this device. This cannot be undone; an exported taste file is not affected.")
        }
        .fileExporter(isPresented: $exporting, document: exportDocument,
                      contentType: .plainText, defaultFilename: "taste.jsonl") { result in
            exportDocument = nil
            if case .failure(let error) = result { note = PlainError.line("Not exported. Your taste on this device is unchanged; try again.", detail: error.localizedDescription) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .json, .data]) { result in
            switch result {
            case .success(let url):
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let added = try TasteLearner.shared.store.merge(contentsOf: url)
                    note = added == 1 ? "Added 1 choice from \(url.lastPathComponent)." : "Added \(added) choices from \(url.lastPathComponent)."
                    refit()
                } catch {
                    note = "\(url.lastPathComponent) is not a taste file this app can read. Nothing was changed."
                }
            case .failure(let error):
                note = PlainError.line("Not imported. Nothing was changed; try again.", detail: error.localizedDescription)
            }
        }
    }

    private var resetTitle: String {
        switch resetTarget {
        case .kind(let kind)?: return "Reset what was learned for \(TasteText.kindPlural(kind))?"
        default: return "Reset everything that was learned?"
        }
    }

    @ViewBuilder
    private func kindSection(_ kind: SubjectKind) -> some View {
        let count = learned.counts[kind] ?? 0
        if count > 0 || learned.kinds[kind] != nil {
            Section {
                if let fitted = learned.kinds[kind] {
                    ForEach(TasteText.sentences(kind, model: fitted), id: \.self) { sentence in
                        Text(sentence).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(fitted.coefficients.keys.sorted(), id: \.self) { name in
                        CullDetailRow(label: TasteFeature(rawValue: name)?.label ?? name,
                                      value: String(format: "default 0, learned %+.2f", fitted.coefficients[name] ?? 0))
                    }
                    CullDetailRow(label: "Softest frame a learned pick may be",
                                  value: String(format: "default %d%%, now %d%% of the sharpest",
                                                CullPercent.of(config.defaultGate), CullPercent.of(fitted.sharpnessGate)))
                } else {
                    Text("\(count) of \(config.minimumExamples) choices recorded. Nothing changes until there are \(config.minimumExamples).")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Reset What Was Learned for \(kind == .unknown ? "Other Photos" : TasteText.kindPlural(kind).capitalized)…", role: .destructive) {
                    resetTarget = .kind(kind)
                }
            } header: {
                Text(TasteText.kindPlural(kind).capitalized).sectionLabel()
            } footer: {
                Text("Learned values change the order of frames the app already suggests keeping, by at most about a 15% sharpness difference; they never reject anything and never change your own decisions.")
            }
        }
    }

    private func refresh() {
        learned = TasteLearner.shared.current
    }

    private func refit() {
        TasteLearner.shared.refitInBackground {
            Task { @MainActor in
                refresh()
                model.regroup()
            }
        }
    }
}
