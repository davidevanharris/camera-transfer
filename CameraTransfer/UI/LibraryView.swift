import SwiftUI
import QuickLook
import Observation

struct LibrarySnapshot: Sendable {
    var files: [CameraModel: [LocalFile]] = [:]
    var totalBytes: Int64 = 0
}

@MainActor
@Observable
final class LibraryViewModel {
    var camera: CameraModel = .ricoh
    var snapshot = LibrarySnapshot()
    var isLoading = false
    var isSelecting = false
    var selection: Set<String> = []
    var message: String?
    var isExporting = false

    private let store: LibraryStore

    init(store: LibraryStore = .shared) {
        self.store = store
    }

    var files: [LocalFile] { snapshot.files[camera] ?? [] }

    var cameraBytes: Int64 { files.reduce(0) { $0 + $1.size } }

    var selectedFiles: [LocalFile] { files.filter { selection.contains($0.id) } }

    func reload() async {
        isLoading = true
        let store = self.store
        let result = await Task.detached(priority: .userInitiated) { () -> LibrarySnapshot in
            var snapshot = LibrarySnapshot()
            for camera in CameraModel.allCases {
                let files = store.files(for: camera)
                snapshot.files[camera] = files
                snapshot.totalBytes += files.reduce(0) { $0 + $1.size }
            }
            return snapshot
        }.value
        snapshot = result
        let valid = Set(files.map(\.id))
        selection = selection.intersection(valid)
        isLoading = false
    }

    func delete(_ toDelete: [LocalFile]) async {
        var failures = 0
        for file in toDelete {
            do {
                try store.delete(file)
                LocalThumbnailCache.shared.remove(file.url)
            } catch {
                failures += 1
            }
        }
        message = failures == 0 ? "Deleted \(toDelete.count) file(s)." : "Could not delete \(failures) file(s)."
        selection = []
        isSelecting = false
        await reload()
    }

    func exportToPhotos(_ toExport: [LocalFile]) async {
        guard !toExport.isEmpty else { return }
        isExporting = true
        defer { isExporting = false }
        do {
            let result = try await PhotoExporter.export(toExport.map(\.url), camera: toExport.first?.camera)
            if result.failures.isEmpty {
                message = "Added \(result.added) item(s) to Photos."
            } else {
                message = "Added \(result.added) item(s) to Photos. Failed: " + result.failures.joined(separator: "; ")
            }
        } catch {
            message = CameraError.userMessage(for: error, baseURL: nil)
        }
    }
}

struct LibraryView: View {
    @Bindable var model: LibraryViewModel
    /// Changes whenever the FTP server receives a file, so the list refreshes.
    var refreshToken: Date?
    /// RAW catch-up screen state and the cameras it can read RAWs from.
    var rawPairing: RawPairingViewModel
    var cameras: [CameraBrowserViewModel]
    /// For Import History.
    var importer: ImporterModel? = nil
    var openSettings: (() -> Void)? = nil

    @State private var previewURL: URL?
    @State private var pendingDelete: [LocalFile] = []
    @State private var showDeleteConfirmation = false
    @State private var showBackup = false

