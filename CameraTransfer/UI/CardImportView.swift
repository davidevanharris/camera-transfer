import SwiftUI
import UniformTypeIdentifiers
import Observation

/// State of "Import from card or USB" for one camera. Lives in AppModel, so an import keeps running
/// while the user looks at other screens.
@MainActor
@Observable
final class CardImportViewModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case ready
        case running
        case finished
    }

    let camera: CameraModel
    var phase: Phase = .idle
    var sourceName: String?
    var scannedCount = 0
    var files: [CardFile] = []
    var ignoredCount = 0
    var summary: [CardFileKind: CardKindSummary] = [:]
    var imported: Set<String> = []
    var options: CardImportOptions {
        didSet {
            if options != oldValue { options.save(for: camera) }
        }
    }
    var progress: CardImportProgress?
    var result: CardImportResult?
    var lastResult: CardImportResult?
    var message: String?
    var rememberedFolderName: String?

    @ObservationIgnored private let history: CardImportHistory
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var scopedURL: URL?
    @ObservationIgnored private var cancelRequested = false

    init(camera: CameraModel) {
        self.camera = camera
        self.options = CardImportOptions.load(for: camera)
        self.history = CardImportHistory(camera: camera)
        rememberedFolderName = rememberedFolder()?.lastPathComponent
    }

    var isBusy: Bool { phase == .scanning || phase == .running }

    var plannedItems: [CardImportItem] {
        CardImport.plan(files: files, options: options, imported: imported)
    }

    private var bookmarkKey: String { "cardImportBookmark.\(camera.rawValue)" }

    // MARK: Source

    func folderPicked(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let url):
            rememberBookmark(url)
            scan(url)
        }
    }

    func rescanRememberedFolder() {
        guard let url = rememberedFolder() else {
            message = "The card or drive is not available any more. Insert or connect it and choose it again."
            rememberedFolderName = nil
            return
        }
        scan(url)
    }

    func scan(_ url: URL) {
        guard !isBusy else { return }
        releaseScope()
        if url.startAccessingSecurityScopedResource() {
            scopedURL = url
        }
        sourceName = url.lastPathComponent
        phase = .scanning
        scannedCount = 0
        files = []
        result = nil
        message = nil
        let model = self
        task = Task {
            let scan = Task.detached(priority: .userInitiated) { () throws -> CardScanner.Result in
                try CardScanner.scan(root: url,
                                     isCancelled: { Task.isCancelled },
                                     progress: { count in Task { @MainActor in model.scannedCount = count } })
            }
            let outcome = await withTaskCancellationHandler {
                await scan.result
            } onCancel: {
                scan.cancel()
            }
            model.finishScan(outcome)
        }
    }

    private func finishScan(_ outcome: Result<CardScanner.Result, Error>) {
        task = nil
        switch outcome {
        case .success(let scan):
            files = scan.files
            ignoredCount = scan.ignored
            imported = history.importedKeys()
            summary = CardImport.summarize(files, imported: imported)
            phase = .ready
            if files.isEmpty {
                message = "No photos, RAW files or videos were found in \(sourceName ?? "the folder")."
            }
        case .failure(let error):
            phase = .idle
            releaseScope()
            message = error is CancellationError
                ? "Scan cancelled."
                : "Could not read \(sourceName ?? "the folder"): \(CameraError.userMessage(for: error, baseURL: nil))"
        }
    }

    // MARK: Run

    func run() {
        guard phase == .ready else { return }
        let items = plannedItems
        guard !items.isEmpty else { return }
        phase = .running
        cancelRequested = false
        progress = CardImportProgress(done: 0, total: items.count, currentName: "")
        let options = self.options
        let model = self
        task = Task {
            let executor = CardImportExecutor(camera: model.camera, history: model.history)
            let outcome = await executor.run(items: items,
                                             options: options,
                                             progress: { model.progress = $0 },
                                             isCancelled: { Task.isCancelled || model.cancelRequested })
            model.result = outcome
            model.lastResult = outcome
            model.imported = model.history.importedKeys()
            model.summary = CardImport.summarize(model.files, imported: model.imported)
            model.phase = .finished
            model.task = nil
        }
    }

    func cancel() {
        cancelRequested = true
        task?.cancel()
    }

    func done() {
        guard !isBusy else { return }
        phase = files.isEmpty ? .idle : .ready
        result = nil
    }

    func forgetImportHistory() {
        guard !isBusy else { return }
        history.reset()
        imported = []
        summary = CardImport.summarize(files, imported: imported)
        message = "All files on the card will show as new."
    }

    // MARK: Bookmark

    private func rememberBookmark(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
            rememberedFolderName = url.lastPathComponent
        }
    }

    private func rememberedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale { rememberBookmark(url) }
        return url
    }

    private func releaseScope() {
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
    }
}

// MARK: - Views

