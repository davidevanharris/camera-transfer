import SwiftUI
import Combine
import QuickLook
import Observation

struct LibrarySnapshot: Sendable {
    var files: [CameraModel: [LocalFile]] = [:]
    var totalBytes: Int64 = 0
    /// Per file id: also in Photos or only here (the app's records, re-checked with Photos when it can).
    var statuses: [String: AppFilePhotosStatus] = [:]
    /// Photos could be read to check (Limited or Full access).
    var canCheckPhotos = false
}

/// Which files the On iPhone tab shows.
enum LibraryPhotosFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case onlyHere
    case inPhotos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .onlyHere: return "Only in This App"
        case .inPhotos: return "Also in Photos"
        }
    }
}

/// The words of the On iPhone header (pure, for tests).
enum LibraryWording {
    /// "18 files from the GR IV · 427 KB · 780 KB for all cameras"; "No files from the GR IV" (never
    /// "0 files · Zero KB · Zero KB in all", and never two sizes side by side without saying which is which).
    static func sizeLine(files: Int, camera: String, cameraBytes: Int64, totalBytes: Int64) -> String {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        let all = totalBytes > cameraBytes ? "\(size(totalBytes)) for all cameras" : nil
        guard files > 0 else {
            return ["No files from the \(camera)", all].compactMap { $0 }.joined(separator: " \u{00B7} ")
        }
        let count = files == 1 ? "1 file" : "\(files.formatted()) files"
        return ["\(count) from the \(camera)", size(cameraBytes), all].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    static func header(total: Int, inPhotos: Int, onlyHere: Int, unknown: Int) -> String {
        guard total > 0 else { return "Kept in this app" }
        var parts: [String] = []
        if inPhotos > 0 { parts.append("\(inPhotos) also in Photos") }
        if onlyHere > 0 { parts.append("\(onlyHere) only in this app") }
        if unknown > 0 { parts.append("\(unknown) not confirmed in Photos") }
        return "Kept in this app: " + parts.joined(separator: " \u{00B7} ")
    }

    static func addOnlyHereTitle(_ count: Int, canCheck: Bool) -> String {
        // The header above says which ones these are; the button says what it does.
        "Add \(count) to Photos\u{2026}"
    }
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
    var filter: LibraryPhotosFilter = .all
    /// A problem in plain language (U14), with its retry.
    var problem: PlainError?
    @ObservationIgnored var retry: (() -> Void)?

    private let store: LibraryStore

    init(store: LibraryStore = .shared) {
        self.store = store
    }

    /// Every file of the camera.
    var allFiles: [LocalFile] { snapshot.files[camera] ?? [] }

    /// The files the filter shows.
    var files: [LocalFile] {
        switch filter {
        case .all: return allFiles
        case .onlyHere: return allFiles.filter { !status(of: $0).isInPhotos }
        case .inPhotos: return allFiles.filter { status(of: $0).isInPhotos }
        }
    }

    func status(of file: LocalFile) -> AppFilePhotosStatus {
        snapshot.statuses[file.id] ?? (snapshot.canCheckPhotos ? .onlyHere : .unknown)
    }

    var inPhotosCount: Int { allFiles.filter { status(of: $0).isInPhotos }.count }
    var onlyHereFiles: [LocalFile] { allFiles.filter { !status(of: $0).isInPhotos } }
    var unknownCount: Int { allFiles.filter { status(of: $0) == .unknown }.count }

    var cameraBytes: Int64 { allFiles.reduce(0) { $0 + $1.size } }

    var selectedFiles: [LocalFile] { files.filter { selection.contains($0.id) } }

    @ObservationIgnored private var reloading: Task<Void, Never>?
    @ObservationIgnored private var reloadAgain = false
    /// Reads of the files and Photos done so far (for tests).
    @ObservationIgnored private(set) var reloadPasses = 0

    /// Reloads the list. Calls that arrive while a reload runs (a Sony burst over FTP changes the
    /// refresh token for every file) do not start reloads of their own beside it: one more pass runs
    /// after the current one, and every caller waits for that.
    func reload() async {
        if let running = reloading {
            reloadAgain = true
            await running.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                self.reloadAgain = false
                await self.reloadOnce()
            } while self.reloadAgain
            self.reloading = nil
        }
        reloading = task
        await task.value
    }

