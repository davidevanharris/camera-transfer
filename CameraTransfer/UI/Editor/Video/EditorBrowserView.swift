import SwiftUI
import PhotosUI
import Photos
import UniformTypeIdentifiers

// Video editor: adding media. Videos and photos from Photos (read in place when the app may read them;
// otherwise Photos hands over a copy that is kept inside the project), files from this app's On iPhone
// tab (read in place), titles, gaps, music and sounds from Files (a copy is kept in the project), and
// voice-over recording.

/// A file handed over by Photos or Files.
struct EditorPickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { file in SentTransferredFile(file.url) } importing: { received in
            try EditorPickedFile(url: copy(received.file))
        }
        FileRepresentation(contentType: .image) { file in SentTransferredFile(file.url) } importing: { received in
            try EditorPickedFile(url: copy(received.file))
        }
    }

    private static func copy(_ url: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EditorPicked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: target)
        return target
    }
}

struct EditorMediaBrowser: View {
    @Bindable var model: VideoEditorModel
    var dismissAfterAdding: (() -> Void)? = nil
    @State private var picked: [PhotosPickerItem] = []
    @State private var connect = false
    @State private var files: [LocalFile] = []
    @State private var importing: EditorAudioRole?
    @State private var busy = false

    var body: some View {
        List {
            Section {
                Toggle("Add Above the Storyline", isOn: $connect)
                PhotosPicker(selection: $picked, matching: .any(of: [.videos, .images]), photoLibrary: .shared()) {
                    Label("Videos and Photos from Photos…", systemImage: "photo.on.rectangle")
                }
                .disabled(busy)
            } header: {
                Text("Add at the Playhead").sectionLabel()
            } footer: {
                Text(connect ? "Added as B-roll or picture in picture, connected to the clip under the playhead." : "Inserted into the storyline at the playhead; later clips move along.")
            }
            Section(header: Text("Titles").sectionLabel()) {
                Button { add { model.addTitle(.centered) } } label: { Label("Centered Title", systemImage: "textformat.size") }
                Button { add { model.addTitle(.lowerThird) } } label: { Label("Lower Third", systemImage: "text.below.photo") }
                Button { add { model.addTitle(.credits) } } label: { Label("Rolling Credits", systemImage: "list.bullet.rectangle") }
                Button { add { model.addGap() } } label: { Label("Gap (2 s of black)", systemImage: "rectangle.dashed") }
            }
            Section {
                Button { importing = .music } label: { Label("Music from Files…", systemImage: "music.note") }
                Button { importing = .sound } label: { Label("Sound Effect from Files…", systemImage: "speaker.wave.2") }
                Button {
                    dismissAfterAdding?()
                    Task { await model.startVoiceOver() }
                } label: {
                    Label("Record Voice-Over at the Playhead", systemImage: "mic")
                }
            } header: {
                Text("Sound").sectionLabel()
            } footer: {
                Text("Music lowers under speech automatically. Songs from Apple Music with copy protection can't be used.")
            }
            Section {
                if files.isEmpty {
                    Text("No videos or photos are kept in this app yet.").foregroundStyle(.secondary)
                }
                ForEach(files) { file in
                    Button {
                        busy = true
                        Task {
                            await model.addFiles([file.url], connect: connect)
                            busy = false
                            dismissAfterAdding?()
                        }
                    } label: {
                        HStack(spacing: Spacing.m) {
                            EditorThumbnailImage(resolver: model.resolver,
                                                 media: EditorProjectImport.mediaRef(photosIdentifier: nil, fileURL: file.url, documents: model.resolver.documents),
                                                 time: .zero, height: 40)
                                .frame(width: 56, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(file.name).lineLimit(1)
                                Text("\(file.camera.shortName) · \(file.modified.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(busy)
                    .accessibilityHint(connect ? "Adds above the storyline" : "Adds to the storyline at the playhead")
                }
            } header: {
                Text(AppTab.onDevice.title).sectionLabel()
            } footer: {
                Text("Files kept in this app are read in place and never changed.")
            }
        }
        .task {
            files = await Task.detached(priority: .userInitiated) {
                CameraModel.allCases.flatMap { LibraryStore.shared.files(for: $0) }
                    .filter { $0.kind == .video || $0.kind == .jpeg || EditorMediaKind.isStillFile($0.url) && $0.kind != .raw }
                    .sorted { $0.modified > $1.modified }
            }.value
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            busy = true
            Task {
                await addPicked(items)
                busy = false
                dismissAfterAdding?()
            }
        }
        .fileImporter(isPresented: Binding(get: { importing != nil }, set: { if !$0 { importing = nil } }),
                      allowedContentTypes: [.audio, .movie, .mpeg4Audio, .mp3, .wav, .aiff]) { result in
            let role = importing ?? .music
            importing = nil
            if case .success(let url) = result {
                Task {
                    await model.addSound(from: url, role: role)
                    dismissAfterAdding?()
                }
            }
        }
    }

    private func add(_ action: () -> Void) {
        action()
        dismissAfterAdding?()
    }

    /// Photos items: read in place when the app can see the asset, else a copy kept in the project.
    private func addPicked(_ items: [PhotosPickerItem]) async {
        var identifiers: [String] = []
        var copies: [URL] = []
        for item in items {
            if let identifier = item.itemIdentifier,
               PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject != nil {
                identifiers.append(identifier)
            } else if let file = try? await item.loadTransferable(type: EditorPickedFile.self) {
                copies.append(file.url)
            }
        }
        if !identifiers.isEmpty { await model.addPhotosAssets(identifiers, connect: connect) }
        for url in copies {
            await model.addCopiedFile(url, connect: connect)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        if !copies.isEmpty {
            model.show("\(copies.count == 1 ? "1 item was" : "\(copies.count) items were") copied into this project, because the app can only add to Photos, not read it. The originals in Photos are not changed.")
        }
    }
}

// MARK: - Export

struct EditorExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let url: URL

    init(url: URL) { self.url = url }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: url, options: [])
    }
}

struct EditorExportView: View {
    @Bindable var model: VideoEditorModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isCompactHeight) private var compactHeight
    @State private var settings = EditorExportSettings()
    @State private var onlyRange = false
    @State private var fileToSave: URL?
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            Form {
                switch model.exportState {
                case .idle, .failed:
                    if case .failed(let message) = model.exportState {
                        Section {
                            Label(message, systemImage: "xmark.octagon.fill")
                                .foregroundStyle(Color.dsDanger)
                        }
                    }
                    settingsSections
                case .preparing:
                    progressSection(value: nil, line: "Preparing the export")
                case .running(let value):
                    progressSection(value: value, line: "Exporting \(Int(value * 100)) %")
                case .finishing(let line):
                    progressSection(value: 1, line: line)
                case .done(let url, let line, let destination):
                    Section {
                        Label(destination == .photos ? "Added to Photos" : "Video Ready", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(StatusStyle.green)
                        Text(line)
                        if destination == .files {
                            Button("Choose Where to Save…") { fileToSave = url }
                        }
                        ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
                    } footer: {
                        Text("Sharing is done by Apple's share sheet and leaves this device if you choose an online destination.")
                    }
                    Section {
                        Button("Export Again") { model.resetExport() }
                    }
                }
            }
            // The main buttons are pinned under the form: in a small sheet they were below its bottom edge.
            .safeAreaInset(edge: .bottom) {
                if showsSettings { exportButtons }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        model.resetExport()
                        dismiss()
                    }
                    .disabled(isRunning)
                }
            }
            .fileExporter(isPresented: Binding(get: { fileToSave != nil }, set: { if !$0 { fileToSave = nil } }),
                          document: fileToSave.map { EditorExportDocument(url: $0) },
                          contentType: fileToSave?.pathExtension == "mov" ? .quickTimeMovie : .plainText,
                          defaultFilename: fileToSave?.lastPathComponent) { result in
                if case .success = result { model.show("Saved to Files.") }
                if case .failure(let error) = result { model.show("Couldn't save to Files: \(error.localizedDescription)", error: true) }
            }
            .confirmationDialog("Stop the export?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop Export", role: .destructive) { model.cancelExport() }
                Button("Keep Exporting", role: .cancel) {}
            } message: {
                Text("Nothing is saved. You can export again later.")
            }
            .interactiveDismissDisabled(isRunning)
            .onAppear {
                settings.resolution = EditorExportSettings.available(for: model.project.settings.renderSize).last ?? .p1080
                if settings.resolution == .p1440 || settings.resolution == .p2160 { settings.resolution = .p2160 }
                settings.dynamicRange = model.project.settings.dynamicRange
            }
        }
    }

    private var showsSettings: Bool {
        switch model.exportState {
        case .idle, .failed: return true
        default: return false
        }
    }

    private var exportButtons: some View {
        // Phone landscape: side by side, so the two buttons take one row of the short screen
        // (`CompactHeightLayout.bottomActionsInOneRow`).
        let layout = CompactHeightLayout.bottomActionsInOneRow(compactHeight: compactHeight)
            ? AnyLayout(HStackLayout(spacing: Spacing.m)) : AnyLayout(VStackLayout(spacing: Spacing.s))
        return layout {
            Button {
                model.startExport(effectiveSettings, destination: .photos)
            } label: {
                Text("Add to Photos").frame(maxWidth: .infinity, minHeight: 34).font(.headline)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.dsOnAccent)
            Button {
                model.startExport(effectiveSettings, destination: .files)
            } label: {
                Text("Save to Files").frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, compactHeight ? Spacing.s : Spacing.m)
        .background(.bar)
    }

    private var isRunning: Bool {
        switch model.exportState {
        case .preparing, .running, .finishing: return true
        default: return false
        }
    }

    @ViewBuilder
    private var settingsSections: some View {
        let project = model.project.settings
        Section {
            Picker("Resolution", selection: $settings.resolution) {
                ForEach(EditorExportSettings.available(for: project.renderSize), id: \.self) { resolution in
                    let size = EditorExportSettings.outputSize(project: project.renderSize, resolution: resolution)
                    Text("\(resolution.label) (\(Int(size.width)) × \(Int(size.height)))").tag(resolution)
                }
            }
            Picker("Frame Rate", selection: $settings.frameRate) {
                Text("Same as Project (\(project.frameRate.label))").tag(EditorFrameRate?.none)
                ForEach(EditorFrameRate.choices, id: \.self) { Text($0.label).tag(EditorFrameRate?.some($0)) }
            }
            Picker("Format", selection: $settings.codec) {
                ForEach(EditorExportCodec.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Picker("Quality", selection: $settings.quality) {
                ForEach(EditorExportQuality.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Picker("Range", selection: $settings.dynamicRange) {
                ForEach(EditorDynamicRange.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .disabled(settings.codec == .h264)
            Toggle("Include Sound", isOn: $settings.includeSound)
            if let range = model.range {
                Toggle("Only the Selected Range (\(EditorTimeText.clock(range.start)) – \(EditorTimeText.clock(range.end)))", isOn: $onlyRange)
            }
        } header: {
            Text("Video").sectionLabel()
        } footer: {
            Text(settings.dynamicRange == .hdr && settings.codec == .hevc
                 ? "HDR is exported as 10-bit HEVC (HLG). Players that do not support HDR show it converted. HDR export has not been checked on every device."
                 : "SDR. HDR footage is converted to standard range.")
        }
        let estimate = model.exportEstimate(effectiveSettings)
        Section {
            LabeledContent("Estimated Size", value: ByteCountFormatter.string(fromByteCount: estimate.bytes, countStyle: .file))
            LabeledContent("Estimated Time", value: "about \(EditorTimeText.duration(EditorTime(seconds: estimate.seconds)))")
        } footer: {
            Text("The video is drawn again on this device at full quality from the originals and saved as a NEW video. Your originals are not changed. Estimates are rough.")
        }
        if !model.project.captions.segments.isEmpty {
            Section {
                ForEach(EditorSubtitleFormat.allCases, id: \.self) { format in
                    Button("Save Subtitles as \(format.label)…") {
                        do {
                            fileToSave = try EditorSubtitles.write(model.project, format: format, range: onlyRange ? model.range : nil)
                        } catch {
                            model.show("Couldn't write the subtitles: \(error.localizedDescription)", error: true)
                        }
                    }
                }
            } header: {
                Text("Captions").sectionLabel()
            } footer: {
                Text(model.project.captions.burnIn ? "Captions are drawn into the video. A subtitle file can be saved as well." : "Captions are not drawn into the video (turn on Burn Into Exported Video in Captions). Save a subtitle file to upload with it.")
            }
        }
    }

    private var effectiveSettings: EditorExportSettings {
        var result = settings
        if settings.codec == .h264 { result.dynamicRange = .sdr }
        result.range = onlyRange ? model.range : nil
        return result
    }

    private func progressSection(value: Double?, line: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(line).font(.headline).monospaced()
                if let value { ProgressView(value: value) } else { ProgressView() }
                Text("You can keep using the app. The screen stays on until this is done.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Button("Stop…") { confirmStop = true }
                .frame(minHeight: 44)
        }
    }
}

// MARK: - Projects

struct EditorProjectsView: View {
    let currentID: UUID?
    let open: (UUID) -> Void
    /// Renames the open project through its editor, which would otherwise save its old title back.
    var renameCurrent: ((String) -> Void)?
    /// Duplicates the open project from its editor, whose latest edits may not be on disk yet.
    var duplicateCurrent: ((String) throws -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var duplicateFailed = false
    @State private var projects: [EditorProjectSummary] = []
    @State private var loaded = false
    @State private var pendingDelete: EditorProjectSummary?
    @State private var renaming: EditorProjectSummary?
    @State private var newName = ""
    private let store = EditorProjectStore.shared

    var body: some View {
        NavigationStack {
            List {
                if loaded, projects.isEmpty {
                    Text("No projects yet.").foregroundStyle(.secondary)
                }
                ForEach(projects) { project in
                    Button {
                        open(project.id)
                        dismiss()
                    } label: {
                        HStack(spacing: Spacing.m) {
                            if let media = project.firstMedia {
                                EditorThumbnailImage(resolver: EditorMediaResolver.forProject(project.id), media: media, time: project.firstSourceTime, height: 48)
                                    .frame(width: 72, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.title).font(.body.weight(project.id == currentID ? .semibold : .regular))
                                Text("\(EditorTimeText.duration(project.duration)) · \(CountText.of(project.clipCount, "clip")) · \(project.modified.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let origin = project.origin {
                                    Text("From \(origin)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if project.id == currentID {
                                Text("Open").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions {
                        if project.id != currentID {
                            Button("Delete", role: .destructive) { pendingDelete = project }
                        }
                    }
                    .contextMenu {
                        Button("Duplicate") {
                            duplicate(project)
                        }
                        Button("Rename…") {
                            newName = project.title
                            renaming = project
                        }
                        if project.id != currentID {
                            Button("Delete…", role: .destructive) { pendingDelete = project }
                        }
                    }
                }
            }
            .navigationTitle("Projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } }
            }
            .task { reload() }
            .confirmationDialog(pendingDelete.map { "Delete “\($0.title)”?" } ?? "", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete Project", role: .destructive) {
                    if let project = pendingDelete { try? store.delete(project.id) }
                    pendingDelete = nil
                    reload()
                }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("Deletes the edit, its versions and its recorded voice-overs from this app. The videos and photos it uses are not changed or deleted.")
            }
            .alert("Couldn't duplicate the project", isPresented: $duplicateFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The project is unchanged. Free some space and try again.")
            }
            .alert("Rename Project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Rename") {
                    if let project = renaming, project.id == currentID, let renameCurrent {
                        renameCurrent(newName)
                    } else if let project = renaming, var loaded = try? store.load(project.id) {
                        loaded.title = newName.trimmingCharacters(in: .whitespaces).isEmpty ? loaded.title : newName
                        try? store.save(loaded)
                    }
                    renaming = nil
                    reload()
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
    }

    /// Reads every project file off the main thread (many large projects made the list stutter).
    private func reload() {
        let store = self.store
        Task {
            projects = await Task.detached(priority: .userInitiated) { store.list() }.value
            loaded = true
        }
    }

    private func duplicate(_ project: EditorProjectSummary) {
        let title = "\(project.title) Copy"
        do {
            if project.id == currentID, let duplicateCurrent {
                try duplicateCurrent(title)
            } else {
                _ = try store.duplicate(project.id, title: title)
            }
        } catch {
            duplicateFailed = true
        }
        reload()
    }
}