/// The import flow as Form sections, so it can sit inside another screen (DJI) or stand alone.
struct CardImportSections: View {
    @Bindable var model: CardImportViewModel
    @State private var showImporter = false

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                Label("Choose card or USB drive...", systemImage: "externaldrive")
            }
            .disabled(model.isBusy)
            if let name = model.rememberedFolderName {
                Button {
                    model.rescanRememberedFolder()
                } label: {
                    Label("Scan \"\(name)\" again", systemImage: "arrow.clockwise")
                }
                .disabled(model.isBusy)
            }
        } header: {
            Text("Import from card or USB")
        } footer: {
            Text("Pick the card (or its DCIM folder) in the Files picker; subfolders are searched. Proxy and sidecar files (.LRF, .THM, .SRT, .AAC, .WAV) are ignored.")
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.folder]) { result in
            model.folderPicked(result)
        }

        if model.phase == .scanning {
            Section {
                HStack {
                    ProgressView()
                    Text(model.scannedCount > 0 ? "\(model.scannedCount) files looked at..." : "Reading \(model.sourceName ?? "")...")
                        .foregroundStyle(.secondary)
                }
                Button("Cancel", role: .cancel) { model.cancel() }
            }
        }

        if let message = model.message {
            Section { Text(message).font(.footnote) }
        }

        if model.phase == .ready || model.phase == .finished || model.phase == .running, !model.files.isEmpty {
            Section {
                ForEach([CardFileKind.photo, .raw, .video], id: \.self) { kind in
                    if let summary = model.summary[kind] {
                        LabeledContent(kind.label,
                                       value: "\(summary.count) (\(size(summary.bytes))), \(summary.newCount) new")
                    }
                }
                if model.ignoredCount > 0 {
                    LabeledContent("Ignored", value: "\(model.ignoredCount)")
                }
            } header: {
                Text("On \(model.sourceName ?? "the card")")
            }

            Section {
                Toggle("Only files not imported before", isOn: $model.options.onlyNew)
                Toggle("Add photos to Photos", isOn: $model.options.addPhotos)
                Toggle("Import RAW", isOn: $model.options.importRAW)
                Toggle(isOn: $model.options.addVideos) {
                    VStack(alignment: .leading) {
                        Text("Add videos to Photos")
                        if let videos = model.summary[.video] {
                            Text("\(size(model.options.onlyNew ? videos.newBytes : videos.bytes)) of video")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Toggle("Also keep a copy in the app's folder", isOn: $model.options.keepCopy)
            } header: {
                Text("Options")
            } footer: {
                Text("A RAW with a JPEG of the same name becomes one RAW+JPEG item. Uses add-only Photos access; RAW pairing does not need to be on. Before each large file the app checks there is room for its copy and Photos' copy, and skips it with a message if not.")
            }
            .disabled(model.isBusy)

            if model.phase == .ready {
                let items = model.plannedItems
                Section {
                    Button {
                        model.run()
                    } label: {
                        Label("Import \(items.count) item\(items.count == 1 ? "" : "s") (\(size(CardImport.totalSize(items))))",
                              systemImage: "square.and.arrow.down")
                    }
                    .disabled(items.isEmpty)
                    Button("Forget import history for \(model.camera.shortName)", role: .destructive) {
                        model.forgetImportHistory()
                    }
                    .font(.footnote)
                }
            }
        }

        if model.phase == .running, let progress = model.progress {
            Section("Importing") {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                Text("\(progress.done) of \(progress.total)\(progress.currentName.isEmpty ? "" : ": \(progress.currentName)")")
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                Button("Cancel", role: .cancel) { model.cancel() }
                Text("Keep the app open and the card or cable connected. Cancel takes effect after the current file.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        if model.phase == .finished, let result = model.result {
            Section("Result") {
                Text(result.summaryLine)
                ForEach(result.skippedForSpace, id: \.self) { line in
                    Text(line).font(.caption).foregroundStyle(.orange)
                }
                ForEach(result.failures.prefix(100), id: \.self) { line in
                    Text(line).font(.caption).foregroundStyle(.red)
                }
                Button("Done") { model.done() }
            }
        }
    }
}

/// Stand-alone screen (secondary action on the Wi-Fi cameras' screens).
struct CardImportScreen: View {
    let model: CardImportViewModel

    var body: some View {
        Form {
            CardImportSections(model: model)
        }
        .navigationTitle("Import from card or USB")
    }
}

/// DJI Osmo Action 6: no wireless route yet, so the import flow is the whole screen.
struct DJICameraView: View {
    let model: CardImportViewModel

    var body: some View {
        Form {
            Section {
                Text("Wireless transfer from the Osmo Action 6 works only through DJI's Mimo app, so it is not supported here yet.")
                Text("Use the microSD card in a card reader, or connect the camera with a USB-C cable and turn on USB Mode on the camera (swipe down > Settings > USB Mode). Either way it shows up as a drive in the Files picker below.")
                Text("The camera must have been activated once in the DJI Mimo app; that is a one-time step the camera requires.")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            CardImportSections(model: model)
        }
        .navigationTitle(CameraModel.djiAction6.displayName)
    }
}
