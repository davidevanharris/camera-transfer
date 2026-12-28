import SwiftUI
import UniformTypeIdentifiers

enum PhotoEditorSheet: String, Identifiable {
    case save, copy, presets, versions, history
    var id: String { rawValue }
}

struct PhotoEditorSheetContent: View {
    @Bindable var model: PhotoEditorModel
    let sheet: PhotoEditorSheet
    var close: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch sheet {
                case .save: PhotoEditSaveSheet(model: model, close: close)
                case .copy: PhotoEditCopySheet(model: model, close: close)
                case .presets: PhotoEditPresetsSheet(model: model, close: close)
                case .versions: PhotoEditVersionsSheet(model: model, close: close)
                case .history: PhotoEditHistorySheet(model: model, close: close)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: close)
                }
            }
        }
    }
}

// MARK: - Save

/// Remembered export choices.
enum PhotoEditExportDefaults {
    static let key = "photoEditExportOptions"

    static func load(_ data: Data) -> PhotoEditExportOptions {
        (try? JSONDecoder().decode(PhotoEditExportOptions.self, from: data)) ?? .standard
    }

    static func encode(_ options: PhotoEditExportOptions) -> Data {
        (try? JSONEncoder().encode(options)) ?? Data()
    }
}

struct PhotoEditSaveSheet: View {
    @Bindable var model: PhotoEditorModel
    var close: () -> Void

    enum Destination: String, CaseIterable, Identifiable {
        case newPhoto, original, files
        var id: String { rawValue }
    }

    @AppStorage(PhotoEditExportDefaults.key) private var storedOptions = Data()
    @State private var options = PhotoEditExportOptions.standard
    @State private var destination: Destination = .newPhoto
    @State private var exportedFile: URL?
    @State private var showMover = false
    @State private var sizeChoice = 0
    @State private var removeBackground = false
    @State private var confirmReplaceOtherEdit = false
    /// Set in the tap itself, so a second tap before the button greys out starts no second save.
    @State private var running = false
    /// Remembered between saves; only used for Save as New Photo.
    @AppStorage(PhotoEditFavoriteOnSave.key) private var favoriteNewPhoto = false

