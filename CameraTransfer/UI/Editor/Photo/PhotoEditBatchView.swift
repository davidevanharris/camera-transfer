import SwiftUI

/// Apply edit settings to many photos and export them. Applying changes only the app's stored edit
/// settings for each photo; exporting writes new files. Originals are only read.
struct PhotoEditBatchView: View {
    let urls: [URL]
    var close: () -> Void

    enum SettingsSource: Hashable {
        case none
        case clipboard
        case preset(UUID)
    }

    enum Destination: String, CaseIterable, Identifiable {
        case none, photos, files
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: return "Don't Export"
            case .photos: return "Add to Photos"
            case .files: return "Export to Files"
            }
        }
    }

    @State private var source: SettingsSource = .none
    @State private var sections: Set<PhotoEditSection> = PhotoEditSync.defaultSections
    @State private var destination: Destination = .none
    @AppStorage(PhotoEditExportDefaults.key) private var storedOptions = Data()
    @State private var options = PhotoEditExportOptions.standard
    @State private var sizeChoice = 0
    @State private var presets: [PhotoEditPreset] = []
    @State private var running = false
    @State private var done = 0
    @State private var stopRequested = false
    @State private var confirmStop = false
    @State private var result: String?
    @State private var exportedFiles: [URL] = []
    @State private var showMover = false

    private var photos: [URL] { urls.filter { FileKind.classify(filename: $0.lastPathComponent) != .video } }

    private var sourceDocument: (PhotoEditDocument, Set<PhotoEditSection>, Bool)? {
        switch source {
        case .none: return nil
        case .clipboard:
            let clip = PhotoEditClipboard.shared
            return clip.document.map { ($0, clip.sections, clip.fromRAW) }
        case .preset(let id):
            return presets.first { $0.id == id }.map { ($0.document, $0.sections, false) }
        }
    }

    private var actionTitle: String {
        let n = photos.count
        let noun = "\(n) Photo\(n == 1 ? "" : "s")"
        switch (source, destination) {
        case (.none, .none): return "Choose What to Do"
        case (_, .none): return "Apply to \(noun)"
        case (.none, _): return "Export \(noun)"
        default: return "Apply and Export \(noun)"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Settings", selection: $source) {
                        Text("Keep Each Photo's Own Edit").tag(SettingsSource.none)
                        if PhotoEditClipboard.shared.hasContent {
                            Text("Copied Edits (from \(PhotoEditClipboard.shared.sourceName))").tag(SettingsSource.clipboard)
                        }
                        ForEach(presets) { preset in
                            Text("Preset: \(preset.name)").tag(SettingsSource.preset(preset.id))
                        }
                    }
                    if let chosen = sourceDocument {
                        ForEach(PhotoEditSync.choosable.filter { chosen.1.contains($0) }) { section in
                            Toggle(section.longTitle, isOn: Binding(get: { sections.contains(section) }, set: { on in
                                if on { sections.insert(section) } else { sections.remove(section) }
                            }))
                        }
                    }
                } header: {
                    Text("Edit Settings for \(photos.count) Photo\(photos.count == 1 ? "" : "s")")
                } footer: {
                    Text("Applying replaces the chosen parts of each photo's stored edit; it is a step you can undo in the editor. Original files are not changed.")
                }
                Section {
                    Picker("Export", selection: $destination) {
                        ForEach(Destination.allCases) { d in Text(d.title).tag(d) }
                    }
                } footer: {
                    switch destination {
                    case .none: Text("Only the edit settings are stored.")
                    case .photos: Text("Adds one new item per photo to Photos; the app reads each back to check it arrived. Originals in Photos and in this app stay unchanged.")
                    case .files: Text("Writes one new file per photo; you then choose the folder.")
                    }
                }
                if destination != .none {
                    PhotoEditExportFormatSection(options: $options, sizeChoice: $sizeChoice)
                }
                if running || result != nil {
                    Section {
                        if running {
                            ProgressView(value: Double(done), total: Double(max(photos.count, 1))) {
                                Text("\(sourceDocument == nil ? "Exporting" : "Applying") \(min(done + 1, photos.count)) of \(photos.count)\u{2026}")
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if let result {
                            Text(result).font(.footnote).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Section {
                    if running {
                        Button("Stop\u{2026}") { confirmStop = true }
                    } else {
                        Button {
                            Task { await run() }
                        } label: {
                            Text(actionTitle).fontWeight(.semibold).frame(maxWidth: .infinity)
                        }
                        .disabled(photos.isEmpty || (source == .none && destination == .none) || (sourceDocument != nil && sections.isEmpty))
                    }
                }
            }
            .navigationTitle("Edit \(photos.count) Photo\(photos.count == 1 ? "" : "s")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "Close" : "Done", action: close).disabled(running)
                }
            }
            .confirmationDialog("Stop after the current photo?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop") { stopRequested = true }
                Button("Keep Going", role: .cancel) {}
            } message: {
                Text("Photos already done keep their changes; the rest are not changed.")
            }
            .fileMover(isPresented: $showMover, files: exportedFiles) { _ in }
            .onAppear {
                presets = PhotoEditStore.shared.allPresets()
                options = storedOptions.isEmpty ? .standard : PhotoEditExportDefaults.load(storedOptions)
                sizeChoice = PhotoEditExportFormatSection.sizes.firstIndex { $0.1 == options.longEdge } ?? 0
                if PhotoEditClipboard.shared.hasContent {
                    source = .clipboard
                    sections = PhotoEditClipboard.shared.sections
                }
            }
            .onChange(of: source) { _, _ in
                if let chosen = sourceDocument { sections = chosen.1 }
            }
            .onChange(of: options) { _, new in storedOptions = PhotoEditExportDefaults.encode(new) }
            .onChange(of: sizeChoice) { _, new in options.longEdge = PhotoEditExportFormatSection.sizes[min(new, PhotoEditExportFormatSection.sizes.count - 1)].1 }
            .interactiveDismissDisabled(running)
        }
    }

    private func run() async {
        running = true
        stopRequested = false
        done = 0
        result = nil
        defer { running = false }
        var problems: [PhotoEditBatchItemResult] = []
        var applied = 0
        var written: [URL] = []
        let chosen = sourceDocument
        let chosenSections = sections
        let exportOptions = options
        let folder = destination == .none ? nil : try? PhotoEditExporter.temporaryFolder()
        for url in photos {
            if stopRequested { break }
            var document: PhotoEditDocument
            do {
                if let chosen {
                    document = try PhotoEditBatch.apply(chosen.0, sections: chosenSections, sourceIsRAW: chosen.2, to: url,
                                                        label: "Batch: \(source == .clipboard ? "Paste Edits" : "Preset")")
                    applied += 1
                } else {
                    document = try PhotoEditStore.shared.load(.forFile(url))?.document ?? PhotoEditDocument()
                }
            } catch {
                problems.append(PhotoEditBatchItemResult(name: url.lastPathComponent, problem: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
                done += 1
                continue
            }
            if let folder {
                let doc = document
                let item = await Task.detached(priority: .userInitiated) {
                    PhotoEditBatch.export(url, document: doc, options: exportOptions, folder: folder)
                }.value
                if let file = item.file { written.append(file) } else { problems.append(item) }
            }
            done += 1
        }
        var exportedCount: Int?
        var destinationName: String?
        switch destination {
        case .none:
            break
        case .photos:
            destinationName = "Photos"
            if !written.isEmpty {
                do {
                    let added = try await PhotoExporter.export(written, camera: nil)
                    exportedCount = added.added
                    problems += added.failures.map { PhotoEditBatchItemResult(name: "", problem: $0) }
                } catch {
                    problems.append(PhotoEditBatchItemResult(name: "Photos", problem: error.localizedDescription))
                    exportedCount = 0
                }
            } else {
                exportedCount = 0
            }
            if let folder { try? FileManager.default.removeItem(at: folder) }
        case .files:
            destinationName = "a folder you choose"
            exportedCount = written.count
            exportedFiles = written
            if !written.isEmpty { showMover = true }
        }
        result = PhotoEditBatch.summary(applied: applied, exported: exportedCount, destination: destinationName, problems: problems, stopped: stopRequested)
    }
}
