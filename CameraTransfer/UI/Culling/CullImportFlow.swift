import SwiftUI
import UIKit
import Observation
import UniformTypeIdentifiers

// "Cull and import" from a card or folder, behind one entry view:
// - Cull before import: scan, review bursts, then "Import N keepers" (JPEG + RAW together) through the
//   app's importer (`ImportEngine`: its album choice, its ledger, plus the "already in Photos" index).
// - Cull during import: the import starts at once; the review reads the files straight from the card
//   (analysis uses the JPEG or the RAW's embedded preview), so it does not wait for the import. Before
//   each photo is copied the importer asks culling: a photo already marked reject is left out. A photo
//   rejected after it was imported goes into the "Cull – Rejects" album (with album access); nothing is
//   ever deleted automatically.

/// One import run of culled shots, through `CullImportQueue` and the real `ImportEngine`.
@MainActor
@Observable
final class CullImportRun {
    let mode: CullImportMode
    private(set) var progress = CullImportProgress()
    private(set) var alreadyInPhotos = 0
    private(set) var isRunning = false
    /// About rejects that were imported before they were rejected.
    private(set) var lateRejectNote: String?
    /// About hearted shots: made Favorites in Photos after the import, or why not.
    private(set) var favoritesNote: String?

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let title: String
    @ObservationIgnored private let items: [CullItem]
    @ObservationIgnored private weak var session: CullSessionModel?
    @ObservationIgnored private var feed: CullDecisionsFeed?
    @ObservationIgnored private var lateRejects = CullLateRejectSync()
    @ObservationIgnored let cancelFlag = CullCancelFlag()

    init(mode: CullImportMode, root: URL, title: String, items: [CullItem], session: CullSessionModel) {
        self.mode = mode
        self.root = root
        self.title = title
        self.items = items
        self.session = session
    }

    func stop() {
        cancelFlag.set(true)
    }

    @discardableResult
    func start(isCancelled extra: @escaping () -> Bool = { false },
               onProgress: @escaping (CullImportProgress) -> Void = { _ in }) async -> CullImportProgress {
        guard !isRunning else { return progress }
        isRunning = true
        defer { isRunning = false }
        let all = CullImportPlanner.units(for: items)
        let checker = CullImportDuplicates.checker(includeLibraryIndex: PhotoAccess.hasFullLibrary())
        let split = CullImportDuplicates.split(all, checker: checker)
        alreadyInPhotos = split.already.count
        let units = split.new
        let source = CullFilesImportSource(root: root, title: title, units: units, urls: CullImportPlanner.urls(for: items))
        let importer = CullEngineImporter(source: source)
        let mode = self.mode
        let currentSession = self.session
        let feed = CullDecisionsFeed(mode: mode, items: items) { [weak currentSession] id in
            let session = currentSession
            guard let session else { return nil }
            // During import, photos of cameras the user has since excluded are left out too.
            if mode == .allButRejects && !session.isInScope(id) { return .reject }
            return session.decision(id)
        }
        self.feed = feed
        let flag = cancelFlag
        let work = BackgroundWork(kind: .importing)
        work.onPause = { flag.set(true) }
        work.begin(title: "Importing from \(title)", subtitle: "\(units.count) photos")
        session?.appendLog("Import (\(mode == .keepersOnly ? "keepers" : "during culling")): \(units.count) photos, \(split.already.count) already imported or in Photos")
        let queue = CullImportQueue(units: units, importer: importer, feed: feed)
        var handled = 0
        let result = await queue.run(isCancelled: { flag.isSet || extra() },
                                     progress: { [weak self] state in
                                         self?.progress = state
                                         onProgress(state)
                                         work.report(done: state.done, of: max(1, state.total), verb: "Imported",
                                                     subtitle: state.currentName.isEmpty ? nil : state.currentName)
                                     },
                                     afterUnit: { [weak self] in
                                         handled += 1
                                         if mode == .allButRejects && handled % 10 == 0 { await self?.syncLateRejects() }
                                     })
        if mode == .allButRejects { await syncLateRejects() }
        favoritesNote = await session?.favoriteImportedShots(feed.importedAssets)
        work.finish(result.cancelled ? .cancelled : (result.failed.isEmpty ? .success : .failure))
        session?.appendLog("Import: \(result.line)" + (result.cancelled ? " (stopped)" : ""))
        for failure in result.failed.prefix(50) { session?.appendLog("  \(failure)") }
        return result
    }