    private func reloadOnce() async {
        reloadPasses += 1
        isLoading = true
        let store = self.store
        let result = await Task.detached(priority: .userInitiated) { () -> LibrarySnapshot in
            var snapshot = LibrarySnapshot()
            var all: [LocalFile] = []
            for camera in CameraModel.allCases {
                let files = store.files(for: camera)
                snapshot.files[camera] = files
                snapshot.totalBytes += files.reduce(0) { $0 + $1.size }
                all.append(contentsOf: files)
            }
            let knowledge = PhotosKnowledgeLoader.load()
            snapshot.canCheckPhotos = knowledge.existingAssets != nil
            for (id, fact) in PhotosKnowledgeLoader.facts(for: all) {
                snapshot.statuses[id] = knowledge.status(fact)
            }
            return snapshot
        }.value
        snapshot = result
        let valid = Set(allFiles.map(\.id))
        selection = selection.intersection(valid)
        isLoading = false
    }

    /// Deletes from this app with Undo: the files move to a holding folder at once and are removed for
    /// good when the Undo offer ends (`UndoCenter`). Only files inside Documents are touched.
    func delete(_ toDelete: [LocalFile]) async {
        let documents = store.documentsURL
        let urls = toDelete.map(\.url)
        let held = await Task.detached(priority: .userInitiated) {
            HeldDeletion.hold(urls, documentsURL: documents)
        }.value
        for file in toDelete { LocalThumbnailCache.shared.remove(file.url) }
        selection = []
        isSelecting = false
        if held.failures > 0 {
            problem = PlainError.deleteFailed(failed: held.failures)
            let failed = toDelete.filter { file in !held.moved.contains { $0.original == file.url } }
            retry = { [weak self] in _ = Task { await self?.delete(failed) } }
        }
        await reload()
        guard held.heldCount > 0 else { return }
        let count = held.heldCount
        UndoCenter.shared.postReportingOutcome(count == 1 ? "1 item deleted from this app." : "\(count.formatted()) items deleted from this app.",
                               commit: { _ = Task.detached(priority: .utility) { held.commit() } },
                               undo: { [weak self] in
                                   _ = Task {
                                       let result = await Task.detached(priority: .userInitiated) { held.restore() }.value
                                       // Says "Undone" only when every file is back where it was.
                                       UndoCenter.shared.reportUndoOutcome(result.message, shows: false)
                                       self?.message = result.message
                                       ImportLog.shared.append("\(AppTab.onDevice.title): Undo delete: \(result.restoredInPlace) back in place, \(result.restoredElsewhere.count) back under a new name, \(result.stillHeld) kept aside.")
                                       await self?.reload()
                                   }
                               })
    }

    func exportToPhotos(_ toExport: [LocalFile]) async {
        guard !toExport.isEmpty else { return }
        isExporting = true
        defer { isExporting = false }
        do {
            let result = try await PhotoExporter.export(toExport.map(\.url), camera: toExport.first?.camera)
            var text = result.line
            if !result.failures.isEmpty { text += " " + result.failures.prefix(5).joined(separator: "; ") }
            message = text
            ImportLog.shared.append("\(AppTab.onDevice.title): \(text)")
        } catch {
            problem = PlainError.addToPhotosFailed(count: toExport.count, reason: CameraError.userMessage(for: error, baseURL: nil))
            retry = { [weak self] in _ = Task { await self?.exportToPhotos(toExport) } }
        }
        selection = []
        isSelecting = false
        await reload()
    }
}

struct LibraryView: View {
    @Bindable var model: LibraryViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Changes whenever the FTP server receives a file, so the list refreshes.
    var refreshToken: Date?
    /// RAW catch-up screen state and the cameras it can read RAWs from.
    var rawPairing: RawPairingViewModel
    var cameras: [CameraBrowserViewModel]
    /// For Import History.
    var importer: ImporterModel? = nil
    var openSettings: (() -> Void)? = nil
    /// The empty state's one action: go to Import.
    var openImport: (() -> Void)? = nil
    /// The root More menu (U17); nil keeps the old gear.
    var app: AppModel? = nil

