import SwiftUI
import UIKit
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
    /// RAW+JPEG copies to remove because the field JPEG was kept (caption/keywords/rating not carried over).
    var pendingRollbackCount = 0
    var isDeleting = false
    var rememberedFolderName: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var scopedURL: URL?
    @ObservationIgnored private var provider: RawFileProvider?
    @ObservationIgnored private var cancelRequested = false
    @ObservationIgnored private let linkStore: PhotoLinkStore

    /// The first read of the counts and the remembered folder (tests wait for it).
    @ObservationIgnored private(set) var startLoad: Task<Void, Never>?
    @ObservationIgnored private var pendingReads = 0

    init(linkStore: PhotoLinkStore = .shared) {
        self.linkStore = linkStore
        // Not read here: this model is made with the app's first screen, also on a launch in the background, and
        // reading every Photos link and resolving a folder bookmark (a card that is not there can take seconds)
        // held that screen. Read off the main thread instead; the RAW screens read the counts again on appear.
        startLoad = Task { [weak self] in await self?.loadAtStart() }
    }

    private func loadAtStart() async {
        let store = linkStore
        let reads = pendingReads
        let bookmark = UserDefaults.standard.data(forKey: SettingsKey.rawPairingFolderBookmark)
        let (pending, folder) = await Task.detached(priority: .utility) { () -> ([PhotoLink], URL?) in
            var stale = false
            let url = bookmark.flatMap { try? URL(resolvingBookmarkData: $0, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) }
            return (store.linksWithPendingDeletion(), url)
        }.value
        // A read made meanwhile on the main thread is newer: it stays.
        if reads == pendingReads { applyPending(pending) }
        if rememberedFolderName == nil { rememberedFolderName = folder?.lastPathComponent }
    }

    var isBusy: Bool {
        phase == .scanning || phase == .running || isDeleting
    }

    func refreshPending() {
        pendingReads += 1
        applyPending(linkStore.linksWithPendingDeletion())
    }

    private func applyPending(_ pending: [PhotoLink]) {
        pendingDeletionCount = pending.reduce(0) { $0 + $1.replacedIdentifiers.count }
        pendingRollbackCount = pending.reduce(0) { $0 + $1.rollbackIdentifiers.count }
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
        let mode = PhotoAccess.rawPairingMode()
        let stems = Set(raws.map(\.stem))
        let relevant = linkStore.allLinks().filter { stems.contains($0.stem) }
        let status = mode == .pairInPhotos ? RawPairingExecutor.assetStatus(for: relevant) : [:]
        let options = RawPairingOptions(mode: mode,
                                        importUnmatched: UserDefaults.standard.bool(forKey: SettingsKey.rawPairingImportUnmatched),
                                        requireMetadata: UserDefaults.standard.bool(forKey: SettingsKey.rawPairingRequireMetadata),
                                        useRAWAsOriginal: UserDefaults.standard.bool(forKey: SettingsKey.rawPairingUseRAWAsOriginal))
        let newPlan = RawPairingPlanner.plan(raws: raws, links: relevant, status: status, options: options)
        // Remember deleted shots right away, so later scans skip them even if this plan is never run.
        RawPairingExecutor(linkStore: linkStore).recordDeletedByUser(newPlan)
        plan = newPlan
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
            return "Deleted \(count) item\(count == 1 ? "" : "s") the app had added (replaced field JPEGs, or RAW+JPEG copies that were not kept). They stay in Photos' Recently Deleted album for about 30 days."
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
    @AppStorage(SettingsKey.rawPairingRequireMetadata) private var requireMetadata = true
    @AppStorage(SettingsKey.rawPairingUseRAWAsOriginal) private var useRAWAsOriginal = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var showGuidance = false
    @State private var message: String?
    /// Re-read when the app returns to the foreground (the user may have changed access in Settings).
    @State private var status = PhotoAccess.readWriteStatus()

    private var canRead: Bool { status == .authorized || status == .limited }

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
                    Text("iOS will now ask about access to your photos. Either works: \"Limit Access…\" with no photos selected lets this app see only the photos it added itself; Full Access also enables albums and \"already in Photos\" detection (Settings › Photos Access & Saving). Everything stays on this device.")
                }
            PhotoSafetyLink()
            Toggle("Also import RAWs that have no field JPEG", isOn: $importUnmatched)
            if #available(iOS 27, *) {
                // Only pairing in Photos uses these two: greyed while RAW pairing is off.
                Group {
                    Toggle("Don't replace a photo if its caption, keywords or rating can't be carried over", isOn: $requireMetadata)
                    Toggle("Use RAW as the original", isOn: $useRAWAsOriginal)
                }
                .disabled(!enabled)
            }
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if enabled && !canRead {
                Text("Photos access was removed in iOS Settings, so RAWs are stored in the app instead of being paired. Allow Limited or Full Access again in Settings › Privacy & Security › Photos.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("RAW pairing").sectionLabel()
        } footer: {
            Text("Off by default. When on, RAW catch-up replaces field JPEGs the app added with RAW+JPEG items. This needs read access to Photos: Limited Access (with no photos selected the app sees only the photos it added) or Full Access. When off, matched RAWs are stored in the app's RAW Originals folder instead. On iOS 27 and later the caption, keywords and star rating are carried over too; edits, album placement and shared-album state are not. Use RAW as the original: Photos then shows and edits the RAW instead of the JPEG.")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                status = PhotoAccess.readWriteStatus()
            }
        }
        .onAppear {
            status = PhotoAccess.readWriteStatus()
        }
    }

    private func enable() async {
        let result = await PhotoAccess.requestReadWrite()
        status = result
        switch result {
        case .limited:
            enabled = true
            message = "On, with Limited Access: the app can see only the photos it added."
        case .authorized:
            enabled = true
            message = "On, with Full Access."
        default:
            enabled = false
            message = "Photos access was not allowed, so RAW pairing stays off. Everything else keeps working with add-only access. You can change this in Settings › Privacy & Security › Photos."
        }
    }
}

