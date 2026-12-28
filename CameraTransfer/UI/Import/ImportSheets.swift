import SwiftUI
import Photos

/// Lists the user's albums (with their folder path) and creates new ones. Full library access only.
struct PhotoAlbumPicker: View {
    let onChoose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var albums: [PhotoAlbumInfo] = []
    @State private var newTitle = ""
    @State private var showNewAlbum = false
    @State private var message: String?
    @State private var current = UserDefaults.standard.string(forKey: SettingsKey.importAlbumIdentifier)
    @State private var currentTitle = PhotoAlbums.chosenTitle()

    var body: some View {
        List {
            Section {
                Button {
                    newTitle = ""
                    showNewAlbum = true
                } label: {
                    Label("New album…", systemImage: "plus.rectangle.on.rectangle")
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.red)
                }
            }
            Section {
                albumRow(title: PhotoAlbums.defaultTitle, subtitle: "Made the first time something is added",
                         isCurrent: current == nil && currentTitle == PhotoAlbums.defaultTitle) {
                    PhotoAlbums.choose(id: nil, title: PhotoAlbums.defaultTitle)
                    finish(PhotoAlbums.defaultTitle)
                }
            } header: {
                Text("Suggested").sectionLabel()
            }
            Section {
                if albums.isEmpty {
                    Text("No albums yet.").foregroundStyle(.secondary)
                }
                ForEach(albums) { album in
                    albumRow(title: album.title, subtitle: album.folderPath.isEmpty ? nil : album.folderPath,
                             isCurrent: album.id == current) {
                        PhotoAlbums.choose(id: album.id, title: album.title)
                        finish(album.title)
                    }
                }
            } header: {
                Text("Your albums").sectionLabel()
            }
        }
        .navigationTitle("Album")
        .navigationBarTitleDisplayMode(.inline)
        .task { albums = PhotoAlbums.list() }
        .alert("New album", isPresented: $showNewAlbum) {
            TextField("Album name", text: $newTitle)
            Button("Create") { create() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("New photos from this app go into it.")
        }
    }

    private func albumRow(title: String, subtitle: String?, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isCurrent {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Current album")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func create() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        Task {
            do {
                if let created = try await PhotoAlbums.create(title: title) {
                    finish(created.title)
                } else {
                    message = "The album could not be created: it needs full access to Photos."
                }
            } catch {
                message = PlainError.line("The album could not be created. Nothing else was changed; try again.", detail: error.localizedDescription)
            }
        }
    }

    private func finish(_ title: String) {
        onChoose(title)
        dismiss()
    }
}

/// Filters: kinds, extensions, camera, dates, not yet imported.
struct ImportFilterSheet: View {
    @Bindable var model: ImporterModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Only Photos Not Imported Yet", isOn: $model.filter.notYetImported)
                    if !model.rejectedEarlierIDs.isEmpty {
                        Toggle("Import Rejected Too", isOn: $model.filter.includeRejectedEarlier)
                    }
                } footer: {
                    if !model.rejectedEarlierIDs.isEmpty {
                        Text(ImportRejectedWording.footnote(files: model.rejectedEarlierIDs.count))
                    }
                }
                Section(header: Text("Kind").sectionLabel()) {
                    ForEach(ImportMediaKind.allCases, id: \.self) { kind in
                        Toggle(kind.label, isOn: Binding(
                            get: { model.filter.kinds.contains(kind) },
                            set: { on in
                                if on { model.filter.kinds.insert(kind) } else { model.filter.kinds.remove(kind) }
                            }))
                    }
                }
                Section {
                    ForEach(model.availableExtensions, id: \.self) { ext in
                        Toggle(ext.uppercased(), isOn: Binding(
                            get: { model.filter.extensions.isEmpty || model.filter.extensions.contains(ext) },
                            set: { on in
                                var set = model.filter.extensions.isEmpty ? Set(model.availableExtensions) : model.filter.extensions
                                if on { set.insert(ext) } else { set.remove(ext) }
                                model.filter.extensions = set.count == model.availableExtensions.count ? [] : set
                            }))
                    }
                } header: {
                    Text("File type").sectionLabel()
                }
                if model.availableCameraModels.count > 1 {
                    Section(header: Text("Camera").sectionLabel()) {
                        ForEach(model.availableCameraModels, id: \.self) { name in
                            Toggle(name.isEmpty ? "Unknown camera" : name, isOn: Binding(
                                get: { model.filter.cameraModels.isEmpty || model.filter.cameraModels.contains(name) },
                                set: { on in
                                    var set = model.filter.cameraModels.isEmpty ? Set(model.availableCameraModels) : model.filter.cameraModels
                                    if on { set.insert(name) } else { set.remove(name) }
                                    model.filter.cameraModels = set.count == model.availableCameraModels.count ? [] : set
                                }))
                        }
                    }
                }
                Section(header: Text("Dates").sectionLabel()) {
                    Toggle("From", isOn: Binding(get: { model.filter.from != nil },
                                                 set: { model.filter.from = $0 ? (model.items.first?.sortDate ?? Date()) : nil }))
                    if let from = model.filter.from {
                        DatePicker("From", selection: Binding(get: { from }, set: { model.filter.from = $0 }), displayedComponents: .date)
                            .environment(\.timeZone, TimeZone(identifier: "UTC") ?? .current)
                    }
                    Toggle("To", isOn: Binding(get: { model.filter.to != nil },
                                               set: { model.filter.to = $0 ? (model.items.last?.sortDate ?? Date()) : nil }))
                    if let to = model.filter.to {
                        DatePicker("To", selection: Binding(get: { to }, set: { model.filter.to = $0 }), displayedComponents: .date)
                            .environment(\.timeZone, TimeZone(identifier: "UTC") ?? .current)
                    }
                }
                Section {
                    Button("Reset Filters") { model.filter = ImportFilter() }
                }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } }
            }
        }
    }
}

/// The confirmation text for deleting imported files from the card: counts, and that RAW and JPEG
/// of each pair are both deleted.
enum ImportDeleteWording {
    /// `keptOnCard`: files left out because their imported copy is gone or changed.
    static func message(_ items: [ImportItem], cardName: String, destination: ImportDestinationKind = .photos,
                        keptOnCard: Int = 0) -> String {
        let raw = items.filter { $0.kind == .raw }.count
        let jpeg = items.filter { $0.isJPEG }.count
        let other = items.count - raw - jpeg
        var parts: [String] = []
        if raw > 0 { parts.append("\(raw.formatted()) RAW") }
        if jpeg > 0 { parts.append("\(jpeg.formatted()) JPEG") }
        if other > 0 { parts.append("\(other.formatted()) other (videos and other photos)") }
        let breakdown = parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")"
        let place = destination == .appFolder ? "this app's folder" : "Photos"
        let kept = keptOnCard == 0 ? ""
            : " \(keptOnCard == 1 ? "1 other file stays" : "\(keptOnCard.formatted()) other files stay") on the card: \(keptOnCard == 1 ? "its" : "their") copy is no longer in \(place)."
        let checked = destination == .appFolder
            ? "Only files whose copy in this app's folder was checked"
            : "Only files whose copy Photos was read back to confirm (the RAW too, for pairs)"
        return "\(ImportCountWording.files(items.count).capitalizedFirst)\(breakdown) \(items.count == 1 ? "is" : "are") deleted from \(NameInText.quoted(cardName)). For RAW+JPEG pairs, both the RAW and the JPEG file are deleted. \(checked) and that were checked against the card are included; nothing else is touched.\(kept) This cannot be undone."
    }
}