    var body: some View {
        Form {
            Section {
                destinationRow(.newPhoto, title: PhotoEditSaveWording.newPhotoTitle,
                               detail: PhotoEditSaveWording.newPhotoDetail(format: options.format.title), symbol: "photo.badge.plus", enabled: true)
                destinationRow(.original, title: PhotoEditSaveWording.originalTitle,
                               detail: model.saveToOriginalProblem?.explanation ?? PhotoEditSaveWording.originalDetail(live: model.savesOverLivePhoto),
                               symbol: "photo.on.rectangle", enabled: model.canSaveToOriginal)
                destinationRow(.files, title: PhotoEditSaveWording.fileTitle, detail: PhotoEditSaveWording.fileDetail, symbol: "folder", enabled: true)
            } header: {
                HStack {
                    Text("Where").sectionLabel()
                    Spacer()
                    InfoButton(topic: .saveDestination)
                }
            }
            if PhotoEditFavoriteOnSave.offered(savingNewPhoto: destination == .newPhoto) {
                Section {
                    HStack(spacing: Spacing.xs) {
                        Toggle(PhotoEditFavoriteOnSave.toggleTitle, isOn: $favoriteNewPhoto)
                        InfoButton(topic: .favoriteNewPhoto)
                    }
                    .accessibilityIdentifier("editSave.favorite")
                }
            }
            if destination != .original {
                PhotoEditExportFormatSection(options: $options, sizeChoice: $sizeChoice)
                if options.format.keepsTransparency {
                    Section {
                        Toggle("Remove Background (Transparent)", isOn: $removeBackground)
                    } footer: {
                        Text("Keeps only the subject Vision finds on this device; everything else becomes transparent. Check the edges.")
                    }
                }
            }
            Section {
                Button {
                    guard !running else { return }
                    running = true
                    Task {
                        await run()
                        running = false
                    }
                } label: {
                    HStack {
                        Spacer()
                        if model.isSaving { ProgressView().padding(.trailing, Spacing.s) }
                        Text(actionTitle).fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(model.isSaving || running)
            } footer: {
                if destination != .original {
                    Text(options.summary)
                }
            }
        }
        .navigationTitle("Save")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            options = storedOptions.isEmpty ? .standard : PhotoEditExportDefaults.load(storedOptions)
            sizeChoice = PhotoEditExportFormatSection.sizes.firstIndex { $0.1 == options.longEdge } ?? 0
        }
        .onChange(of: options) { _, new in storedOptions = PhotoEditExportDefaults.encode(new) }
        .onChange(of: sizeChoice) { _, new in options.longEdge = PhotoEditExportFormatSection.sizes[min(new, PhotoEditExportFormatSection.sizes.count - 1)].1 }
        .confirmationDialog(otherEdit.title, isPresented: $confirmReplaceOtherEdit, titleVisibility: .visible) {
            Button(otherEdit.button) {
                Task {
                    await model.saveToOriginal(replacingOtherEdit: true)
                    close()
                }
            }
            Button("Save as New Photo Instead") {
                destination = .newPhoto
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(otherEdit.message)
        }
        .fileMover(isPresented: $showMover, file: exportedFile, onCompletion: { result in
            removeExportedFile()
            switch result {
            case .success:
                model.recordFileExport(options)
                model.showSaveResult("Exported a new file. The original is unchanged.", failed: false)
                close()
            case .failure(let error):
                model.showSaveResult(PlainError.line("No file was exported. The original is unchanged; try again.", detail: error.localizedDescription), failed: true)
            }
        }, onCancellation: {
            removeExportedFile()
            model.show("No file was exported: no folder was chosen.", error: false)
        })
    }

    /// Editing started from the version edited elsewhere, so saving keeps that edit in the result.
    private var otherEdit: (title: String, message: String, button: String) {
        PhotoEditSaveWording.otherEditQuestion(editedOnTop: model.original?.otherAppEdit ?? false)
    }

    /// Removes the temporary folder this sheet's export wrote (empty once the file was moved).
    private func removeExportedFile() {
        if let exportedFile { try? FileManager.default.removeItem(at: exportedFile.deletingLastPathComponent()) }
        exportedFile = nil
    }

    private var actionTitle: String {
        switch destination {
        case .newPhoto: return PhotoEditSaveWording.newPhotoTitle
        case .original: return PhotoEditSaveWording.originalTitle
        case .files: return "Export\u{2026}"
        }
    }

    private func destinationRow(_ d: Destination, title: String, detail: String, symbol: String, enabled: Bool) -> some View {
        Button {
            destination = d
        } label: {
            HStack(alignment: .top, spacing: Spacing.m) {
                Image(systemName: destination == d ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(destination == d ? Color.accentColor : Color.secondary)
                    .font(.title3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Label(title, systemImage: symbol).font(.body.weight(.semibold))
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityAddTraits(destination == d ? .isSelected : [])
    }

    private func run() async {
        switch destination {
        case .newPhoto:
            await model.saveAsNewPhoto(export: options, removeBackground: removeBackground && options.format.keepsTransparency,
                                       favorite: PhotoEditFavoriteOnSave.marksFavorite(savingNewPhoto: true, isOn: favoriteNewPhoto))
            close()
        case .original:
            if await model.saveToOriginal() {
                close()
            } else {
                confirmReplaceOtherEdit = true
            }
        case .files:
            if let url = await model.exportFile(export: options, removeBackground: removeBackground && options.format.keepsTransparency) {
                exportedFile = url
                showMover = true
            }
        }
    }
}

/// Format, quality, bit depth, colour space, size and metadata (save sheet and batch export).
struct PhotoEditExportFormatSection: View {
    @Binding var options: PhotoEditExportOptions
    @Binding var sizeChoice: Int

    static let sizes: [(String, Int?)] = [("Full Size", nil), ("4096 px", 4096), ("2048 px", 2048), ("1080 px", 1080)]

    var body: some View {
        Section(header: Text("Format").sectionLabel()) {
            row(.format) {
                Picker("Format", selection: $options.format) {
                    ForEach(PhotoEditExportOptions.Format.allCases) { f in Text(f.title).tag(f) }
                }
            }
            if options.format.hasQuality {
                row(.quality) {
                    VStack(alignment: .leading) {
                        Text("Quality \(Int((options.quality * 100).rounded()))")
                        Slider(value: $options.quality, in: 0.5...1, step: 0.01)
                            .accessibilityLabel("Quality")
                            .accessibilityValue("\(Int((options.quality * 100).rounded()))")
                    }
                }
            }
            if let deep = options.format.deepColorTitle, let topic = EditHelpTopic.deepColor(options.format) {
                row(topic) {
                    Toggle(deep, isOn: $options.deepColor)
                }
            }
            row(.colorSpace) {
                Picker("Color Space", selection: $options.colorSpace) {
                    ForEach(PhotoEditExportOptions.ColorSpaceChoice.allCases) { c in Text(c.title).tag(c) }
                }
            }
            row(.size) {
                Picker("Size", selection: $sizeChoice) {
                    ForEach(Array(Self.sizes.enumerated()), id: \.offset) { index, size in Text(size.0).tag(index) }
                }
            }
            row(.metadata) {
                Picker("Metadata", selection: $options.metadata) {
                    ForEach(PhotoEditExportOptions.Metadata.allCases) { m in Text(m.title).tag(m) }
                }
            }
        }
    }

    /// A control with its "i" button at the trailing edge.
    private func row<Content: View>(_ topic: EditHelpTopic, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: Spacing.xs) {
            content()
            InfoButton(topic: topic)
        }
    }
}

// MARK: - Copy edits

struct PhotoEditCopySheet: View {
    @Bindable var model: PhotoEditorModel
    var close: () -> Void
    @State private var chosen: Set<PhotoEditSection> = []

    var body: some View {
        List {
            Section {
                ForEach(PhotoEditSync.choosable) { section in
                    let edited = PhotoEditSync.editedSections(model.document).contains(section)
                    Toggle(isOn: Binding(get: { chosen.contains(section) }, set: { on in
                        if on { chosen.insert(section) } else { chosen.remove(section) }
                    })) {
                        VStack(alignment: .leading) {
                            Text(section.longTitle)
                            if !edited { Text("Not changed").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            } footer: {
                Text("Paste applies only the chosen parts to another photo. Crop, masks, retouching and layers are off unless you choose them, because they depend on each photo's framing.")
            }
            Section {
                Button("Copy \(chosen.count) Part\(chosen.count == 1 ? "" : "s")") {
                    model.copyEdits(sections: chosen)
                    close()
                }
                .disabled(chosen.isEmpty)
            }
        }
        .navigationTitle("Copy Edits")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            chosen = PhotoEditSync.editedSections(model.document).intersection(PhotoEditSync.defaultSections)
            if chosen.isEmpty { chosen = PhotoEditSync.defaultSections }
        }
    }
}

// MARK: - Presets

struct PhotoEditPresetsSheet: View {
    @Bindable var model: PhotoEditorModel
    var close: () -> Void
    @State private var newName = ""

    var body: some View {
        List {
            Section(header: Text("Apply").sectionLabel()) {
                ForEach(model.presets) { preset in
                    Button {
                        model.applyPreset(preset)
                        close()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.name)
                            Text(preset.sections.sorted { $0.rawValue < $1.rawValue }.map(\.title).joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        if !preset.isBuiltIn {
                            Button("Delete", role: .destructive) { model.deletePreset(preset) }
                        }
                    }
                }
            }
            Section {
                TextField("Preset Name", text: $newName)
                Button("Save Current Edit as Preset") {
                    let sections = PhotoEditSync.editedSections(model.document).intersection(PhotoEditSync.defaultSections)
                    model.savePreset(named: newName, sections: sections.isEmpty ? PhotoEditSync.defaultSections : sections)
                    newName = ""
                }
                .disabled(!model.hasChanges)
            } header: {
                Text("New Preset").sectionLabel()
            } footer: {
                Text("A preset stores settings, not pixels: the light, colour, detail and effect settings you changed. Crop, masks, retouching and layers are not included.")
            }
        }
        .navigationTitle("Presets")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Versions

struct PhotoEditVersionsSheet: View {
    @Bindable var model: PhotoEditorModel
    var close: () -> Void
    @State private var newName = ""

    var body: some View {
        List {
            Section {
                TextField("Version Name", text: $newName)
                Button("Save Current Version") {
                    model.saveVersion(named: newName)
                    newName = ""
                }
            } footer: {
                Text("Versions are kept with the edit in this app. Restoring one is a normal step you can undo.")
            }
            if !model.versions.isEmpty {
                Section(header: Text("Saved Versions").sectionLabel()) {
                    ForEach(model.versions) { version in
                        Button {
                            model.restore(version)
                            close()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(version.name)
                                Text(version.created.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityHint("Restores this version")
                        .swipeActions {
                            Button("Delete", role: .destructive) { model.deleteVersion(version) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Versions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - History

struct PhotoEditHistorySheet: View {
    @Bindable var model: PhotoEditorModel
    var close: () -> Void

    var body: some View {
        List {
            Section {
                ForEach(Array(model.history.entries.enumerated().reversed()), id: \.element.id) { index, entry in
                    Button {
                        model.jump(to: entry)
                    } label: {
                        HStack {
                            Text(entry.label)
                                .foregroundStyle(index > model.history.index ? Color.secondary : Color.primary)
                            Spacer()
                            if index == model.history.index {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                    .accessibilityLabel("Current")
                            }
                        }
                    }
                }
            } footer: {
                Text("Tap a step to go back to it. Later steps stay available until you make a new change.")
            }
            if !model.saves.isEmpty {
                Section(header: Text("Saved").sectionLabel()) {
                    ForEach(Array(model.saves.enumerated()), id: \.offset) { _, save in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(saveTitle(save.kind))
                            Text("\(save.date.formatted(date: .abbreviated, time: .shortened)) \u{00B7} \(save.detail)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func saveTitle(_ kind: PhotoEditSaveEvent.Kind) -> String {
        switch kind {
        case .newPhoto: return "Saved as a new photo in Photos"
        case .photosEdit: return "Saved to the Photos item"
        case .file: return "Exported a file"
        }
    }
}