    @AppStorage(PhotoGridDensity.key) private var density = PhotoGridDensity.defaultLevel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                cameraChips
                    .padding(.horizontal, -Spacing.screen)
                summary
                if let message = model.message {
                    Banner(kind: .info, message: message, onDismiss: { model.message = nil })
                }
                if model.files.isEmpty {
                    EmptyStateView(symbol: "photo.on.rectangle.angled",
                                   title: model.isLoading ? "Loading…" : "No photos from the \(model.camera.shortName) yet",
                                   message: model.isLoading ? nil : "Photos you keep in this app instead of Photos appear here: Wi-Fi downloads, copies you choose to keep, and photos the camera sends.")
                } else {
                    LazyVGrid(columns: PhotoGridDensity.columns(level: density), spacing: PhotoGridDensity.spacing) {
                        ForEach(model.files) { file in
                            LocalThumbnailCell(file: file,
                                               isSelecting: model.isSelecting,
                                               isSelected: model.selection.contains(file.id))
                                .onTapGesture {
                                    if model.isSelecting {
                                        if model.selection.contains(file.id) {
                                            model.selection.remove(file.id)
                                        } else {
                                            model.selection.insert(file.id)
                                        }
                                    } else {
                                        previewURL = file.url
                                    }
                                }
                                .contextMenu {
                                    ShareLink(item: file.url) {
                                        Label("Share", systemImage: "square.and.arrow.up")
                                    }
                                    Button {
                                        Task { await model.exportToPhotos([file]) }
                                    } label: {
                                        Label("Add to Photos", systemImage: "photo.badge.plus")
                                    }
                                    Button(role: .destructive) {
                                        pendingDelete = [file]
                                        showDeleteConfirmation = true
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    // Edge to edge, as in Photos; pinch to change the thumbnail size.
                    .padding(.horizontal, -Spacing.screen)
                    .photoGridPinch(level: $density)
                }
                VStack(spacing: Spacing.s) {
                    if let importer {
                        NavigationLink {
                            ImportHistoryView(model: importer)
                        } label: {
                            NavigationRowLabel(title: "Import History",
                                               subtitle: importer.history.first.map { "Last: \($0.headline)" } ?? "Every import, with what went where",
                                               symbol: "clock.arrow.circlepath")
                                .padding(.horizontal, Spacing.l)
                                .padding(.vertical, Spacing.s)
                                .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    rawCatchUpRow
                }
                .padding(.top, Spacing.l)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.xxl)
        }
        .navigationTitle(AppTab.onDevice.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(model.isSelecting ? "Done" : "Select") {
                    model.isSelecting.toggle()
                    if !model.isSelecting { model.selection = [] }
                }
                .fontWeight(model.isSelecting ? .semibold : .regular)
                .disabled(model.files.isEmpty)
            }
            if !model.isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showBackup = true
                    } label: {
                        Label("Back Up to a Drive", systemImage: "externaldrive.badge.checkmark")
                    }
                    .disabled(model.files.isEmpty)
                }
            }
            if let openSettings, !model.isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: openSettings) {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
            if model.isSelecting {
                ToolbarItemGroup(placement: .bottomBar) {
                    selectionBar
                }
            }
        }
        // While selecting, the selection toolbar takes the place of the tab bar, as in Photos:
        // the floating tab bar otherwise sits on top of Select all, Share and Delete.
        .toolbar(model.isSelecting ? .hidden : .visible, for: .tabBar)
        .animation(.default, value: model.isSelecting)
        .refreshable { await model.reload() }
        .task { await model.reload() }
        .onChange(of: refreshToken) { _, _ in
            Task { await model.reload() }
        }
        .quickLookPreview($previewURL)
        .sheet(isPresented: $showBackup) {
            NavigationStack {
                BackupToDriveView(source: BackupSourceDescription(name: AppTab.onDevice.title,
                                                                  root: LibraryStore.shared.documentsURL,
                                                                  folderOnDrive: FileNameCleaner.clean("\(AppIdentity.displayName) \(AppTab.onDevice.title)", fallback: "Backup")))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showBackup = false } }
                }
            }
        }
        .confirmationDialog(deleteTitle, isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let files = pendingDelete
                pendingDelete = []
                Task { await model.delete(files) }
            }
            Button("Cancel", role: .cancel) {
                pendingDelete = []
            }
        } message: {
            Text("They are deleted from this app. Copies on the camera and in Photos stay.")
        }
    }

    private var deleteTitle: String {
        pendingDelete.count == 1 ? "Delete \(pendingDelete[0].name)?" : "Delete \(pendingDelete.count) files?"
    }

    /// One chip per camera with its file count, like albums.
    private var cameraChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                ForEach(CameraModel.displayOrder) { camera in
                    let isOn = model.camera == camera
                    let count = model.snapshot.files[camera]?.count ?? 0
                    Button {
                        model.camera = camera
                        model.selection = []
                    } label: {
                        HStack(spacing: Spacing.xs) {
                            Text(camera.shortName)
                            Text("\(count)").foregroundStyle(isOn ? Color.white.opacity(0.8) : Color.secondary)
                        }
                        .font(.subheadline.weight(isOn ? .semibold : .regular).monospacedDigit())
                        .padding(.horizontal, Spacing.m)
                        .frame(minHeight: 44)
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .background(isOn ? Color.accentColor : Color.dsFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(camera.displayName), \(count) files")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, Spacing.screen)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Kept in this app, not in Photos")
                .font(.subheadline.weight(.semibold))
            Text("\(model.files.count) files from the \(model.camera.shortName) \u{00B7} \(ByteCountFormatter.string(fromByteCount: model.cameraBytes, countStyle: .file)) \u{00B7} \(ByteCountFormatter.string(fromByteCount: model.snapshot.totalBytes, countStyle: .file)) in all")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var rawCatchUpRow: some View {
        NavigationLink {
            RawPairingView(model: rawPairing, cameras: cameras)
        } label: {
            NavigationRowLabel(title: "RAW Catch-Up",
                               subtitle: rawPairing.pendingDeletionCount > 0
                                   ? "\(rawPairing.pendingDeletionCount) replaced JPEGs to remove"
                                   : "Pair RAW files with JPEGs already in Photos",
                               symbol: "camera.aperture",
                               tint: rawPairing.pendingDeletionCount > 0 ? .dsWarning : .accentColor)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
                .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var selectionBar: some View {
        let selected = model.selectedFiles
        Button("Select all") {
            model.selection = Set(model.files.map(\.id))
        }
        Spacer()
        ShareLink(items: selected.map(\.url)) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .disabled(selected.isEmpty)
        Spacer()
        Button {
            Task { await model.exportToPhotos(selected) }
        } label: {
            Label("Add to Photos", systemImage: "photo.badge.plus")
        }
        .disabled(selected.isEmpty || model.isExporting)
        Spacer()
        Button(role: .destructive) {
            pendingDelete = selected
            showDeleteConfirmation = true
        } label: {
            Label("Delete", systemImage: "trash")
        }
        .disabled(selected.isEmpty)
    }
}

struct LocalThumbnailCell: View {
    let file: LocalFile
    let isSelecting: Bool
    let isSelected: Bool

    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: file.kind.systemImage)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .clipped()
            .overlay {
                if isSelected {
                    Color.white.opacity(0.25)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if file.kind != .jpeg {
                    Text(file.kind == .other ? file.url.pathExtension.uppercased() : file.kind.label.uppercased())
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.5), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white, isSelected ? Color.accentColor : Color.black.opacity(0.2))
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .padding(5)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(file.name), \(file.kind.label)\(isSelected ? ", selected" : "")")
            .accessibilityAddTraits(.isButton)
            .task(id: file.id) {
                if image == nil {
                    image = LocalThumbnailCache.shared.cachedImage(for: file.url)
                }
                if image == nil {
                    image = await LocalThumbnailCache.shared.thumbnail(for: file)
                }
            }
    }
}