    /// Puts imported shots that are now rejected into "Cull – Rejects" (and takes out ones un-rejected).
    func syncLateRejects() async {
        guard let feed else { return }
        let rejected = feed.rejectedAfterImport()
        guard CullAlbumReadiness.current == .ready else {
            lateRejectNote = rejected.isEmpty ? nil
                : "\(rejected.count) photos you rejected were already imported. They stay in Photos; with album access they would go to \"\(CullPhotosLibrary.rejectsAlbumTitle)\"."
            return
        }
        let plan = lateRejects.plan(rejected: rejected)
        guard !plan.add.isEmpty || !plan.remove.isEmpty else { return }
        do {
            try await CullPhotosActions.addToAlbum(titled: CullPhotosLibrary.rejectsAlbumTitle, identifiers: plan.add)
            try await CullPhotosActions.removeFromAlbum(titled: CullPhotosLibrary.rejectsAlbumTitle, identifiers: plan.remove)
            lateRejects.applied(add: plan.add, remove: plan.remove)
            let count = lateRejects.inAlbum.count
            lateRejectNote = count == 0 ? nil
                : "\(count) photos you rejected after they were imported are in the album \"\(CullPhotosLibrary.rejectsAlbumTitle)\". Nothing was deleted."
        } catch {
            lateRejectNote = "Could not update \"\(CullPhotosLibrary.rejectsAlbumTitle)\": \(error.localizedDescription)"
        }
    }
}

/// The state of one "Cull and import" flow.
@MainActor
@Observable
final class CullImportFlowModel {
    let session = CullSessionModel()
    var mode: CullImportMode = .keepersOnly
    private(set) var folder: URL?
    private(set) var run: CullImportRun?
    private(set) var result: CullImportProgress?
    var message: String?

    @ObservationIgnored private var waitTask: Task<Void, Never>?

    var hasSource: Bool { folder != nil && session.hasSession }

    /// Keepers of the chosen cameras.
    var keepers: [CullItem] {
        CullActionPlanner.keepers(session.scopedItems, decisions: session.decisions)
    }

    var isImporting: Bool { run?.isRunning == true }

    func open(folder url: URL, mode: CullImportMode) {
        close()
        folder = url
        self.mode = mode
        result = nil
        session.start(FileCullSource(folder: url))
        if mode == .allButRejects {
            waitTask = Task { [weak self] in await self?.startWhenScanned() }
        }
    }

    /// Cull during import: starts once the card is scanned and the cameras are chosen.
    private func startWhenScanned() async {
        while !Task.isCancelled {
            let phase = session.phase
            if session.hasSession && phase != .loading && phase != .choosingCameras && phase != .idle { break }
            if !session.hasSession { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard !Task.isCancelled else { return }
        await startImport(items: session.scopedItems)
    }

    /// Cull before import: import the keepers now.
    func importKeepers() {
        let list = keepers
        guard !list.isEmpty, !isImporting else { return }
        Task { await startImport(items: list) }
    }

    private func startImport(items: [CullItem]) async {
        guard let folder, let source = session.source as? FileCullSource, !items.isEmpty else {
            if items.isEmpty { message = "There is nothing to import." }
            return
        }
        let run = CullImportRun(mode: mode, root: source.root, title: folder.lastPathComponent, items: items, session: session)
        self.run = run
        result = await run.start()
    }

    func stopImport() {
        run?.stop()
    }

    func close() {
        waitTask?.cancel()
        waitTask = nil
        run?.stop()
        session.close()
        folder = nil
        run = nil
        result = nil
    }
}

// MARK: - Entry

/// "Cull and import": one entry for both flows. Self-contained (it has its own navigation stack):
/// present it full screen from any screen (the Import screen, the Cull tab) with
/// `.fullScreenCover(isPresented: $show) { CullImportEntryView(initialFolder: url, onClose: { show = false }) }`.
struct CullImportEntryView: View {
    var initialFolder: URL?
    var onClose: (() -> Void)?

    @State private var flow = CullImportFlowModel()
    @State private var picking = false
    @State private var chosenMode: CullImportMode = .keepersOnly
    @State private var remembered: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if flow.hasSource {
                CullImportFlowView(flow: flow, onClose: close)
            } else {
                chooser
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                CullFolderBookmark.remember(url)
                flow.open(folder: url, mode: chosenMode)
            case .failure(let error):
                flow.message = error.localizedDescription
            }
        }
        .onAppear {
            remembered = CullFolderBookmark.resolve()
        }
    }

    private func close() {
        flow.close()
        if let onClose { onClose() } else { dismiss() }
    }