    @State private var previewURL: URL?
    @State private var pendingDelete: [LocalFile] = []
    @State private var showDeleteConfirmation = false
    @State private var showBackup = false
    @State private var showLibraryTools = false
    @State private var confirmAddOnlyHere = false
    /// The photo open in the editor.
    @State private var editingFile: LocalFile?
    /// Photos chosen for batch editing and export.
    @State private var batchEditURLs: [URL] = []
    @State private var showBatchEdit = false
    @State private var editorFile: LocalFile?

    @AppStorage(PhotoGridDensity.key) private var density = PhotoGridDensity.defaultLevel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                cameraChips
                    .padding(.horizontal, -Spacing.screen)
                summary
                if !model.allFiles.isEmpty {
                    filterPicker
                }
                if let message = model.message {
                    Banner(kind: .info, message: message, onDismiss: { model.message = nil })
                }
                if let problem = model.problem {
                    PlainErrorCard(error: problem,
                                   primary: model.retry == nil ? nil : {
                                       let retry = model.retry
                                       model.problem = nil
                                       retry?()
                                   },
                                   onDismiss: { model.problem = nil })
                }
                if model.files.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: PhotoGridDensity.columns(level: density), spacing: PhotoGridDensity.spacing) {
                        ForEach(model.files) { file in
                            LocalThumbnailCell(file: file,
                                               isSelecting: model.isSelecting,
                                               isSelected: model.selection.contains(file.id),
                                               status: model.status(of: file))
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
                                    if file.kind == .video {
                                        Button { editorFile = file } label: { Label("Edit Video", systemImage: "film") }
                                    } else {
                                        Button {
                                            editingFile = file
                                        } label: {
                                            Label("Edit", systemImage: "slider.horizontal.3")
                                        }
                                    }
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
                            HistoryTimelineView(openImport: openImport)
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
                    if let app {
                        NavigationLink {
                            TripsView(app: app)
                        } label: {
                            NavigationRowLabel(title: TripWording.title, subtitle: TripWording.entrySubtitle, symbol: "calendar")
                                .padding(.horizontal, Spacing.l)
                                .padding(.vertical, Spacing.s)
                                .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    rawCatchUpRow
                    if let app {
                        LearnEntryRow { app.selectedTab = .learn }
                    }
                }
                // Set apart from the photos above: these rows are not part of the grid.
                .padding(.top, Spacing.xl)
                .overlay(alignment: .top) { Divider() }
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
            if !model.isSelecting, ShellOptions.settingsInMoreMenu, let app {
                // U17: Select, then one More menu (Back Up joins Settings, History, What's New, Help).
                ToolbarItem(placement: .topBarTrailing) {
                    RootMoreMenu(app: app) {
                        Button { presentAfterMenu { showBackup = true } } label: {
                            Label("Back Up to a Drive", systemImage: "externaldrive.badge.checkmark")
                        }
                        .disabled(model.files.isEmpty)
                        // The same screen as Settings › Library Tools; it explains "Full library (offline)"
                        // itself when access is add-only.
                        Button { presentAfterMenu { showLibraryTools = true } } label: {
                            Label(LibraryToolsEntry.title, systemImage: LibraryToolsEntry.symbol)
                        }
                        .accessibilityHint(LibraryToolsEntry.accessibilityHint(hasFullLibrary: PhotoAccess.hasFullLibrary()))
                        Divider()
                    }
                }
            } else if !model.isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showBackup = true
                    } label: {
                        Label("Back Up to a Drive", systemImage: "externaldrive.badge.checkmark")
                    }
                    .disabled(model.files.isEmpty)
                }
                if let openSettings {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: openSettings) {
                            Label("Settings", systemImage: "gearshape")
                        }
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
        .animation(reduceMotion ? nil : .default, value: model.isSelecting)
        .refreshable { await model.reload() }
        .task { await model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: .importHistoryChanged)) { _ in
            Task { await model.reload() }
        }
        .confirmationDialog(LibraryWording.addOnlyHereTitle(model.onlyHereFiles.count, canCheck: model.snapshot.canCheckPhotos),
                            isPresented: $confirmAddOnlyHere, titleVisibility: .visible) {
            Button("Add \(model.onlyHereFiles.count.formatted()) to Photos") {
                let files = model.onlyHereFiles
                Task { await model.exportToPhotos(files) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Copies stay in this app. A RAW and its JPEG become one Photos item.")
        }
        .onChange(of: refreshToken) { _, _ in
            Task { await model.reload() }
        }
        .quickLookPreview($previewURL)
        .fullScreenCover(item: $editingFile) { file in
            PhotoEditorView(source: .file(file.url)) { editingFile = nil }
        }
        .sheet(isPresented: $showBatchEdit) {
            PhotoEditBatchView(urls: batchEditURLs) { showBatchEdit = false }
        }
        .fullScreenCover(item: $editorFile) { file in VideoEditorScreen(newProjectFrom: file.url) }
        .navigationDestination(isPresented: $showLibraryTools) { LibraryToolsView() }
        .sheet(isPresented: $showBackup) {
            NavigationStack {
                BackupToDriveView(source: BackupSourceDescription(name: AppTab.onDevice.title,
                                                                  root: LibraryStore.shared.documentsURL,
                                                                  // The folder keeps its first name, so later backups find the earlier one.
                                                                  folderOnDrive: FileNameCleaner.clean("\(AppIdentity.displayName) On \(AppIdentity.deviceWord)", fallback: "Backup")))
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
            let statuses = pendingDelete.map { model.status(of: $0) }
            Text(LibraryDeleteWording.message(total: pendingDelete.count,
                                              notInPhotos: statuses.filter { $0 == .onlyHere }.count,
                                              unknown: statuses.filter { $0 == .unknown }.count))
        }
    }

    /// Empty screens teach the one action to take (U15).
    @ViewBuilder
    private var emptyState: some View {
        if model.isLoading {
            // Loading is not an empty state.
            StatusLabel(kind: .running, text: "Reading what's kept in this app")
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.xxl)
        } else if model.snapshot.files.values.allSatisfy(\.isEmpty) {
            EmptyStateView(symbol: "photo.on.rectangle.angled",
                           title: "Nothing stored in this app",
                           message: "Imports go to Photos. An item shows here when you keep a copy in this app, or when a camera sends it over Wi-Fi.") {
                if let openImport {
                    Button("Go to Import", action: openImport)
                        .buttonStyle(.ds(.primary))
                }
            }
        } else if model.allFiles.isEmpty {
            EmptyStateView(symbol: "photo.on.rectangle.angled",
                           title: "Nothing from the \(model.camera.shortName) here",
                           message: "Other cameras have files kept in this app. Pick one above, or import from this one.") {
                if let openImport {
                    Button("Go to Import", action: openImport)
                        .buttonStyle(.ds(.primary))
                }
            }
        } else {
            EmptyStateView(symbol: "line.3.horizontal.decrease.circle", title: "Nothing Matches the Filter") {
                Button("Show All") { model.filter = .all }
                    .buttonStyle(.ds(.secondary))
            }
        }
    }

    private var deleteTitle: String {
        pendingDelete.count == 1 ? "Delete \(pendingDelete[0].name)?" : "Delete \(pendingDelete.count.formatted()) files?"
    }

    /// One chip per camera with its file count, like albums.
    private var cameraChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                // Cameras with no files here are left out (the one shown stays, even when empty).
                ForEach(CameraModel.displayOrder.filter { (model.snapshot.files[$0]?.count ?? 0) > 0 || $0 == model.camera }) { camera in
                    let isOn = model.camera == camera
                    let count = model.snapshot.files[camera]?.count ?? 0
                    Button {
                        model.camera = camera
                        model.selection = []
                    } label: {
                        HStack(spacing: Spacing.xs) {
                            Text(camera.shortName)
                            Text("\(count)").foregroundStyle(isOn ? Color.dsOnAccent.opacity(0.8) : Color.secondary)
                        }
                        .font(.subheadline.weight(isOn ? .semibold : .regular).monospaced())
                        .padding(.horizontal, Spacing.m)
                        .frame(minHeight: HitTarget.minimum)
                        .foregroundStyle(isOn ? Color.dsOnAccent : Color.primary)
                        .background(isOn ? Color.accentColor : Color.dsFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(camera.displayName), \(CountText.of(count, "file"))")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, Spacing.screen)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(LibraryWording.header(total: model.allFiles.count, inPhotos: model.inPhotosCount,
                                       onlyHere: model.onlyHereFiles.count - model.unknownCount, unknown: model.unknownCount))
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(LibraryWording.sizeLine(files: model.allFiles.count, camera: model.camera.shortName,
                                         cameraBytes: model.cameraBytes, totalBytes: model.snapshot.totalBytes))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospaced()
                .fixedSize(horizontal: false, vertical: true)
            if !model.onlyHereFiles.isEmpty && !model.isSelecting {
                Button(LibraryWording.addOnlyHereTitle(model.onlyHereFiles.count, canCheck: model.snapshot.canCheckPhotos)) {
                    confirmAddOnlyHere = true
                }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                .disabled(model.isExporting)
            }
        }
    }

    private var filterPicker: some View {
        // Rebuilt only when the filter changes: export progress re-renders this screen several times a second.
        StableMenu(key: model.filter) {
            Picker("Show", selection: $model.filter) {
                ForEach(LibraryPhotosFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
        } label: {
            Label("Show: \(model.filter.title)", systemImage: model.filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .font(.subheadline)
                .frame(minHeight: HitTarget.minimum)
        }
        .equatable()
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
        Button {
            batchEditURLs = selected.filter { $0.kind != .video }.map(\.url)
            showBatchEdit = true
        } label: {
            Label("Edit", systemImage: "slider.horizontal.3")
        }
        .disabled(selected.allSatisfy { $0.kind == .video })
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
    var status: AppFilePhotosStatus = .unknown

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
                        .foregroundStyle(Color.white, isSelected ? Color.accentColor : Color.black.opacity(0.4))
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if status.isInPhotos {
                    Image(systemName: "photo.fill.on.rectangle.fill")
                        .font(.caption2)
                        .padding(Spacing.xs)
                        .background(.black.opacity(0.5), in: Circle())
                        .foregroundStyle(.white)
                        .padding(Spacing.xs)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(file.name), \(file.kind.label), \(statusLabel)")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .task(id: file.id) {
                if image == nil {
                    image = LocalThumbnailCache.shared.cachedImage(for: file.url)
                }
                if image == nil {
                    image = await LocalThumbnailCache.shared.thumbnail(for: file)
                }
            }
    }

    private var statusLabel: String {
        switch status {
        case .inPhotos(let confirmed): return confirmed ? "also in Photos" : "sent to Photos, not confirmed"
        case .onlyHere: return "only in this app"
        case .unknown: return "no record of being in Photos"
        }
    }
}

/// The delete confirmation's message: true for the files chosen. Files that exist only in this app are
/// named as such, since once Undo ends nothing else has a copy.
enum LibraryDeleteWording {
    static func message(total: Int, notInPhotos: Int, unknown: Int) -> String {
        let one = total == 1
        var text = one ? "It is deleted from this app; you can undo for a few seconds. Nothing on the camera is deleted."
                       : "They are deleted from this app; you can undo for a few seconds. Nothing on the camera is deleted."
        if notInPhotos > 0 {
            text += one ? " It is not in Photos, so once Undo ends it is gone for good."
                        : " \(notInPhotos) of them \(notInPhotos == 1 ? "is" : "are") not in Photos and \(notInPhotos == 1 ? "is" : "are") gone for good once Undo ends."
        } else if unknown > 0 {
            text += one ? " This app can\u{2019}t check whether it is in Photos."
                        : " This app can\u{2019}t check whether \(unknown == total ? "they are" : "\(unknown) of them \(unknown == 1 ? "is" : "are")") in Photos."
        } else {
            text += one ? " Its copy in Photos stays." : " Their copies in Photos stay."
        }
        return text
    }
}
