import SwiftUI
import UIKit

/// Acting on decisions: every action is explicit, confirmed, and ends with a summary.
struct CullActionsView: View {
    let model: CullSessionModel
    /// Screenshot mode: the result an action left.
    var sampleSummary: String?

    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.cullRatePicks) private var ratePicks = true
    @State private var busy = false
    /// Undo of Apply in Photos is running (CullFinishUndoSection): the other actions wait for it.
    @State private var undoing = false
    @State private var progress: (Int, Int)?
    @State private var summary: String?
    @State private var cancelRequested = false
    @State private var confirmation: Confirmation?
    /// The provenance sentence for the delete confirmation (an Apple Reference Image would go too).
    @State private var deleteProvenanceNote: String?
    @State private var checkingProvenance = false
    @State private var exportURL: URL?
    @State private var rejectedOnCard = 0
    @AppStorage(SettingsKey.cullWriteXMP) private var writeXMP = false
    @State private var overwriteSidecars = false
    @State private var albumReadiness = CullAlbumReadiness.current
    @State private var shareTarget: CullShareTarget?
    /// "Rejects: Last Look" before an action on rejects, and the action to confirm after it.
    @State private var lastLookFor: Confirmation?
    @State private var afterLastLook: Confirmation?
    @State private var showLearn = false
    @Environment(\.openURL) private var openURL

    enum Confirmation: String, Identifiable {
        case addToPhotos, copyToLibrary, deleteFiles, deletePhotos, applyPhotos, moveRejects, restoreRejects
        case writeSidecars, fullLibraryMode
        var id: String { rawValue }
    }

    /// Only the shots of the chosen cameras are acted on.
    private var keepers: [CullItem] { CullActionPlanner.keepers(model.scopedItems, decisions: model.decisions) }
    private var rejects: [CullItem] { CullActionPlanner.rejects(model.scopedItems, decisions: model.decisions) }

    /// Nothing marked and nothing left from earlier: only the empty state, no action rows.
    private var isEmpty: Bool {
        let totals = model.totals
        return CullFinishWording.isEmpty(kept: totals.keep, rejected: totals.reject,
                                         setAside: rejectedOnCard, pendingFavorites: model.pendingFavorites.count)
    }

    var body: some View {
        NavigationStack {
            Group {
                if isEmpty && !busy && summary == nil {
                    ContentUnavailableView(CullFinishWording.emptyTitle, systemImage: "checkmark.circle",
                                           description: Text(CullFinishWording.emptyMessage))
                } else {
                    actionList
                }
            }
            .navigationTitle(CullFinishWording.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showLearn) { LearnHomeView() }
            .onAppear { if let sampleSummary, summary == nil { summary = sampleSummary } }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloseButton { dismiss() }.disabled(busy)
                }
            }
            .interactiveDismissDisabled(busy)
            .sheet(item: $shareTarget) { target in
                CullSharedAlbumSheet(model: model, ids: target.ids)
            }
            .sheet(item: $lastLookFor, onDismiss: {
                // The confirmation comes after the sheet has gone (one presentation at a time).
                guard let next = afterLastLook else { return }
                afterLastLook = nil
                proceed(next)
            }) { kind in
                CullRejectsLastLookView(model: model, action: lastLookAction(kind),
                                        onContinue: {
                                            afterLastLook = kind
                                            lastLookFor = nil
                                        },
                                        onCancel: { lastLookFor = nil })
            }
            .alert(item: $confirmation) { kind in
                alert(for: kind)
            }
            .task {
                exportURL = writeCSV()
                rejectedOnCard = (model.source as? FileCullSource)?.rejectedFileCount() ?? 0
            }
        }
    }

    /// The Result section's place in the list.
    private static let resultRow = "cull.finish.result"
    private var showsResult: Bool { busy || undoing || summary != nil }
    /// The sheet's actions wait while an action or an Undo runs.
    private var actionsDisabled: Bool { CullFinishActivity.actionsDisabled(busy: busy, undoing: undoing) }

    private var actionList: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    let totals = model.totals
                    // What the sheet is for, first, in plain words; then the counts.
                    Text(CullFinishWording.lead(model.sourceKind))
                        .font(.headline)
                    SeparatedLine(parts: CullFinishWording.countsParts(kept: totals.keep, rejected: totals.reject,
                                                                       notReviewed: totals.undecided))
                        .monospaced()
                    if let whole = CullWholeBurst.summary(model.fullyRejectedBurstCount) {
                        Text(whole)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    if let rare = RareSighting.finishLine(count: model.rejectedLoneSpeciesBursts) {
                        Text(rare)
                            .font(.footnote)
                            .accessibilityIdentifier("finish.rareSpecies")
                    }
                    Text(CullFinishWording.untouched
                         + (model.cameraSelection.isAll ? "" : " Only photos from \(model.cameraSelection.label(available: model.cameraCounts.map(\.name))) are included."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                switch model.sourceKind {
                case .folder?, .library?:
                    fileActions
                case .photos?:
                    photosActions
                case nil:
                    EmptyView()
                }
                Section(header: Text("Export").sectionLabel()) {
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("Share Decisions as a Spreadsheet (CSV)", systemImage: "tablecells")
                        }
                    }
                    ShareLink(item: CullActionPlanner.textList(items: model.scopedItems, decisions: model.decisions)) {
                        Label("Share List of Kept and Rejected Photos", systemImage: "list.bullet")
                    }
                    let hearted = model.scopedItems.map(\.id).filter { model.isFavorite($0) }
                    Button {
                        shareTarget = CullShareTarget(ids: hearted)
                    } label: {
                        Label(CullShareWording.favorites(hearted.count), systemImage: "square.and.arrow.up")
                    }
                    .disabled(hearted.isEmpty)
                    CullShareKeptButton(ids: keepers.map(\.id)) { shareTarget = CullShareTarget(ids: $0) }
                }
                if busy || undoing || summary != nil {
                    Section(header: Text("Result").sectionLabel()) {
                        if undoing && !busy {
                            HStack(spacing: Spacing.s) {
                                ProgressView()
                                Text(CullFinishUndoWording.inProgress).font(.footnote)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if busy {
                            if let progress {
                                ProgressView(value: Double(progress.0), total: Double(max(1, progress.1)))
                                Text("\(progress.0.formatted()) of \(progress.1.formatted())").font(.footnote)
                            } else {
                                ProgressView()
                            }
                            Button("Stop after the current shot") { cancelRequested = true }
                        }
                        if let summary {
                            VStack(alignment: .leading, spacing: 0) {
                                // What happened, in body text; the details (failures) under it, smaller.
                                let lines = summary.split(separator: "\n", maxSplits: 1).map(String.init)
                                Text(lines.first ?? summary).font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                                if lines.count > 1 {
                                    Text(lines[1]).font(.footnote).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.top, Spacing.xs)
                                }
                                if !busy && !undoing {
                                    // Learn's recap of this outing, when it has read enough of these photos (else nothing).
                                    LearnOutingRecapSlot(captureDates: model.scopedItems.compactMap(\.captureDate),
                                                         spacingAbove: Spacing.l) { showLearn = true }
                                    // Settings to try next time, from this outing's misses (else nothing).
                                    TomorrowSettingsSlot(source: .session(model), spacingAbove: Spacing.l)
                                }
                            }
                        }
                    }
                    .id(Self.resultRow)
                }
                CullFinishUndoSection(model: model, disabled: busy, undoing: $undoing) { line, details in report(line, details: details) }
            }
            // The result is the list's last section, often below the button that was tapped: it is brought
            // into view when it starts (progress) and again when it ends (the summary and the recap).
            .onChange(of: showsResult) { _, shows in
                if shows { withAnimation { proxy.scrollTo(Self.resultRow, anchor: .top) } }
            }
            .onChange(of: summary) { _, new in
                if new != nil { withAnimation { proxy.scrollTo(Self.resultRow, anchor: .top) } }
            }
            .onAppear {
                if showsResult { proxy.scrollTo(Self.resultRow, anchor: .top) }
            }
        }
    }

    // MARK: Files (card / folder / Library)

    @ViewBuilder
    private var fileActions: some View {
        // No row for a zero count: the section shows only when there are keepers.
        if !keepers.isEmpty {
            Section {
                Button {
                    confirmation = .addToPhotos
                } label: {
                    Label(CullFinishWording.importTitle(kept: keepers.count), systemImage: "photo.badge.plus")
                }
                .disabled(actionsDisabled)
                if model.sourceKind == .folder {
                    Button {
                        confirmation = .copyToLibrary
                    } label: {
                        Label(CullFinishWording.copyTitle(kept: keepers.count), systemImage: "folder.badge.plus")
                    }
                    .disabled(actionsDisabled)
                }
            } header: {
                Text("Kept Photos").sectionLabel()
            } footer: {
                Text("A RAW and its JPEG become one item in Photos. " + albumNote + " Photos you marked as Favorite become Favorites after the import when the app may change photos.")
            }
        }
        if model.sourceKind == .folder {
            cardOutputs
            sidecarSection
        }
        // Cull never deletes from a card or folder (design rules §10); only the app's own storage.
        if model.sourceKind == .library {
            if !rejects.isEmpty {
                Section {
                    Button(role: .destructive) {
                        lastLook(.deleteFiles)
                    } label: {
                        Label(deleteFilesTitle, systemImage: "trash")
                    }
                    .disabled(rejects.isEmpty || actionsDisabled || checkingProvenance)
                } header: {
                    Text("Rejects").sectionLabel()
                } footer: {
                    Text(model.sourceKind == .folder
                         ? "Deletes only the files of shots you marked reject (RAW and JPEG together). Keepers and undecided shots are never deleted. A locked or read-only card cannot be changed."
                         : "Deletes only the files of shots you marked reject from the app's Library.")
                }
            }
        } else if model.sourceKind == .folder {
            Section {
                Text("Cull never deletes from a card. Rejected photos are skipped when you import, and every file stays on the card.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Keepers go through the importer's album choice.
    private var albumNote: String {
        if PhotoAlbums.isEnabled() && PhotoAccess.hasFullLibrary() {
            return "They go into your import album \"\(PhotoAlbums.chosenTitle())\" (change it in the Import tab)."
        }
        return "With full access to Photos they would also go into your import album."
    }

    // MARK: Card outputs (_Rejected)

    @ViewBuilder
    private var cardOutputs: some View {
        // No row for a zero count: shown when there are rejects to move or files to move back.
        if !rejects.isEmpty || rejectedOnCard > 0 {
            Section {
                if !rejects.isEmpty {
                    Button {
                        lastLook(.moveRejects)
                    } label: {
                        Label("Move \(rejects.count) Rejected \(rejects.count == 1 ? "Photo" : "Photos") to \(CullRejectMover.folderName)", systemImage: "folder.badge.minus")
                    }
                    .disabled(actionsDisabled)
                }
                if rejectedOnCard > 0 {
                    Button {
                        confirmation = .restoreRejects
                    } label: {
                        Label("Move \(CountText.of(rejectedOnCard, "File")) Back from \(CullRejectMover.folderName)", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(actionsDisabled)
                }
            } header: {
                Text("Move rejects to a folder").sectionLabel()
            } footer: {
                Text("Moves every file of each shot you marked reject into a \(CullRejectMover.folderName) folder on the card, keeping its folder path. Nothing is deleted; culling and the importer skip that folder, and you can move everything back.")
            }
        }
    }

    // MARK: XMP sidecars

    private var sidecarRecords: [RatingRecord] {
        var scores: [CullContentID: Double] = [:]
        for burst in model.bursts {
            for (id, rank) in burst.ranks { scores[id] = rank.score }
        }
        return CullSidecarPlanner.records(items: model.scopedItems, bursts: model.bursts.map(\.frameIDs),
                                          scores: scores, decisions: model.decisions, favorites: model.favorites,
                                          ratings: model.ratings)
    }

    @ViewBuilder
    private var sidecarSection: some View {
        Section {
            Toggle("Offer Ratings Files (XMP)", isOn: $writeXMP)
            if writeXMP {
                let count = CullSidecarPlanner.plan(sidecarRecords).count
                Toggle("Replace sidecars that are already there", isOn: $overwriteSidecars)
                Button {
                    confirmation = .writeSidecars
                } label: {
                    Label("Write \(CountText.of(count, "XMP Sidecar")) to the Card", systemImage: "doc.badge.plus")
                }
                .disabled(count == 0 || actionsDisabled)
            }
        } header: {
            Text("Ratings Files for Lightroom and Capture One").sectionLabel()
        } footer: {
            Text("A small .xmp file next to each marked photo: Favorites and the best of each burst 5 stars, other kept photos 4 stars, rejected photos marked rejected. The photos themselves are not changed.")
        }
    }

    private var deleteFilesTitle: String {
        let size = ByteCountFormatter.string(fromByteCount: CullActionPlanner.totalSize(rejects), countStyle: .file)
        let place = model.sourceKind == .folder ? "from the card" : "from this app"
        return "Delete \(CountText.of(rejects.count, "Reject")) \(place) (\(CountText.of(CullActionPlanner.fileCount(rejects), "file")), \(size))"
    }

    // MARK: Apple Photos

    @ViewBuilder
    private var photosActions: some View {
        let full = albumReadiness == .ready
        // Albums matter only once something is marked.
        if albumReadiness != .ready && !(keepers.isEmpty && rejects.isEmpty) {
            Section {
                Text(albumReadiness.explanation).font(.footnote)
                switch albumReadiness {
                case .needsFullLibraryMode:
                    Button {
                        confirmation = .fullLibraryMode
                    } label: {
                        Label("Use Full Access to Photos for Albums\u{2026}", systemImage: "rectangle.stack.badge.plus")
                    }
                case .notAsked:
                    Button {
                        Task {
                            _ = await CullPhotosAccess.request()
                            albumReadiness = .current
                        }
                    } label: {
                        Label("Allow Access to Photos\u{2026}", systemImage: "lock.open")
                    }
                    PhotoSafetyLink()
                case .limitedAccess, .denied:
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        Label("Open Settings", systemImage: "gear")
                    }
                case .ready:
                    EmptyView()
                }
            } header: {
                Text("Albums").sectionLabel()
            }
        }
        let kept = keepers.count
        let rejected = rejects.count
        let pending = model.pendingFavorites.count
        let canRate = CullPhotosActions.ratingsAvailable
        let rows = CullFinishWording.photosRows(kept: kept, rejected: rejected, pendingFavorites: pending, albums: full)
        // Keepers and rejects first, in place; deleting the rejects comes after, as the other choice for them.
        if rows.favoriteKeepers || rows.applyWithoutDeleting {
            Section {
                if rows.favoriteKeepers {
                    Toggle(CullFinishWording.favoriteToggleTitle(keepers: kept, canRate: canRate), isOn: $ratePicks)
                    Label(applyRatingsLine, systemImage: ratePicks ? "heart.fill" : "heart.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if pending > 0 {
                    Label("\(pending) Favorite\(pending == 1 ? "" : "s") you marked with \u{2665} that Photos didn't take yet will also be set.", systemImage: "heart")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if rows.applyWithoutDeleting {
                    Button {
                        lastLook(.applyPhotos)
                    } label: {
                        Label(CullFinishWording.applyTitle(kept: kept, rejected: rejected, albums: full, rate: ratePicks, canRate: canRate),
                              systemImage: "rectangle.stack.badge.plus")
                    }
                    .disabled(actionsDisabled || !CullFinishWording.applyDoesSomething(kept: kept, rejected: rejected, pendingFavorites: pending,
                                                                            albums: full, rate: ratePicks))
                }
            } header: {
                Text(CullFinishWording.sectionWithoutDeleting).sectionLabel()
            } footer: {
                Text(CullFinishWording.applyFooter(kept: kept, rejected: rejected, albums: full,
                                                   keepersAlbum: CullPhotosLibrary.keepersAlbumTitle,
                                                   rejectsAlbum: CullPhotosLibrary.rejectsAlbumTitle))
            }
        }
        if rows.deleteRejects {
            Section {
                Button(role: .destructive) {
                    lastLook(.deletePhotos)
                } label: {
                    Label(CullFinishWording.deleteTitle(rejected: rejected), systemImage: "trash")
                }
                .disabled(actionsDisabled || checkingProvenance)
            } header: {
                Text(CullFinishWording.sectionDelete).sectionLabel()
            } footer: {
                Text(CullFinishWording.deleteFooter(rawPairs: rejects.filter(\.isRAWPlusJPEG).count) + " " + CullFinishUndoWording.deleteNotUndoable)
            }
        }
    }

    /// " (3 of them RAW + JPEG; both versions are included)", or "".
    private func rawNote(_ items: [CullItem]) -> String {
        let pairs = items.filter(\.isRAWPlusJPEG).count
        guard pairs > 0 else { return "" }
        return " \(pairs == items.count ? "All are" : "\(pairs) of them are") RAW + JPEG: both versions are included."
    }

    // MARK: Confirmation

    /// Checks the rejects for Apple Reference Images first, so the confirmation can say so.
    /// Every action that moves, files away or deletes rejects first shows the rejects for a last look.
    private func lastLook(_ kind: Confirmation) {
        if kind == .applyPhotos && rejects.isEmpty {
            proceed(kind)
            return
        }
        lastLookFor = kind
    }

    private func proceed(_ kind: Confirmation) {
        switch kind {
        case .deleteFiles, .deletePhotos: confirmDelete(kind)
        // Apply deletes nothing and can be undone for 10 minutes (CullFinishUndoSection): no alert.
        case .applyPhotos: run(kind)
        default: confirmation = kind
        }
    }

    /// The Last Look button and its consequence, said for where the photos are (design rules §10:
    /// "Recently Deleted" only for Photos; Cull never deletes from a card).
    private func lastLookAction(_ kind: Confirmation) -> CullLastLookAction {
        switch kind {
        case .moveRejects:
            return CullLastLookAction(title: { "Move \($0) to \u{201C}\(CullRejectMover.folderName)\u{201D}\u{2026}" },
                                      consequence: "Moves their files into the folder \u{201C}\(CullRejectMover.folderName)\u{201D} on the card. Nothing is deleted. Move them back from the Cull tab.",
                                      place: "on the card", deletes: false)
        case .deletePhotos:
            return CullLastLookAction(title: { "Delete \($0) from Photos\u{2026}" },
                                      consequence: "With iCloud Photos on, they are also deleted from your other devices. Photos normally keeps deleted items in Recently Deleted for 30 days.",
                                      place: "in Photos", deletes: true)
        case .deleteFiles:
            return CullLastLookAction(title: { "Delete \($0) from This App\u{2026}" },
                                      consequence: "Deletes them from this app's storage. Copies already added to Photos stay there; photos that exist only in this app cannot be brought back.",
                                      place: "stored in this app", deletes: true)
        case .applyPhotos:
            return CullLastLookAction(title: { _ in "Apply in Photos" },
                                      consequence: "Rejected photos go into the album \u{201C}\(CullPhotosLibrary.rejectsAlbumTitle)\u{201D}. This changes album membership in Photos; nothing is deleted. You can undo it for 10 minutes.",
                                      place: "in Photos", deletes: false)
        default:
            return CullLastLookAction(title: { _ in "Continue" }, consequence: "", place: "", deletes: false)
        }
    }

    private func confirmDelete(_ kind: Confirmation) {
        // The rule's wording is about Photos (Recently Deleted); files on a card get no note.
        guard kind == .deletePhotos else {
            deleteProvenanceNote = nil
            confirmation = kind
            return
        }
        let items = rejects
        checkingProvenance = true
        Task {
            deleteProvenanceNote = await CullProvenanceCheck.deleteNote(for: items)
            checkingProvenance = false
            confirmation = kind
        }
    }

    private var provenanceSuffix: String {
        deleteProvenanceNote.map { " " + $0 } ?? ""
    }

    private func alert(for kind: Confirmation) -> Alert {
        switch kind {
        case .addToPhotos:
            return Alert(title: Text("Import \(CountText.of(keepers.count, "kept photo")) to Photos?"),
                         message: Text("Only adds to Photos. Files on the card are not changed." + rawNote(keepers)),
                         primaryButton: .default(Text("Add")) { run(kind) },
                         secondaryButton: .cancel())
        case .copyToLibrary:
            let size = ByteCountFormatter.string(fromByteCount: CullActionPlanner.totalSize(keepers), countStyle: .file)
            return Alert(title: Text("Copy \(CountText.of(keepers.count, "kept photo")) (\(size)) to this app?"),
                         message: Text("They are copied to \(AppIdentity.filesPath("<camera>", "Culled")). They are not added to Photos."),
                         primaryButton: .default(Text("Copy")) { run(kind) },
                         secondaryButton: .cancel())
        case .deleteFiles:
            return Alert(title: Text(deleteFilesTitle + "?"),
                         message: Text("This cannot be undone. Only the files of shots you marked Reject are deleted." + rawNote(rejects) + provenanceSuffix),
                         primaryButton: .destructive(Text("Delete")) { run(kind) },
                         secondaryButton: .cancel())
        case .deletePhotos:
            return Alert(title: Text("Delete \(CountText.of(rejects.count, "rejected photo")) from Photos?"),
                         message: Text("iOS asks you to confirm once more. Deleted photos stay in Recently Deleted for about 30 days." + rawNote(rejects) + provenanceSuffix),
                         primaryButton: .destructive(Text("Continue")) { run(kind) },
                         secondaryButton: .cancel())
        case .moveRejects:
            return Alert(title: Text("Move \(CountText.of(rejects.count, "rejected photo")) to \(CullRejectMover.folderName)?"),
                         message: Text("\(CountText.of(rejects.count, "photo").capitalizedFirst) (\(CountText.of(CullActionPlanner.fileCount(rejects), "file"))) \(rejects.count == 1 ? "moves" : "move") into the \(CullRejectMover.folderName) folder on the card. Nothing is deleted, and you can move them back." + rawNote(rejects)),
                         primaryButton: .default(Text("Move")) { run(kind) },
                         secondaryButton: .cancel())
        case .restoreRejects:
            return Alert(title: Text("Move \(CountText.of(rejectedOnCard, "file")) back?"),
                         message: Text("Everything in \(CullRejectMover.folderName) goes back to where it was. Open the card again afterwards to see those shots."),
                         primaryButton: .default(Text("Move Back")) { run(kind) },
                         secondaryButton: .cancel())
        case .applyPhotos:
            return Alert(title: Text("Apply decisions in Photos?"),
                         message: Text(applyDescription),
                         primaryButton: .default(Text("Apply")) { run(kind) },
                         secondaryButton: .cancel())
        case .writeSidecars:
            let planned = CullSidecarPlanner.plan(sidecarRecords)
            let count = planned.count
            let existing = (model.source as? FileCullSource).map { CullSidecarPlanner.existingCount(planned, root: $0.root) } ?? 0
            return Alert(title: Text("Write \(CountText.of(count, "XMP Sidecar"))?"),
                         message: Text(CullSidecarPlanner.confirmationMessage(overwrite: overwriteSidecars, existing: existing)),
                         primaryButton: overwriteSidecars && existing > 0
                            ? .destructive(Text("Write and Replace \(existing)")) { run(kind) }
                            : .default(Text("Write")) { run(kind) },
                         secondaryButton: .cancel())
        case .fullLibraryMode:
            return Alert(title: Text("Turn On Full Access to Photos?"),
                         message: Text("The app's Photos mode becomes \"Full access to Photos\" for the whole app: culling albums, import albums and \"already in Photos\" detection. Nothing is uploaded. You can switch back in Settings › Photos Access & Saving."),
                         primaryButton: .default(Text("Turn On")) {
                             PhotoAccess.setMode(.fullLibrary)
                             albumReadiness = .current
                         },
                         secondaryButton: .cancel())
        }
    }

    /// "12 photos (the best of each burst) will become Favorites and get 5 stars; 30 other kept photos get 4 stars."
    private var applyRatingsLine: String {
        CullApplyPreview.line(CullApplyPreview.counts(model.pickMarks()), rate: ratePicks,
                              canRate: CullPhotosActions.ratingsAvailable)
    }

    private var applyDescription: String {
        var parts: [String] = []
        if albumReadiness == .ready {
            parts.append("\(rejects.count) rejected photos go into the album \"\(CullPhotosLibrary.rejectsAlbumTitle)\" and \(keepers.count) kept photos into \"\(CullPhotosLibrary.keepersAlbumTitle)\".")
        }
        parts.append(applyRatingsLine)
        parts.append("Nothing is deleted.")
        return parts.joined(separator: " ")
    }

    // MARK: Running

    private func run(_ kind: Confirmation) {
        guard !actionsDisabled else { return }
        busy = true
        summary = nil
        progress = nil
        cancelRequested = false
        let keepers = self.keepers
        let rejects = self.rejects
        Task { @MainActor in
            defer { busy = false }
            switch kind {
            case .addToPhotos:
                // Through the app's importer: its album choice, its "already imported" ledger and, with
                // Full library access, the "already in Photos" index.
                guard let source = model.source as? FileCullSource else { return }
                let run = CullImportRun(mode: .keepersOnly, root: source.root, title: model.sourceTitle,
                                        items: keepers, session: model)
                let result = await run.start(isCancelled: { cancelRequested }) { state in
                    progress = (state.done, state.total)
                }
                var line = result.line
                if run.alreadyInPhotos > 0 { line += " · \(run.alreadyInPhotos) already in Photos, skipped" }
                line += "."
                if let note = run.favoritesNote { line += " " + note }
                if let note = run.recoveredNote { line += " " + note }
                report(line, details: result.failed)
            case .copyToLibrary:
                let result = await CullKeeperImporter.copyToLibrary(keepers,
                                                                    progress: { done, total in progress = (done, total) },
                                                                    isCancelled: { cancelRequested })
                report(result.summary, details: result.failures + result.skippedForSpace.map { "\($0): not enough space" })
            case .deleteFiles, .deletePhotos:
                guard let source = model.source else { return }
                // Re-check right before deleting: only shots still marked reject.
                let eligible = CullActionPlanner.rejects(rejects, decisions: model.decisions)
                let outcome = await source.delete(eligible)
                model.removeItems(outcome.deletedIDs)
                var line = "Deleted \(CountText.of(outcome.deletedItems, "shot"))"
                if outcome.deletedFiles > 0 {
                    line += " (\(CountText.of(outcome.deletedFiles, "file")), \(ByteCountFormatter.string(fromByteCount: outcome.freedBytes, countStyle: .file)))"
                }
                report(CullOutcomeWording.line(line, notDone: CullOutcomeWording.notDone(outcome.failures.count, "deleted", safe: "still there")),
                       details: outcome.failures)
            case .applyPhotos:
                await applyInPhotos(keepers: keepers, rejects: rejects)
            case .moveRejects:
                guard let source = model.source as? FileCullSource else { return }
                let eligible = CullActionPlanner.rejects(rejects, decisions: model.decisions)
                let outcome = await source.moveToRejected(eligible)
                model.removeItems(outcome.movedIDs, forgetDecisions: false)
                let line = "Moved \(CountText.of(outcome.movedIDs.count, "shot")) (\(CountText.of(outcome.moved, "file"))) to \(CullRejectMover.folderName)"
                report(CullOutcomeWording.line(line, notDone: CullOutcomeWording.notDone(outcome.failures.count, "moved", safe: "still in place")),
                       details: outcome.failures)
                rejectedOnCard = source.rejectedFileCount()
            case .writeSidecars:
                guard let source = model.source as? FileCullSource else { return }
                let planned = CullSidecarPlanner.plan(sidecarRecords)
                let overwrite = overwriteSidecars
                let root = source.root
                let replacing = overwrite ? CullSidecarPlanner.existingCount(planned, root: root) : 0
                let results = await Task.detached(priority: .userInitiated) {
                    XMPSidecar.write(planned, into: root, overwriteExisting: overwrite)
                }.value
                let outcome = CullSidecarPlanner.outcome(results)
                let replacedNote = replacing > 0 ? " Up to \(replacing) of them replaced sidecars that were already there." : ""
                report(outcome.summary + replacedNote, details: outcome.failures)
            case .fullLibraryMode:
                break
            case .restoreRejects:
                guard let source = model.source as? FileCullSource else { return }
                let outcome = await source.restoreRejected()
                let line = "Moved \(CountText.of(outcome.moved, "file")) back"
                let notMoved = CullOutcomeWording.notDone(outcome.failures.count, "moved back", safe: "still in \(CullRejectMover.folderName)")
                report(CullOutcomeWording.line(line + ". Open the card again to see them", notDone: notMoved), details: outcome.failures)
                rejectedOnCard = source.rejectedFileCount()
            }
            exportURL = writeCSV()
            // Continue Reviewing: a finished cull with nothing left to review leaves the list.
            if kind != .fullLibraryMode && kind != .restoreRejects { model.noteFinishApplied() }
        }
    }

    private func applyInPhotos(keepers: [CullItem], rejects: [CullItem]) async {
        var done: [String] = []
        var problems: [String] = []
        // What this Apply changes, for Undo (CullFinishUndoSection).
        var record = CullFinishApplyRecord(appliedAt: Date())
        defer { CullFinishUndoStore.shared.add(record, for: model.filterSourceKey) }
        let keeperIDs = keepers.flatMap(\.allAssetIdentifiers)
        let rejectIDs = rejects.flatMap(\.allAssetIdentifiers)
        // Shots with a heart before Apply: Undo always leaves their Favorite on, also after a relaunch.
        let hearted = Set(model.items.filter { model.isFavorite($0.id) }.flatMap(\.allAssetIdentifiers))
        if albumReadiness == .ready {
            do {
                if let change = try await CullFinishApplyRecorder.addToAlbum(titled: CullPhotosLibrary.rejectsAlbumTitle, identifiers: rejectIDs) { record.albums.append(change) }
                if !rejects.isEmpty { done.append("\(CountText.of(rejects.count, "rejected photo")) added to \"\(CullPhotosLibrary.rejectsAlbumTitle)\"") }
                if let change = try await CullFinishApplyRecorder.addToAlbum(titled: CullPhotosLibrary.keepersAlbumTitle, identifiers: keeperIDs) { record.albums.append(change) }
                if !keepers.isEmpty { done.append("\(CountText.of(keepers.count, "kept photo")) added to \"\(CullPhotosLibrary.keepersAlbumTitle)\"") }
            } catch {
                problems.append(PlainError.line("Not added to the albums; the photos themselves are unchanged.", detail: error.localizedDescription))
            }
        }
        if let line = await model.applyPendingFavorites() {
            done.append(line)
        }
        if ratePicks {
            do {
                let result = try await CullFinishApplyRecorder.applyMarks(model.photoMarks())
                record.marks = result.changes.map { change in
                    var change = change
                    change.heartedInApp = hearted.contains(change.asset)
                    return change
                }
                done.append("\(result.rated) rated, \(result.favorited) marked Favorite")
                if !CullPhotosActions.ratingsAvailable { done.append("star ratings need iOS 27") }
            } catch {
                problems.append(PlainError.line("Ratings and Favorites not written; the photos themselves are unchanged.", detail: error.localizedDescription))
            }
        }
        report((done.isEmpty ? "Nothing changed" : done.joined(separator: "; ")) + ".", details: problems)
    }

    private func report(_ line: String, details: [String]) {
        summary = ([line] + details.prefix(20)).joined(separator: "\n")
        model.appendLog("Action: \(line)")
        for detail in details { model.appendLog("  \(detail)") }
    }

    private func writeCSV() -> URL? {
        let csv = CullActionPlanner.csv(items: model.scopedItems, decisions: model.decisions, suggestions: model.suggestions)
        let name = "Cull decisions \(LibraryStore.sanitize(model.sourceTitle, fallback: "source")).csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

/// Shown under the Keep / Reject row as soon as you kept a frame of the burst yourself: one tap rejects
/// every frame you have not decided ("Reject the Other 9"). Hidden when nothing would change.
struct KeepOnlyKeptButton: View {
    let counts: (kept: Int, rest: Int)
    let action: () -> Void

    var body: some View {
        if counts.kept > 0 && counts.rest > 0 {
            Button(action: action) {
                Label(CullBulkWording.keepOnlyTitle(rest: counts.rest), systemImage: "checkmark.rectangle.stack")
            }
            .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
            .accessibilityLabel(CullBulkWording.keepOnlyAccessibilityLabel(kept: counts.kept, rest: counts.rest))
            .accessibilityIdentifier("cull.keepOnlyKept")
        }
    }
}

// MARK: - Crop and Edit

/// What the photo editor opens: a photo, and the tool to start on (nil: the first tool).
struct CullEditRequest: Identifiable, Hashable {
    let source: PhotoEditSource
    var section: PhotoEditSection? = nil
    var id: String { source.id }
}

/// Crop and Edit for the photo in view, over the photo. Crop opens the editor on its Crop tool; Edit
/// opens it with every tool. Saving is chosen in the editor: a new photo (the original unchanged) or
/// the original in Photos. Shown only for a photo the editor may open (never a file on a card).
struct CullEditButtons: View {
    let source: PhotoEditSource?
    /// The Photos item to show the library around (nil: not a Photos item, no button).
    var nearby: String? = nil
    var showNearby: (NearbyPhotosTarget) -> Void = { _ in }
    var open: (CullEditRequest) -> Void

    var body: some View {
        if source != nil || nearby != nil {
            HStack(spacing: 8) {
                if let nearby {
                    button("photo.on.rectangle.angled", label: "Photos Near This One",
                           hint: "Shows your Photos library around this photo, in time order.") {
                        showNearby(NearbyPhotosTarget(assetIdentifier: nearby))
                    }
                    .accessibilityIdentifier("cull.nearby")
                }
                if let source {
                button("crop", label: "Crop",
                       hint: "Opens the crop tool. You choose there to save a copy or to change the original in Photos.") {
                    open(CullEditRequest(source: source, section: .geometry))
                }
                .accessibilityIdentifier("cull.crop")
                button("slider.horizontal.3", label: "Edit",
                       hint: "Opens the photo editor with all tools. This photo's Keep or Reject stays.") {
                    open(CullEditRequest(source: source))
                }
                .accessibilityIdentifier("cull.edit")
                }
            }
        }
    }

    private func button(_ symbol: String, label: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .overPhotoBackground(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
    }
}

extension View {
    /// The photo editor as a full-screen cover, opened on the request's tool.
    func cullPhotoEditor(_ request: Binding<CullEditRequest?>) -> some View {
        fullScreenCover(item: request) { item in
            PhotoEditorView(source: item.source, startSection: item.section) { request.wrappedValue = nil }
        }
    }
}
