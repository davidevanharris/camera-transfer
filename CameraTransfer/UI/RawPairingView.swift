import SwiftUI
import Photos
import UniformTypeIdentifiers
import Observation

/// Drives the RAW catch-up screen: choose a source, scan, show the plan, run it, show the result.
@MainActor
@Observable
final class RawPairingViewModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case planned
        case running
        case finished
    }

    var phase: Phase = .idle
    var sourceName: String?
    var scannedCount = 0
    var plan: RawPairingPlan?
    var progress: RawPairingProgress?
    var result: RawPairingRunResult?
    var message: String?
    var deletionMessage: String?
    var pendingDeletionCount = 0
    var isDeleting = false
    var rememberedFolderName: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var scopedURL: URL?
    @ObservationIgnored private var provider: RawFileProvider?
    @ObservationIgnored private var cancelRequested = false
    @ObservationIgnored private let linkStore: PhotoLinkStore

    init(linkStore: PhotoLinkStore = .shared) {
        self.linkStore = linkStore
        refreshPending()
        rememberedFolderName = rememberedFolder()?.lastPathComponent
    }

    var isBusy: Bool {
        phase == .scanning || phase == .running || isDeleting
    }

    func refreshPending() {
        pendingDeletionCount = linkStore.linksWithPendingDeletion().reduce(0) { $0 + $1.replacedIdentifiers.count }
    }

    // MARK: Sources

    func folderPicked(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let url):
            rememberBookmark(url)
            scanFolder(url)
        }
    }

    func rescanRememberedFolder() {
        guard let url = rememberedFolder() else {
            message = "The last folder or card is no longer available. Choose it again."
            rememberedFolderName = nil
            return
        }
        scanFolder(url)
    }

    func scanFolder(_ url: URL) {
        guard !isBusy else { return }
        releaseScope()
        if url.startAccessingSecurityScopedResource() {
            scopedURL = url
        }
        provider = FolderFileProvider()
        beginScan(sourceName: url.lastPathComponent)
        let model = self
        task = Task {
            let scan = Task.detached(priority: .userInitiated) { () throws -> [RawCandidate] in
                try RawFolderScanner.scan(root: url,
                                          isCancelled: { Task.isCancelled },
                                          progress: { count in
                                              Task { @MainActor in model.scannedCount = count }
                                          }).raws
            }
            let outcome = await withTaskCancellationHandler {
                await scan.result
            } onCancel: {
                scan.cancel()
            }
            model.finishScan(outcome)
        }
    }

    func scanCamera(_ camera: CameraBrowserViewModel) {
        guard !isBusy else { return }
        guard let client = camera.activeClient else {
            message = "Connect to the \(camera.camera.displayName) in its tab first, then come back here."
            return
        }
        guard !camera.isBusy else {
            message = "The \(camera.camera.displayName) is busy (downloading or auto-transfer). Try again when it is idle."
            return
        }
        releaseScope()
        provider = CameraFileProvider(client: client)
        beginScan(sourceName: camera.camera.displayName)
        let cameraModel = camera.camera
        let model = self
        task = Task {
            do {
                let list = try await client.listPhotos()
                let raws = RawFolderScanner.candidates(fromCameraListing: list, camera: cameraModel)
                model.finishScan(.success(raws))
            } catch {
                model.finishScan(.failure(error))
            }
        }
    }

    private func beginScan(sourceName: String) {
        self.sourceName = sourceName
        phase = .scanning
        scannedCount = 0
        plan = nil
        result = nil
        message = nil
        deletionMessage = nil
    }

    private func finishScan(_ outcome: Result<[RawCandidate], Error>) {
        task = nil
        switch outcome {
        case .success(let raws):
            buildPlan(raws)
        case .failure(let error):
            phase = .idle
            releaseScope()
            if error is CancellationError || Task.isCancelled {
                message = "Scan cancelled."
            } else {
                message = "Could not scan \(sourceName ?? "the source"): \(CameraError.userMessage(for: error, baseURL: nil))"
            }
        }
    }

    private func buildPlan(_ raws: [RawCandidate]) {
        let mode = PhotoLibraryAccess.rawPairingMode()
        let stems = Set(raws.map(\.stem))
        let relevant = linkStore.allLinks().filter { stems.contains($0.stem) }
        let status = mode == .pairInPhotos ? RawPairingExecutor.assetStatus(for: relevant) : [:]
        let options = RawPairingOptions(mode: mode,
                                        importUnmatched: UserDefaults.standard.bool(forKey: SettingsKey.rawPairingImportUnmatched))
        plan = RawPairingPlanner.plan(raws: raws, links: relevant, status: status, options: options)
        refreshPending()
        phase = .planned
        if raws.isEmpty {
            message = "No RAW files (ORF, ORI, DNG, ARW, RAF, CR3, NEF, RW2) were found in \(sourceName ?? "the source")."
        }
    }

    // MARK: Run

    func run() {
        guard let plan, let provider, !isBusy else { return }
        phase = .running
        cancelRequested = false
        result = nil
        deletionMessage = nil
        progress = RawPairingProgress(done: 0, total: plan.actionableCount, currentName: "")
        let model = self
        task = Task {
            let executor = RawPairingExecutor(linkStore: model.linkStore)
            let outcome = await executor.run(plan: plan,
                                             provider: provider,
                                             progress: { model.progress = $0 },
                                             isCancelled: { Task.isCancelled || model.cancelRequested })
            model.result = outcome
            model.deletionMessage = RawPairingViewModel.describe(outcome.deletion)
            model.phase = .finished
            model.task = nil
            model.plan = nil
            model.releaseScope()
            model.refreshPending()
        }
    }

    func cancel() {
        cancelRequested = true
        task?.cancel()
    }

    func reset() {
        guard !isBusy else { return }
        phase = .idle
        plan = nil
        result = nil
        message = nil
        deletionMessage = nil
        releaseScope()
    }

    func removeReplacedJPEGs() {
        guard !isBusy else { return }
        isDeleting = true
        let model = self
        Task {
            let outcome = await RawPairingExecutor(linkStore: model.linkStore).deleteReplacedAssets()
            model.deletionMessage = RawPairingViewModel.describe(outcome)
            model.isDeleting = false
            model.refreshPending()
        }
    }

    static func describe(_ outcome: RawDeletionOutcome) -> String? {
        switch outcome {
        case .nothingToDelete:
            return nil
        case .deleted(let count):
            if count == 0 { return "The replaced JPEGs were already gone from Photos." }
            return "Deleted \(count) replaced field JPEG\(count == 1 ? "" : "s") from Photos. They stay in Photos' Recently Deleted album for about 30 days."
        case .notDeleted(let count, let reason):
            return "The \(count) replaced field JPEG\(count == 1 ? " was" : "s were") kept (\(reason)). Nothing is lost, but Photos now shows both the old JPEG and the new RAW+JPEG item. Use \"Remove replaced JPEGs\" when you are ready; no duplicates are created."
        case .blocked(let reason):
            return reason
        }
    }

    // MARK: Folder bookmark

    private func rememberBookmark(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: SettingsKey.rawPairingFolderBookmark)
            rememberedFolderName = url.lastPathComponent
        }
    }

    private func rememberedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: SettingsKey.rawPairingFolderBookmark) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale {
            rememberBookmark(url)
        }
        return url
    }

    private func releaseScope() {
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
    }
}

