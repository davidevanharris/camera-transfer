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
    /// Copies an earlier culling import left (never confirmed in Photos), moved to Files when this run began.
    private(set) var recoveredNote: String?

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let title: String
    @ObservationIgnored private let items: [CullItem]
    @ObservationIgnored private weak var session: CullSessionModel?
    @ObservationIgnored private var feed: CullDecisionsFeed?
    @ObservationIgnored private var lateRejects = CullLateRejectSync()
    @ObservationIgnored let cancelFlag = CullCancelFlag()

    /// Cull during import: photos of cameras the person excludes while the import runs are left out.
    @ObservationIgnored private let respectsScope: Bool

    init(mode: CullImportMode, root: URL, title: String, items: [CullItem], session: CullSessionModel, respectsScope: Bool = true) {
        self.mode = mode
        self.root = root
        self.title = title
        self.items = items
        self.session = session
        self.respectsScope = respectsScope
    }

    func stop() {
        cancelFlag.set(true)
    }

    @discardableResult
    func start(isCancelled extra: @escaping () -> Bool = { false },
               onProgress: @escaping (CullImportProgress) -> Void = { _ in }) async -> CullImportProgress {
        guard !isRunning else { return progress }
        isRunning = true
        KeepAwake.begin(.cullImport)
        defer {
            isRunning = false
            KeepAwake.end(.cullImport)
        }
        let all = CullImportPlanner.units(for: items)
        // Photos taken in by another device (iCloud Photos) are found by name and time too, with one
        // bounded read; without Full library access nothing is read and this is as before.
        let fullLibrary = PhotoAccess.hasFullLibrary()
        let cardLibrary = fullLibrary ? await CullImportDuplicates.libraryRecords(for: all) : []
        let checker = CullImportDuplicates.checker(includeLibraryIndex: fullLibrary, cardLibrary: cardLibrary)
        let split = CullImportDuplicates.split(all, checker: checker)
        alreadyInPhotos = split.already.count
        let units = split.new
        let source = CullFilesImportSource(root: root, title: title, units: units, urls: CullImportPlanner.urls(for: items))
        let importer = CullEngineImporter(source: source)
        let mode = self.mode
        let currentSession = self.session
        let respectsScope = self.respectsScope
        let feed = CullDecisionsFeed(mode: mode, items: items) { [weak currentSession] id in
            let session = currentSession
            guard let session else { return nil }
            // During import, photos of cameras the user has since excluded are left out too.
            if mode == .allButRejects && respectsScope && !session.isInScope(id) { return .reject }
            return session.decision(id)
        }
        self.feed = feed
        let flag = cancelFlag
        let work = BackgroundWork(kind: .importing)
        // iOS ended the background time: paused (it goes on later), never "stopped" or "done".
        var pausedByIOS = false
        work.onPause = {
            pausedByIOS = true
            flag.set(true)
        }
        work.begin(title: "Importing from \(title)", subtitle: CountText.of(units.count, "photo"))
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
        recoveredNote = importer.recoveredNote
        if let recoveredNote { session?.appendLog(recoveredNote) }
        favoritesNote = await session?.favoriteImportedShots(feed.importedAssets)
        // Star ratings given in Cull go to the new Photos items too (iOS 27, full access; else kept in the app).
        if let ratingsNote = await session?.rateImportedShots(feed.importedAssets) {
            favoritesNote = [favoritesNote, ratingsNote].compactMap { $0 }.joined(separator: " ")
        }
        work.finish(result.cancelled ? (pausedByIOS ? .paused : .cancelled) : (result.failed.isEmpty ? .success : .failure))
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
                : (rejected.count == 1 ? "1 photo you rejected was already imported. It stays in Photos; with album access it would go to" : "\(rejected.count.formatted()) photos you rejected were already imported. They stay in Photos; with album access they would go to") + " \"\(CullPhotosLibrary.rejectsAlbumTitle)\"."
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
                : (count == 1 ? "1 photo you rejected after it was imported is in the album" : "\(count.formatted()) photos you rejected after they were imported are in the album") + " \"\(CullPhotosLibrary.rejectsAlbumTitle)\". Nothing was deleted."
        } catch {
            lateRejectNote = PlainError.line("Couldn't update the album \"\(CullPhotosLibrary.rejectsAlbumTitle)\". Nothing was deleted, and the photos are unchanged.",
                                             detail: error.localizedDescription)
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
    /// Cull before import: the plan sheet (what is imported, what stays on the card).
    var showPlan = false
    var choice: CullImportChoice = .allButRejects
    /// On by default: photos are left out only when the person says so.
    var includeOtherCameras = true
    /// After an import: what was imported and what stays on the card.
    private(set) var report: CullImportReport?

    @ObservationIgnored private var waitTask: Task<Void, Never>?

    var hasSource: Bool { folder != nil && session.hasSession }

    /// Keepers of the chosen cameras.
    var keepers: [CullItem] {
        CullActionPlanner.keepers(session.scopedItems, decisions: session.decisions)
    }

    var plan: CullImportPlan { session.importPlan() }

    /// How many photos the plan sheet's current choice imports.
    var plannedCount: Int { plan.toImport(choice, includeOtherCameras: includeOtherCameras).count }

    var isImporting: Bool { run?.isRunning == true }

    func open(folder url: URL, mode: CullImportMode) {
        close()
        folder = url
        self.mode = mode
        result = nil
        report = nil
        choice = .allButRejects
        includeOtherCameras = true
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
        // Every photo on the card is imported except rejects; cameras left out of culling are imported
        // without culling (never left behind silently).
        await startImport(items: session.items, respectsScope: false)
    }

    /// Cull before import: import what the plan sheet says (by default everything except rejects).
    func importPlanned() {
        guard !isImporting else { return }
        showPlan = false
        let plan = self.plan
        let ids = plan.toImport(choice, includeOtherCameras: includeOtherCameras)
        let list = ids.compactMap { session.item($0) }
        let choice = self.choice
        let include = includeOtherCameras
        Task { [self] in
            await startImport(items: list, respectsScope: false)
            var left = plan.leftOnCard(choice, includeOtherCameras: include)
            left.rejected += result?.skippedByCull ?? 0
            finishReport(left: left)
        }
    }

    private func startImport(items: [CullItem], respectsScope: Bool) async {
        guard let folder, let source = session.source as? FileCullSource, !items.isEmpty else {
            if items.isEmpty { message = "There is nothing to import." }
            return
        }
        // Mode .allButRejects: the list is already the plan; a photo rejected while it waits is still left out.
        let run = CullImportRun(mode: .allButRejects, root: source.root, title: folder.lastPathComponent,
                                items: items, session: session, respectsScope: respectsScope)
        self.run = run
        report = nil
        let started = Set(items.map(\.id))
        result = await run.start()
        if mode == .allButRejects {
            // Cull during import: cameras left out were never imported; rejected ones were skipped.
            var left = CullNotImported()
            left.otherCameras = session.items.filter { !started.contains($0.id) }.count
            left.rejected = result?.skippedByCull ?? 0
            finishReport(left: left)
        }
    }

    private func finishReport(left planned: CullNotImported) {
        guard let result, let run else { return }
        var left = planned
        left.failed = result.failed.count
        left.skippedForSpace = result.skippedForSpace
        if result.cancelled { left.notReached = max(0, result.total - result.done) }
        let words = CullImportWording.afterImport(imported: result.imported,
                                                 alreadyInPhotos: run.alreadyInPhotos + result.alreadyImported,
                                                 left: left, cancelled: result.cancelled)
        report = words
        session.appendLog("Import report: \(words.headline) \(words.detail) \(words.cardNote)")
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
        report = nil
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
                flow.message = PlainError.line("Couldn't open that folder. Nothing was changed. Choose the card or folder again in Files.",
                                               detail: error.localizedDescription)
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
                         detail: "Review the card's bursts first, then import. Before importing you see what will be imported and what stays on the card.",
                         symbol: "checkmark.rectangle.stack")
                modeCard(.allButRejects,
                         title: "Cull during import",
                         detail: "The import starts now. Review while it runs: photos you reject before they are copied aren't imported. Photos you reject later go into the album \u{201C}\(CullPhotosLibrary.rejectsAlbumTitle)\u{201D}. Photos from cameras you leave out are imported without culling.",
                         symbol: "arrow.down.circle.dotted")
            } header: {
                Text("How").sectionLabel()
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
                    Label("Choose a Card or Folder…", systemImage: "folder")
                        .frame(minHeight: 44)
                }
            } header: {
                Text("From").sectionLabel()
            } footer: {
                Text("Photos go to Apple Photos, into your import album if you use one. Photos imported before are skipped. Nothing is deleted from the card.")
            }
            if let message = flow.message ?? flow.session.message {
                Section { Text(message).font(.footnote) }
            }
        }
        .navigationTitle("Cull and Import")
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
    @Bindable var flow: CullImportFlowModel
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
                        CullCameraChooserCard(model: session,
                                              leftOutNote: flow.mode == .allButRejects
                                                  ? "Photos from cameras you leave out aren't culled, but they are still imported."
                                                  : "Photos from cameras you leave out aren't culled. They are imported too unless you turn that off before importing.")
                            .padding()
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
            Button("Stop and Close", role: .destructive) { onClose() }
        } message: {
            Text("Photos imported so far stay in Photos. Your decisions are saved. Photos not imported yet stay on the card.")
        }
        .sheet(isPresented: $flow.showPlan) {
            CullImportPlanSheet(flow: flow)
        }
    }

    private var review: some View {
        CullQuickReviewView(model: session,
                            finishTitle: finishTitle,
                            finishAction: finishTitle == nil ? nil : { flow.showPlan = true })
    }

    /// "Import 97 Photos…" (the plan sheet opens first).
    private var finishTitle: String? {
        guard flow.mode == .keepersOnly, flow.run == nil, flow.plan.total > 0 else { return nil }
        return CullImportWording.importButton(count: flow.plannedCount) + "\u{2026}"
    }

    @ViewBuilder
    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch session.phase {
            case .loading:
                HStack {
                    ProgressView()
                    Text("Reading \(session.sourceTitle)\u{2026} \(CullProgressWording.readCount(session.loadedCount, of: session.loadedTotal)) files").font(.footnote)
                }
            case .choosingCameras:
                Text(flow.mode == .allButRejects ? "Choose the cameras. The import starts after that." : "Choose the cameras to cull.")
                    .font(.footnote)
            default:
                importStatus
            }
            if let message = flow.message ?? session.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var importStatus: some View {
        if let run = flow.run {
            let progress = run.progress
            if run.isRunning {
                ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                HStack {
                    Text("Importing \(progress.done) of \(progress.total) to Photos")
                        .font(.footnote.weight(.semibold))
                    Spacer()
                    Button("Stop") { flow.stopImport() }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                }
            } else if let report = flow.report {
                Text(report.headline).font(.subheadline.weight(.semibold))
                if !report.detail.isEmpty {
                    Text(report.detail).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Label(report.cardNote, systemImage: report.everythingIn ? "checkmark.circle" : "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(report.everythingIn ? Color.primary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(progress.cancelled ? "Import stopped" : "Import finished").font(.footnote.weight(.semibold))
                Text(progress.line).font(.footnote).foregroundStyle(.secondary)
            }
            if let note = run.lateRejectNote {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            if let note = run.favoritesNote {
                Label(note, systemImage: "heart.fill").font(.footnote).foregroundStyle(.secondary)
            }
            if let note = run.recoveredNote {
                Label(note, systemImage: "folder").font(.footnote).foregroundStyle(.secondary)
            }
            if !run.isRunning && run.mode == .allButRejects && flow.mode == .allButRejects {
                Button("Update the Rejects Album") { Task { await run.syncLateRejects() } }
                    .font(.footnote)
                    .frame(minHeight: 44)
            }
        } else {
            HStack(spacing: 10) {
                if session.phase == .analysing {
                    ProgressView(value: Double(session.progressDone), total: Double(max(1, session.progressTotal)))
                        .frame(maxWidth: 120)
                    Text(CullProgressWording.headline(checkingSaved: session.checkingSavedAnalysis, done: session.progressDone, total: session.progressTotal)).font(.footnote).foregroundStyle(.secondary)
                } else {
                    let totals = session.totals
                    Text("\(totals.keep) kept \u{00B7} \(totals.reject) rejected \u{00B7} \(totals.undecided) not reviewed")
                        .font(.footnote)
                        .monospaced()
                }
                Spacer()
                if flow.mode == .keepersOnly {
                    Button {
                        flow.showPlan = true
                    } label: {
                        Text("Import\u{2026}").font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color.dsOnAccent)
                    .frame(minHeight: 44)
                    .disabled(flow.plan.total == 0)
                }
            }
        }
    }
}

/// Before "Cull before import" imports: what is in each group, the choice (everything except rejects
/// by default, or only kept photos), and what stays on the card. One glance, one button.
struct CullImportPlanSheet: View {
    @Bindable var flow: CullImportFlowModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let plan = flow.plan
        let left = plan.leftOnCard(flow.choice, includeOtherCameras: flow.includeOtherCameras)
        NavigationStack {
            List {
                Section {
                    countRow("Kept", plan.kept.count, symbol: "checkmark.circle.fill")
                    countRow("Not reviewed", plan.notReviewed.count, symbol: "circle.dashed")
                    countRow("Single photos (not shown in the review)", plan.hiddenSingles.count, symbol: "photo")
                    countRow("Rejected", plan.rejected.count, symbol: "xmark.circle.fill")
                    if !plan.otherCameras.isEmpty {
                        countRow("From cameras you left out", plan.otherCameras.count, symbol: "camera")
                    }
                } header: {
                    Text("On \(flow.session.sourceTitle)").sectionLabel()
                }
                Section {
                    Picker("Import", selection: $flow.choice) {
                        Text("Everything Except Rejects (\(plan.toImport(.allButRejects, includeOtherCameras: flow.includeOtherCameras).count))")
                            .tag(CullImportChoice.allButRejects)
                        Text("Kept Photos Only (\(plan.toImport(.keptOnly, includeOtherCameras: flow.includeOtherCameras).count))")
                            .tag(CullImportChoice.keptOnly)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if !plan.otherCameras.isEmpty {
                        Toggle("Also Import \(plan.otherCameras.count) from Other Cameras", isOn: $flow.includeOtherCameras)
                    }
                } header: {
                    Text("Import").sectionLabel()
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if !plan.otherCameras.isEmpty {
                            Text(flow.includeOtherCameras
                                 ? "\(CountText.of(plan.otherCameras.count, "photo").capitalizedFirst) from cameras you left out of culling \(plan.otherCameras.count == 1 ? "is" : "are") imported without culling."
                                 : "\(CountText.of(plan.otherCameras.count, "photo").capitalizedFirst) from cameras you left out of culling \(plan.otherCameras.count == 1 ? "stays" : "stay") on the card.")
                        }
                        Text(CullImportWording.beforeImport(left) + " Nothing is deleted from the card.")
                    }
                }
                Section {
                    DestinationLine(text: ImportDestinationSummary.current(CullEngineImporter.options()))
                }
            }
            .navigationTitle("Import to Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                BottomActionBar {
                    Button {
                        flow.importPlanned()
                    } label: {
                        Text(CullImportWording.importButton(count: flow.plannedCount))
                            .font(.headline)
                    }
                    .buttonStyle(.dsPrimary)
                    .frame(maxWidth: CGFloat(BottomActionPairLayout.maxWidth))
                    .disabled(flow.plannedCount == 0)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func countRow(_ title: String, _ count: Int, symbol: String) -> some View {
        LabeledContent {
            Text("\(count)").monospaced()
        } label: {
            Label(title, systemImage: symbol)
        }
        .accessibilityElement(children: .combine)
    }
}