// MARK: - Screen

struct RawPairingView: View {
    @Bindable var model: RawPairingViewModel
    let cameras: [CameraBrowserViewModel]

    @AppStorage(SettingsKey.rawPairingEnabled) private var pairingEnabled = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var showImporter = false
    /// Bumped when the app returns to the foreground so Photos access is re-checked.
    @State private var accessCheck = 0

    private let listLimit = 300

    var body: some View {
        Form {
            Section {
                Text("Field JPEGs go to Photos straight away; when the RAW files turn up later (from a card reader, a folder or the camera), this replaces each untouched field JPEG with a RAW+JPEG item and keeps its favorite, hidden state, location and date\(RawPairingTexts.extrasClause). Edited JPEGs are never replaced: their RAWs are stored in the app instead.")
                    .font(.subheadline)
            }

            RawPairingSettingsSection()

            statusSection
            sourceSection

            if model.phase == .scanning {
                Section(header: Text("Scanning \(model.sourceName ?? "")").sectionLabel()) {
                    HStack {
                        ProgressView()
                        Text(model.scannedCount > 0 ? "\(CountText.of(model.scannedCount, "file")) checked\u{2026}" : "Looking for RAW files\u{2026}")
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

            Section(header: Text("Limits").sectionLabel()) {
                Text(RawPairingTexts.limits)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("RAW Catch-Up")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.folder]) { result in
            model.folderPicked(result)
        }
        .onAppear { model.refreshPending() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                accessCheck += 1
                model.refreshPending()
            }
        }
    }

    // MARK: Sections

    private var currentMode: RawPairingMode {
        _ = pairingEnabled  // re-evaluate when the setting changes
        _ = accessCheck
        return PhotoAccess.rawPairingMode()
    }

    private var statusSection: some View {
        Section(header: Text("Status").sectionLabel()) {
            Label(currentMode == .pairInPhotos
                  ? "Matched RAWs are paired in Photos."
                  : "Matched RAWs are stored in the app (RAW Originals), Photos is not changed.",
                  systemImage: currentMode == .pairInPhotos ? "photo.stack" : "folder")
                .font(.subheadline)
            if model.pendingDeletionCount + model.pendingRollbackCount > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text(RawPairingTexts.pending(replaced: model.pendingDeletionCount, rollbacks: model.pendingRollbackCount))
                        .font(.footnote)
                    Button(role: .destructive) {
                        model.removeReplacedJPEGs()
                    } label: {
                        Label(model.isDeleting ? "Deleting\u{2026}" : "Delete Replaced JPEGs\u{2026}", systemImage: "trash")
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
                Label("Choose a Card or Folder\u{2026}", systemImage: "sdcard")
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
            Text("Source").sectionLabel()
        } footer: {
            Text("Card or folder: pick the card (or its DCIM folder) in the Files picker; it is searched including subfolders. Camera: connect to the OM-3, OM-5, GR IV or DJI Osmo Action 6 (experimental Wi-Fi) from the Cameras tab first. The Sony A7CR sends files by FTP, so use a card reader for its ARW files.")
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
            Text("Plan for \(plan.entries.count) RAW file\(plan.entries.count == 1 ? "" : "s") from \(model.sourceName ?? "the source")").sectionLabel()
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
        if plan.options.mode == .pairInPhotos,
           let note = RawPairingTexts.runNote(swaps: swaps, earlierReplaced: model.pendingDeletionCount,
                                              earlierRollbacks: model.pendingRollbackCount) {
            parts.append(note)
        }
        if swaps > 0 {
            if #available(iOS 27, *) {
                parts.append(plan.options.requireMetadata
                             ? "Captions, keywords and ratings are carried over. If one can't be, that field JPEG is kept, its RAW goes to RAW Originals, and the new copy is removed in the same iOS confirmation."
                             : "Captions, keywords and ratings are carried over; if one can't be, the field JPEG is still replaced and the result lists what was lost.")
            }
        }
        let deleted = plan.count(of: .deletedByUser)
        if deleted > 0 {
            parts.append("\(deleted) RAW\(deleted == 1 ? "" : "s") will be left out because you deleted the field JPEG from Photos.")
        }
        let new = plan.count(of: .importNew)
        if new > 0 {
            parts.append("\(new) RAW\(new == 1 ? "" : "s") without a field JPEG will be added to Photos as new items.")
        }
        let stored = plan.count(of: .storeInApp) + plan.count(of: .skipEdited)
        if stored > 0 {
            parts.append("\(stored) RAW\(stored == 1 ? "" : "s") will be copied to \(AppIdentity.filesPath("RAW Originals")).")
        }
        if plan.actionableCount == 0 {
            parts.append("Nothing to do.")
        }
        return parts.joined(separator: " ")
    }

    private var runningSection: some View {
        Section(header: Text("Working").sectionLabel()) {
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
            resultRow("Skipped: you deleted the JPEG", result.skippedDeleted)
            resultRow("Kept: caption, keywords or rating couldn't be carried over", result.keptForMetadata)
            ForEach(MetadataCarryOver.summaryLines(result.extrasNotCopied), id: \.self) { line in
                Text(line.prefix(1).uppercased() + line.dropFirst())
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            resultRow("Failed", result.failures)
            if let deletion = model.deletionMessage {
                Text(deletion).font(.footnote)
            }
            Button("Done") { model.reset() }
        } header: {
            Text("Result").sectionLabel()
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

/// Texts that depend on the iOS version (iOS 27 carries captions, keywords and ratings over).
enum RawPairingTexts {
    static var carriesExtras: Bool {
        if #available(iOS 27, *) { return true }
        return false
    }

    static var extrasClause: String {
        carriesExtras ? ", and its caption, keywords and star rating" : ""
    }

    static var limits: String {
        let carried = carriesExtras
            ? "Favorite, hidden, location, date, caption, keywords and star rating are carried over. Edits, album placement and shared-album state are not."
            : "Only favorite, hidden, location and date are carried over (captions, keywords and ratings need iOS 27). Edits, album placement and shared-album state are not."
        return carried + " Photos in shared albums are not detected, and anything you already shared keeps pointing at the old JPEG. This is experimental: after the first run, check a few of the photos in Photos."
    }

    /// What Run deletes from Photos (iOS asks once for all of it, also for what is left from an earlier
    /// run), or nil when it deletes nothing.
    static func runNote(swaps: Int, earlierReplaced: Int, earlierRollbacks: Int) -> String? {
        var deletes: [String] = []
        if swaps > 0 {
            deletes.append("the \(swaps) field JPEG\(swaps == 1 ? "" : "s") listed under \"To pair in Photos\"")
        }
        if earlierReplaced > 0 {
            deletes.append("\(earlierReplaced) field JPEG\(earlierReplaced == 1 ? "" : "s") replaced in an earlier run")
        }
        if earlierRollbacks > 0 {
            deletes.append("\(earlierRollbacks) RAW+JPEG cop\(earlierRollbacks == 1 ? "y" : "ies") the app made when a field JPEG was kept")
        }
        guard !deletes.isEmpty else { return nil }
        let list = deletes.count == 1 ? deletes[0]
            : deletes.dropLast().joined(separator: ", ") + " and " + deletes[deletes.count - 1]
        let created = swaps > 0 ? "\(swaps) new RAW+JPEG item\(swaps == 1 ? "" : "s") will be created. Then iOS" : "iOS"
        return "\(created) asks you once to delete \(list). Nothing else is deleted, and deleted items stay in Photos' Recently Deleted album for about 30 days."
    }

    static func pending(replaced: Int, rollbacks: Int) -> String {
        var parts: [String] = []
        if replaced > 0 {
            parts.append("\(replaced) replaced field JPEG\(replaced == 1 ? " is" : "s are") still in Photos next to the new RAW+JPEG item.")
        }
        if rollbacks > 0 {
            parts.append("\(rollbacks) RAW+JPEG cop\(rollbacks == 1 ? "y is" : "ies are") waiting to be removed because the field JPEG was kept.")
        }
        return parts.joined(separator: " ")
    }
}