    private var chooser: some View {
        List {
            Section {
                modeCard(.keepersOnly,
                         title: "Cull before import",
                         detail: "Scan the card, review its bursts, then import only the keepers. RAW and JPEG stay together.",
                         symbol: "checkmark.rectangle.stack")
                modeCard(.allButRejects,
                         title: "Cull during import",
                         detail: "The import starts now. Review while it runs: photos you reject before they are copied are left out. Photos rejected later go to the \"\(CullPhotosLibrary.rejectsAlbumTitle)\" album; nothing is deleted.",
                         symbol: "arrow.down.circle.dotted")
            } header: {
                Text("How")
            }
            Section {
                if let folder = initialFolder ?? remembered {
                    Button {
                        flow.open(folder: folder, mode: chosenMode)
                    } label: {
                        Label("Use \(folder.lastPathComponent)", systemImage: "sdcard")
                            .frame(minHeight: 44)
                    }
                }
                Button {
                    picking = true
                } label: {
                    Label("Choose card or folder...", systemImage: "folder")
                        .frame(minHeight: 44)
                }
            } header: {
                Text("From")
            } footer: {
                Text("Photos go to Apple Photos through the app's importer, with your import album, and photos imported before are skipped. Nothing is deleted from the card.")
            }
            if let message = flow.message ?? flow.session.message {
                Section { Text(message).font(.footnote) }
            }
        }
        .navigationTitle("Cull and import")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", action: close)
            }
        }
    }

    private func modeCard(_ mode: CullImportMode, title: String, detail: String, symbol: String) -> some View {
        Button {
            chosenMode = mode
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.title2)
                    .frame(width: 32)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: chosenMode == mode ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(chosenMode == mode ? Color.accentColor : .secondary)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosenMode == mode ? .isSelected : [])
    }
}

// MARK: - Flow

/// Review plus import status. One column on narrow screens (iPhone portrait), two panes (burst list and
/// review) when there is room, decided by the available width.
struct CullImportFlowView: View {
    let flow: CullImportFlowModel
    let onClose: () -> Void
    @State private var confirmClose = false

    private var session: CullSessionModel { flow.session }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 700
            VStack(spacing: 0) {
                statusCard
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: .secondarySystemBackground))
                if session.phase == .choosingCameras {
                    ScrollView {
                        CullCameraChooserCard(model: session).padding()
                    }
                } else if wide {
                    HStack(spacing: 0) {
                        CullCompactBurstList(model: session) { session.selectedBurstID = $0 }
                            .frame(width: min(380, geometry.size.width * 0.36))
                        Divider()
                        review
                    }
                } else {
                    review
                }
            }
        }
        .navigationTitle(session.sourceTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    if flow.isImporting { confirmClose = true } else { onClose() }
                }
            }
        }
        .confirmationDialog("Stop the import and close?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Stop and close", role: .destructive) { onClose() }
        } message: {
            Text("Photos imported so far stay in Photos. Your decisions are saved.")
        }
    }

    private var review: some View {
        CullQuickReviewView(model: session,
                            finishTitle: finishTitle,
                            finishAction: finishTitle == nil ? nil : { flow.importKeepers() })
    }

    private var finishTitle: String? {
        guard flow.mode == .keepersOnly, flow.run == nil, !flow.keepers.isEmpty else { return nil }
        return "Import \(flow.keepers.count) keepers"
    }

    @ViewBuilder
    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch session.phase {
            case .loading:
                HStack {
                    ProgressView()
                    Text("Reading \(session.sourceTitle)... \(session.loadedCount) files").font(.footnote)
                }
            case .choosingCameras:
                Text(flow.mode == .allButRejects ? "Choose the cameras; the import starts after that." : "Choose the cameras to cull.")
                    .font(.footnote)
            default:
                importStatus
            }
            if let message = flow.message ?? session.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var importStatus: some View {
        if let run = flow.run {
            let progress = run.progress
            ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
            HStack {
                Text(run.isRunning ? "Importing \(progress.done) of \(progress.total)" : (progress.cancelled ? "Import stopped" : "Import finished"))
                    .font(.footnote.weight(.semibold))
                Spacer()
                if run.isRunning {
                    Button("Stop") { flow.stopImport() }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            Text(progress.line + (run.alreadyInPhotos > 0 ? " · \(run.alreadyInPhotos) already imported or in Photos" : ""))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let note = run.lateRejectNote {
                Text(note).font(.caption).foregroundStyle(.orange)
            }
            if let note = run.favoritesNote {
                Label(note, systemImage: "heart.fill").font(.caption).foregroundStyle(.pink)
            }
            if !run.isRunning && run.mode == .allButRejects {
                Button("Update the Rejects album") { Task { await run.syncLateRejects() } }
                    .font(.caption)
            }
        } else {
            HStack(spacing: 10) {
                if session.phase == .analysing {
                    ProgressView(value: Double(session.progressDone), total: Double(max(1, session.progressTotal)))
                        .frame(maxWidth: 120)
                    Text("Analysed \(session.progressDone) of \(session.progressTotal)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("\(session.visibleTotals.keep) keepers").font(.footnote)
                }
                Spacer()
                if flow.mode == .keepersOnly {
                    Button {
                        flow.importKeepers()
                    } label: {
                        Text("Import \(flow.keepers.count) keepers").font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(flow.keepers.isEmpty)
                }
            }
        }
    }
}