// MARK: - Settings section (used in Settings and on the RAW catch-up screen)

struct RawPairingSettingsSection: View {
    @AppStorage(SettingsKey.rawPairingEnabled) private var enabled = false
    @AppStorage(SettingsKey.rawPairingImportUnmatched) private var importUnmatched = true
    @State private var showGuidance = false
    @State private var message: String?

    var body: some View {
        Section {
            Toggle("RAW pairing", isOn: Binding(
                get: { enabled },
                set: { newValue in
                    if newValue {
                        showGuidance = true
                    } else {
                        enabled = false
                        message = nil
                    }
                }
            ))
            .alert("Photos access for RAW pairing", isPresented: $showGuidance) {
                Button("Continue") {
                    Task { await enable() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("iOS will now ask about access to your photos. Choose \"Limit Access...\", select no photos and tap Done. iOS then lets this app see only the photos it added itself, and nothing else.")
            }
            Toggle("Also import RAWs that have no field JPEG", isOn: $importUnmatched)
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if enabled && !PhotoLibraryAccess.hasReadWriteAccess {
                Text("Photos access was removed in iOS Settings, so RAWs are stored in the app instead of being paired. Allow it again in Settings > Privacy & Security > Photos.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("RAW pairing")
        } footer: {
            Text("Off by default; everything else uses add-only access. When on, RAW catch-up replaces field JPEGs the app added with RAW+JPEG items. This needs Photos access: choose Limited Access with no photos selected, and the app can see only the photos it added. When off, matched RAWs are stored in the app's RAW Originals folder instead.")
        }
    }

    private func enable() async {
        let status = await PhotoLibraryAccess.requestReadWrite()
        switch status {
        case .limited:
            enabled = true
            message = "On, with Limited Access: the app can see only the photos it added."
        case .authorized:
            enabled = true
            message = "On, with Full Access. The app only looks up photos it added, but iOS lets it see your whole library. To restrict that: Settings > Privacy & Security > Photos > Multi-Camera Transfer > Limited Access, with no photos selected."
        default:
            enabled = false
            message = "Photos access was not allowed, so RAW pairing stays off. Everything else keeps working with add-only access. You can change this in Settings > Privacy & Security > Photos."
        }
    }
}

// MARK: - Screen

struct RawPairingView: View {
    @Bindable var model: RawPairingViewModel
    let cameras: [CameraBrowserViewModel]

    @AppStorage(SettingsKey.rawPairingEnabled) private var pairingEnabled = false
    @State private var showImporter = false

    private let listLimit = 300

    var body: some View {
        Form {
            Section {
                Text("Field JPEGs go to Photos straight away; when the RAW files turn up later (from a card reader, a folder or the camera), this replaces each untouched field JPEG with a RAW+JPEG item and keeps its favorite, hidden state, location and date. Edited JPEGs are never replaced: their RAWs are stored in the app instead.")
                    .font(.subheadline)
            }

            RawPairingSettingsSection()

            statusSection
            sourceSection

            if model.phase == .scanning {
                Section("Scanning \(model.sourceName ?? "")") {
                    HStack {
                        ProgressView()
                        Text(model.scannedCount > 0 ? "\(model.scannedCount) files looked at..." : "Looking for RAW files...")
                            .foregroundStyle(.secondary)
                    }
                    Button("Cancel", role: .cancel) { model.cancel() }
                }
            }

            if let message = model.message {
                Section {
                    Text(message).font(.footnote)
                }
            }

            if model.phase == .planned, let plan = model.plan {
                planSections(plan)
            }

            if model.phase == .running {
                runningSection
            }

            if model.phase == .finished, let result = model.result {
                resultSection(result)
            }

            Section("Limits") {
                Text("Edits, captions, keywords and album membership are not carried over (only favorite, hidden, location and date are). Photos in shared albums are not detected, and anything you already shared keeps pointing at the old JPEG. Untested on a real device so far.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("RAW catch-up")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.folder]) { result in
            model.folderPicked(result)
        }
        .onAppear { model.refreshPending() }
    }

    // MARK: Sections

    private var currentMode: RawPairingMode {
        _ = pairingEnabled  // re-evaluate when the setting changes
        return PhotoLibraryAccess.rawPairingMode()
    }

    private var statusSection: some View {
        Section("Status") {
            Label(currentMode == .pairInPhotos
                  ? "Matched RAWs are paired in Photos."
                  : "Matched RAWs are stored in the app (RAW Originals), Photos is not changed.",
                  systemImage: currentMode == .pairInPhotos ? "photo.stack" : "folder")
                .font(.subheadline)
            if model.pendingDeletionCount > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(model.pendingDeletionCount) replaced field JPEG\(model.pendingDeletionCount == 1 ? " is" : "s are") still in Photos next to the new RAW+JPEG item.")
                        .font(.footnote)
                    Button(role: .destructive) {
                        model.removeReplacedJPEGs()
                    } label: {
                        Label(model.isDeleting ? "Removing..." : "Remove replaced JPEGs", systemImage: "trash")
                    }
                    .disabled(model.isBusy || currentMode != .pairInPhotos)
                }
            }
            if let deletion = model.deletionMessage {
                Text(deletion).font(.footnote)
            }
        }
    }

    private var sourceSection: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                Label("Choose card or folder...", systemImage: "sdcard")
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
            ForEach(cameras, id: \.camera) { camera in
                Button {
                    model.scanCamera(camera)
                } label: {
                    Label(camera.isConnected ? "\(camera.camera.displayName) (connected)" : "\(camera.camera.displayName) (not connected)",
                          systemImage: "wifi")
                }
                .disabled(model.isBusy || !camera.isConnected)
            }
        } header: {
            Text("Source")
        } footer: {
            Text("Card or folder: pick the card (or its DCIM folder) in the Files picker; it is searched including subfolders. Camera: connect in the GR IV or OM-3 tab first. The Sony A7CR sends files by FTP, so use a card reader for its ARW files.")
        }
    }

    @ViewBuilder
    private func planSections(_ plan: RawPairingPlan) -> some View {
        Section {
            ForEach(RawPlanKind.allCases) { kind in
                let entries = plan.entries(of: kind)
                if !entries.isEmpty {
                    DisclosureGroup {
                        ForEach(entries.prefix(listLimit)) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.raw.filename).font(.footnote.monospaced())
                                Text(entry.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if entries.count > listLimit {
                            Text("and \(entries.count - listLimit) more").font(.caption).foregroundStyle(.secondary)
                        }
                    } label: {
                        LabeledContent(kind.title, value: "\(entries.count)")
                    }
                }
            }
        } header: {
            Text("Plan for \(plan.entries.count) RAW file\(plan.entries.count == 1 ? "" : "s") from \(model.sourceName ?? "the source")")
        } footer: {
            Text(planFooter(plan))
        }

        Section {
            Button {
                model.run()
            } label: {
                Label("Run", systemImage: "play.fill")
            }
            .disabled(plan.actionableCount == 0 || model.isBusy)
            Button("Start over", role: .cancel) { model.reset() }
        }
    }

    private func planFooter(_ plan: RawPairingPlan) -> String {
        var parts: [String] = []
        let swaps = plan.count(of: .swap)
        if swaps > 0 {
            parts.append("\(swaps) new RAW+JPEG item\(swaps == 1 ? "" : "s") will be created. Then iOS asks you once to delete the \(swaps) field JPEG\(swaps == 1 ? "" : "s") listed under \"To pair in Photos\"\(model.pendingDeletionCount > 0 ? ", plus \(model.pendingDeletionCount) replaced in an earlier run" : ""). Nothing else is deleted, and deleted items stay in Photos' Recently Deleted album for about 30 days.")
        }
        let new = plan.count(of: .importNew)
        if new > 0 {
            parts.append("\(new) RAW\(new == 1 ? "" : "s") without a field JPEG will be added to Photos as new items.")
        }
        let stored = plan.count(of: .storeInApp) + plan.count(of: .skipEdited)
        if stored > 0 {
            parts.append("\(stored) RAW\(stored == 1 ? "" : "s") will be copied to Files > Multi-Camera Transfer > RAW Originals.")
        }
        if plan.actionableCount == 0 {
            parts.append("Nothing to do.")
        }
        return parts.joined(separator: " ")
    }

    private var runningSection: some View {
        Section("Working") {
            if let progress = model.progress {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                Text("\(progress.done) of \(progress.total)\(progress.currentName.isEmpty ? "" : ": \(progress.currentName)")")
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
            Button("Cancel", role: .cancel) { model.cancel() }
            Text("Keep the app open until this finishes.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func resultSection(_ result: RawPairingRunResult) -> some View {
        Section {
            if result.cancelled {
                Text("Cancelled. Everything done so far is kept; nothing was deleted. Run again to continue.")
                    .font(.footnote)
            }
            resultRow("Paired in Photos", result.paired)
            resultRow("Added as new items", result.importedNew)
            resultRow("Stored in RAW Originals", result.storedInApp)
            resultRow("Edited, kept as is (RAW stored)", result.skippedEdited)
            resultRow("No longer in Photos", result.markedMissing)
            resultRow("Failed", result.failures)
            if let deletion = model.deletionMessage {
                Text(deletion).font(.footnote)
            }
            Button("Done") { model.reset() }
        } header: {
            Text("Result")
        }
    }

    @ViewBuilder
    private func resultRow(_ title: String, _ names: [String]) -> some View {
        if !names.isEmpty {
            DisclosureGroup {
                ForEach(Array(names.prefix(listLimit).enumerated()), id: \.offset) { _, name in
                    Text(name).font(.caption.monospaced())
                }
                if names.count > listLimit {
                    Text("and \(names.count - listLimit) more").font(.caption).foregroundStyle(.secondary)
                }
            } label: {
                LabeledContent(title, value: "\(names.count)")
            }
        }
    }
}
