import SwiftUI
import Photos

/// Before importing: counts and sizes per kind, destination, options, and a space estimate (information
/// only; each item is checked again just before it is copied).
struct ImportConfirmSheet: View {
    @Bindable var model: ImporterModel
    let onStart: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showAlbumPicker = false
    // Read so the destination line follows album and access changes.
    @AppStorage(SettingsKey.importAlbumEnabled) private var albumEnabled = true
    @AppStorage(SettingsKey.importAlbumTitle) private var albumTitle = ""
    @AppStorage(SettingsKey.photoAccessMode) private var accessMode = PhotoAccessMode.addOnly.rawValue

    var body: some View {
        let units = model.plannedUnits
        let files = units.flatMap(\.items)
        let totals = ImportPlanner.totals(files)
        let estimate = ImportSpace.estimate(units: units, available: ImportSpace.availableBytes(),
                                            destination: model.options.destination, keepCopy: model.options.alsoKeepCopy)
        let destinationText: String = {
            _ = (albumEnabled, albumTitle, accessMode)
            return ImportDestinationSummary.current(model.options)
        }()
        NavigationStack {
            Form {
                Section {
                    DestinationLine(text: destinationText)
                }
                Section {
                    ForEach(ImportMediaKind.allCases, id: \.self) { kind in
                        if let total = totals[kind] {
                            LabeledContent(kind.label, value: "\(total.count) (\(ImportFormat.bytes(total.bytes)))")
                        }
                    }
                    LabeledContent("Items", value: "\(units.count)\(units.contains(where: \.isPair) ? ", \(units.filter(\.isPair).count) RAW+JPEG pairs" : "")")
                    LabeledContent("From", value: model.currentSource?.displayName ?? "")
                } header: {
                    Text(model.selection.isEmpty ? "Everything shown" : "Selected items")
                }

                Section("What to import") {
                    Picker("Import", selection: $model.options.what) {
                        ForEach(ImportWhat.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("RAW + JPEG", selection: $model.options.rawJPEG) {
                        ForEach(RawJPEGHandling.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Skip RAWs of JPEGs Already in Photos", isOn: $model.options.skipRAWsWithFieldJPEG)
                    if !model.fieldJPEGIDs.isEmpty {
                        Text("\(model.fieldJPEGIDs.count) RAW files belong to JPEGs this app already put in Photos. RAW Catch-Up (in \(AppTab.onDevice.title)) can pair them with those JPEGs instead.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section {
                    Picker("Destination", selection: $model.options.destination) {
                        ForEach(ImportDestinationKind.allCases) { Text($0.label).tag($0) }
                    }
                    if model.options.destination == .photos {
                        AlbumChoiceRows(importer: model, showPicker: $showAlbumPicker)
                        Toggle("Also Keep a Copy in This App", isOn: $model.options.alsoKeepCopy)
                    }
                } header: {
                    Text("Destination")
                } footer: {
                    switch model.options.destination {
                    case .photos: Text("Originals are added unchanged. A RAW+JPEG pair becomes one Photos item.")
                    case .appFolder: Text(AppIdentity.filesPath("camera", "Imported", "date") + ".")
                    case .share: Text("The original files are copied and then offered in the share sheet (save to Files or send to another app). Nothing is recorded as imported, and nothing can be deleted from the card.")
                    }
                }

                if model.options.allowsDelete {
                    Section {
                        Toggle("Delete from the Card After Import", isOn: $model.options.deleteAfterImport)
                        if model.options.deleteAfterImport {
                            Toggle("Remember for the Next Card", isOn: $model.options.rememberDelete)
                        }
                    } footer: {
                        Text("Only files whose import was verified in this session are deleted, after you confirm the count. Off again for each new card unless remembered.")
                    }
                }

                Section("Space") {
                    LabeledContent("Needed (about)", value: ImportFormat.bytes(estimate.needed))
                    LabeledContent("Available", value: estimate.available.map(ImportFormat.bytes) ?? "Unknown")
                    if let available = estimate.available, available < estimate.needed {
                        Text("Probably not everything fits. The import goes ahead: each item is checked just before it is copied, and items that do not fit are skipped and listed.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
            }
            .navigationDestination(isPresented: $showAlbumPicker) {
                PhotoAlbumPicker { title in albumTitle = title }
            }
            .navigationTitle("Import \(units.count) item\(units.count == 1 ? "" : "s")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        dismiss()
                        onStart()
                    }
                    .disabled(units.isEmpty)
                }
            }
        }
    }
}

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
                Text("Suggested")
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
                Text("Your albums")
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
                    message = "The album could not be created (needs Full library access)."
                }
            } catch {
                message = error.localizedDescription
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
                }
                Section("Kind") {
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
                    Text("File type")
                }
                if model.availableCameraModels.count > 1 {
                    Section("Camera") {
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
                Section("Dates") {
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
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

extension ImportStatusPanel {
    var discardTitle: String {
        "Discard the unfinished import?"
    }

    var discardMessage: String {
        guard let pending = model.pendingResume else { return "" }
        return ImportSessionWording.discardMessage(pending)
    }

    var discardButtonTitle: String {
        guard let pending = model.pendingResume else { return "Discard Unfinished Import" }
        return ImportSessionWording.discardButtonTitle(pending)
    }
}

/// Progress, result summary with failures and Retry, delete from card. Always says where the
/// items go (or went).
struct ImportStatusPanel: View {
    @Bindable var model: ImporterModel
    /// Opens the Cull tab (culling works while an import runs).
    var openCull: (() -> Void)? = nil
    @State private var confirmDelete = false
    @State private var confirmDiscard = false

    private var destinationText: String {
        ImportDestinationSummary.current(model.session?.header.options ?? model.options)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if model.isImporting {
                ImportProgressCard(model: model)
                DestinationLine(text: destinationText)
                if model.canOpenAnotherSource && model.queuedImports.isEmpty {
                    Footnote("Everything is off this card: you can open another card now. Its import waits in line and starts by itself when this one has finished.")
                }
                if let openCull {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Spacing.m) {
                            Text("You can cull while this runs.").font(.subheadline).fixedSize()
                            Spacer(minLength: Spacing.s)
                            Button("Open Cull", action: openCull)
                                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                        }
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            Text("You can cull while this runs.").font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Open Cull", action: openCull)
                                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                        }
                    }
                }
                if let note = model.pipelineNote {
                    Footnote(note)
                }
                Footnote(model.cardFinished
                         ? "The screen stays on while this runs. If you lock the phone or switch apps, iOS may pause the import; it carries on by itself when you come back."
                         : "The screen stays on while this runs. If you lock the phone or switch apps, iOS may pause the import; it carries on by itself when you come back. Keep the card or cable connected until the files are copied.")
            } else if let summary = model.summary {
                HStack(alignment: .firstTextBaseline) {
                    Label(summary.line, systemImage: summary.failed.isEmpty && summary.skippedForSpace.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Button("Done") { model.done() }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                }
                DestinationLine(prefix: "\(summary.imported) went to",
                                text: ImportDestinationSummary.actual(model.session?.header.options ?? model.options, summary: summary))
                if let problem = summary.albumProblem {
                    Banner(kind: .warning, message: problem)
                    if !summary.notInAlbumAssets.isEmpty {
                        Button("Add Them to the Album") { model.addMissedToAlbum() }
                            .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                    }
                }
                if !summary.failed.isEmpty || !summary.skippedForSpace.isEmpty {
                    DisclosureGroup("Not imported (\(summary.failed.count + summary.skippedForSpace.count))") {
                        ForEach(summary.skippedForSpace + summary.failed) { failure in
                            VStack(alignment: .leading) {
                                Text(failure.name).font(.caption.bold())
                                Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.footnote)
                    Button("Try Again") { model.retryFailed() }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                    if model.uncertainFailedCount > 0 {
                        Footnote("\(model.uncertainFailedCount) may already be in Photos (the app ended while adding them). Try Again leaves them alone; check Photos first.")
                        Button("Add \(model.uncertainFailedCount) Anyway") { model.retryFailed(addUncertain: true) }
                            .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                    }
                    if let kept = model.session?.stagedFailedIDs.count, kept > 0 {
                        Footnote("\(kept) of them are kept in this app (not in Photos). Keep the card until they are in Photos or saved to Files.")
                        Button("Save \(kept) to Files") { model.keepFailedInAppFolder() }
                            .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                    }
                }
                if summary.stopReason != nil, model.pendingResume != nil {
                    Button("Resume") { model.resume() }
                        .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                }
                if let timings = model.history.first(where: { $0.id == model.session?.header.sessionID })?.timings, !timings.line.isEmpty {
                    Label(timings.line, systemImage: "speedometer")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let session = model.session, session.header.options.deleteAfterImport, session.header.options.allowsDelete,
                   model.deleteReport == nil, !model.deletableItems.isEmpty {
                    Button("Delete \(model.deletableItems.count) imported files from \(session.header.sourceName)…", role: .destructive) {
                        confirmDelete = true
                    }
                    .buttonStyle(.ds(.destructive, fullWidth: true, compact: true))
                }
                if let checking = model.deleteChecking {
                    Text("Checking each file on the card before deleting it: \(checking.done) of \(checking.total)\u{2026}")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let report = model.deleteReport {
                    Text("Deleted \(report.deleted.count) files from the card." + (report.failed.isEmpty ? "" : " \(report.failed.count) could not be deleted."))
                        .font(.footnote)
                    ForEach(Array(report.failed.prefix(20).enumerated()), id: \.offset) { _, failure in
                        Text("\(failure.0): \(failure.1)").font(.caption).foregroundStyle(.orange)
                    }
                }
            } else if let resume = model.pendingResume, resume.header.sourceID == model.currentSourceID {
                Text(ImportSessionWording.interruptedMessage(resume))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Resume") { model.resume() }
                        .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                    Button("Discard…") {
                        confirmDiscard = true
                    }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                }
                if !resume.stagedFailedIDs.isEmpty {
                    Button("Save \(resume.stagedFailedIDs.count) to Files") { model.keepFailedInAppFolder(resume) }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                }
            }
            if !model.queuedImports.isEmpty {
                queueRows
            }
        }
        .dsCard()
        .confirmationDialog(discardTitle, isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(discardButtonTitle, role: .destructive) {
                model.discardUnfinished()
            }
            Button("Keep It", role: .cancel) {}
        } message: {
            Text(discardMessage)
        }
        .alert("Delete \(model.deletableItems.count) files from the card?", isPresented: $confirmDelete) {
            Button("Delete \(model.deletableItems.count) Files", role: .destructive) { model.deleteFromSource() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ImportDeleteWording.message(model.deletableItems, cardName: model.currentSource?.displayName ?? "the card"))
        }
    }
}

extension ImportStatusPanel {
    /// Imports of other cards waiting in line, each with Remove (and Start when nothing runs).
    var queueRows: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(Array(model.queuedImports.enumerated()), id: \.element.id) { index, queued in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Image(systemName: "clock").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(ImportQueuePolicy.waitingLine(sourceName: queued.sourceName, items: queued.units.count, position: index))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Spacing.xs)
                    Button("Remove") { model.removeQueued(queued.id) }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                        .accessibilityLabel("Remove \(queued.sourceName) from the queue")
                }
            }
            if !model.isImporting {
                Button("Start Waiting Imports") { model.startNextQueued() }
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
            }
        }
    }
}

/// The running import: how far, how fast, how long, and the card's state.
struct ImportProgressCard: View {
    @Bindable var model: ImporterModel

    var body: some View {
        let p = model.progress
        let done = min(p.unitsDone, p.unitsTotal)
        VStack(alignment: .leading, spacing: Spacing.s) {
            ProgressRow(title: ImportQueuePolicy.runningTitle(sourceName: model.session?.header.sourceName,
                                                              cardFinished: model.cardFinished, done: done, total: p.unitsTotal),
                        detail: detail(p),
                        value: Double(p.bytesDone) / Double(max(p.bytesTotal, 1)),
                        cancelTitle: "Stop",
                        onCancel: { model.cancel() })
            if let warning = model.cardKeepWarning {
                Label {
                    Text(warning)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.subheadline)
            } else if model.cardFinished && !model.addingStagedOnly {
                Label {
                    Text(model.cardFinishedText)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .font(.subheadline)
            } else if model.addingStagedOnly {
                Label {
                    Text("Adding files already copied off the card. The card doesn\u{2019}t need to be connected.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "photo.on.rectangle").foregroundStyle(.secondary)
                }
                .font(.subheadline)
            } else if p.mode == .pipelined {
                Text("Off the card: \(min(p.cardUnitsDone, p.unitsTotal)) of \(p.unitsTotal)" + (model.eta?.speed.map { " \u{00B7} \($0)" } ?? ""))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let eta = model.eta {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if let card = eta.cardLine, !model.cardFinished {
                        Text(card)
                    }
                    if let photos = eta.photosLine {
                        Text(photos)
                    }
                    if p.mode == .oneAtATime, eta.cardLine == nil, eta.photosLine == nil, let speed = eta.speed {
                        Text(speed)
                    }
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func detail(_ p: ImportProgressSnapshot) -> String {
        "\(ImportFormat.bytes(p.bytesDone)) of \(ImportFormat.bytes(p.bytesTotal))" + (p.currentName.isEmpty ? "" : " \u{00B7} \(p.currentName)")
    }
}

/// The confirmation text for deleting imported files from the card: counts, and that RAW and JPEG
/// of each pair are both deleted.
enum ImportDeleteWording {
    static func message(_ items: [ImportItem], cardName: String) -> String {
        let raw = items.filter { $0.kind == .raw }.count
        let jpeg = items.filter { $0.isJPEG }.count
        let other = items.count - raw - jpeg
        var parts: [String] = []
        if raw > 0 { parts.append("\(raw) RAW") }
        if jpeg > 0 { parts.append("\(jpeg) JPEG") }
        if other > 0 { parts.append("\(other) other (videos and other photos)") }
        let breakdown = parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")"
        return "\(items.count) files\(breakdown) are deleted from \(cardName). For RAW+JPEG pairs, both the RAW and the JPEG file are deleted. Only files whose import was confirmed and checked against the card are included; nothing else is touched. This cannot be undone."
    }
}
