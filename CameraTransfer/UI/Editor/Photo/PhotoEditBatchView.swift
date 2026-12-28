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
    /// The temporary folder of the files waiting for a folder (removed once they are moved or not).
    @State private var exportFolder: URL?
    /// The finished run, to say what became of the files once a folder is chosen (or not).
    @State private var finishedRun: (applied: Int, problems: [PhotoEditBatchItemResult], stopped: Bool)?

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
                    Text("Edit Settings for \(photos.count) Photo\(photos.count == 1 ? "" : "s")").sectionLabel()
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
            .fileMover(isPresented: $showMover, files: exportedFiles, onCompletion: { outcome in
                switch outcome {
                case .success(let moved): finishFiles(.moved(moved.count))
                case .failure(let error): finishFiles(.failed(error.localizedDescription))
                }
            }, onCancellation: {
                finishFiles(.noFolderChosen)
            })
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
        var folder: URL?
        if destination != .none {
            do {
                folder = try PhotoEditExporter.temporaryFolder()
            } catch {
                result = "Nothing was changed or exported: a temporary folder for the new files could not be made. \(error.localizedDescription)"
                return
            }
        }
        var addedToPhotos = 0
        /// Add to Photos: files go to Photos in small groups and are removed after, so the
        /// temporary folder never holds the whole batch.
        func sendToPhotos() async {
            guard destination == .photos, !written.isEmpty else { return }
            let batch = written
            written = []
            do {
                let added = try await PhotoExporter.export(batch, camera: nil)
                addedToPhotos += added.added
                problems += added.failures.map { PhotoEditBatchItemResult(name: "Photos", problem: $0) }
            } catch {
                problems.append(PhotoEditBatchItemResult(name: "Photos", problem: error.localizedDescription))
            }
            for file in batch { try? FileManager.default.removeItem(at: file) }
        }
        for url in photos {
            if stopRequested { break }
            var document: PhotoEditDocument
            let label = "Batch: \(source == .clipboard ? "Paste Edits" : "Preset")"
            // Reading, merging and writing each stored edit happens off the main thread, so progress and Stop keep working.
            let stored = await Task.detached(priority: .userInitiated) { () -> Result<PhotoEditDocument, Error> in
                Result {
                    if let chosen {
                        return try PhotoEditBatch.apply(chosen.0, sections: chosenSections, sourceIsRAW: chosen.2, to: url, label: label)
                    }
                    return try PhotoEditBatch.storedRecord(for: url)?.document ?? PhotoEditDocument()
                }
            }.value
            do {
                document = try stored.get()
                if chosen != nil { applied += 1 }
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
                if written.count >= Self.photosGroupSize { await sendToPhotos() }
            }
            done += 1
        }
        switch destination {
        case .none:
            result = PhotoEditBatch.summary(applied: applied, exported: nil, destination: nil, problems: problems, stopped: stopRequested)
        case .photos:
            await sendToPhotos()
            if let folder { try? FileManager.default.removeItem(at: folder) }
            result = PhotoEditBatch.summary(applied: applied, exported: addedToPhotos, destination: "Photos", problems: problems, stopped: stopRequested)
        case .files:
            finishedRun = (applied, problems, stopRequested)
            if written.isEmpty {
                if let folder { try? FileManager.default.removeItem(at: folder) }
                result = PhotoEditBatch.summary(applied: applied, exported: 0, destination: "Files", problems: problems, stopped: stopRequested)
            } else {
                exportFolder = folder
                exportedFiles = written
                result = PhotoEditBatch.summary(applied: applied, exported: nil, destination: nil, problems: problems, stopped: stopRequested,
                                                files: .waitingForFolder(written.count))
                showMover = true
            }
        }
    }

    /// Files written for Add to Photos are sent this many at a time.
    static let photosGroupSize = 20

    /// Says what became of the exported files, and removes the temporary ones this run wrote.
    private func finishFiles(_ outcome: PhotoEditBatch.FilesOutcome) {
        if let exportFolder { try? FileManager.default.removeItem(at: exportFolder) }
        exportFolder = nil
        exportedFiles = []
        let run = finishedRun ?? (0, [], false)
        result = PhotoEditBatch.summary(applied: run.applied, exported: nil, destination: nil, problems: run.problems, stopped: run.stopped,
                                        files: outcome)
    }
}
