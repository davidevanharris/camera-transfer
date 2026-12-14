import SwiftUI

/// One card, cable-connected camera or folder: the photo grid with one destination line and one
/// Import button. Opened from the Import tab's list (`ImportHomeView`). While a card is read, the grid
/// fills in with thumbnails, grouped into New, Already in Photos and Imported before.
struct ImportTabView: View {
    @Bindable var model: ImporterModel
    var openSettings: (() -> Void)? = nil
    /// Opens the Cull tab (culling works while an import runs).
    var openCull: (() -> Void)? = nil
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var showFolderPicker = false
    @State private var showConfirm = false
    @State private var showFilter = false
    @State private var showLog = false
    @State private var showHistory = false
    @State private var showCullImport = false
    @State private var showSafeToFormat = false
    @State private var showBackup = false
    @State private var showRename = false

    /// The picked card folder, if the current source is one (the cull-and-import flow starts there).
    private var currentFolder: URL? { (model.currentSource as? FolderImportSource)?.root }
    @State private var previewID: String?
    @State private var splitFraction: CGFloat = 0.6
    @State private var showCountDetail = false

    var body: some View {
        Group {
            // The banners and the status panel sit in the top safe-area inset, in their own scroll
            // view capped at part of the height: they always start below the navigation bar and never
            // push the grid's bottom bar under the tab bar, however large the text.
            GeometryReader { geometry in
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if hasTopPanels {
                            CappedHeightLayout(maxHeight: geometry.size.height * (showsOnlyProgress ? 0.65 : 0.5)) {
                                ScrollView {
                                    topPanels
                                }
                                .scrollBounceBehavior(.basedOnSize)
                            }
                            .clipped()
                            .background(Color(uiColor: .systemBackground))
                        }
                    }
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle(model.displayName(for: model.currentSourceID) ?? "Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarRole(.editor)
            .toolbar { toolbar }
            .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                model.folderPicked(result)
            }
            .sheet(isPresented: $showConfirm) {
                ImportConfirmSheet(model: model) { model.startImport() }
                    .onAppear {
                        if let id = model.currentSourceID { model.optionsShownFor.insert(id) }
                    }
            }
            .sheet(item: $model.report) { entry in
                NavigationStack {
                    ImportReportView(entry: entry, onResume: { model.resumeFromHistory(entry) })
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { model.report = nil } }
                        }
                }
            }
            .fullScreenCover(isPresented: $showCullImport) {
                CullImportEntryView(initialFolder: currentFolder, onClose: { showCullImport = false })
            }
            .sheet(isPresented: $showHistory) {
                NavigationStack {
                    ImportHistoryView(model: model)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showHistory = false } }
                        }
                }
            }
            .sheet(isPresented: $showFilter) {
                ImportFilterSheet(model: model)
            }
            .sheet(isPresented: $showSafeToFormat) {
                if let source = model.currentSource {
                    NavigationStack {
                        SafeToFormatView(source: source, items: model.items)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) { Button("Done") { showSafeToFormat = false } }
                            }
                    }
                }
            }
            .sheet(isPresented: $showBackup) {
                if let folder = currentFolder, let source = model.currentSource {
                    NavigationStack {
                        // The drive folder is keyed by the card's identity, not only its name (finding 8).
                        let card = model.cardRecord(for: source.id)
                        BackupToDriveView(source: BackupSourceDescription(
                            name: model.displayName(for: source.id) ?? source.displayName,
                            root: folder,
                            folderOnDrive: BackupIdentity.folderName(cardName: model.displayName(for: source.id) ?? source.displayName,
                                                                    cardKey: card?.identity.key),
                            knownItems: model.items,
                            cardIdentity: card.map { $0.identity.kind.rawValue + ":" + $0.identity.key }))
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showBackup = false } }
                        }
                    }
                }
            }
            .sheet(isPresented: $showRename) {
                if let id = model.currentSourceID {
                    NavigationStack {
                        CardRenameView(model: model, sourceID: id)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button("Done") { showRename = false } }
                            }
                    }
                }
            }
            .sheet(isPresented: $showLog) {
                NavigationStack {
                    ScrollView {
                        DebugLogView(lines: ImportLog.shared.lines(), title: "Import log", onClear: { ImportLog.shared.clear() })
                            .padding()
                    }
                    .navigationTitle("Import log")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showLog = false } } }
                }
            }
            .fullScreenCover(item: Binding(get: { previewID.map(PreviewTarget.init) }, set: { previewID = $0?.id })) { target in
                ImportPreviewScreen(model: model, currentID: target.id)
            }
            .sheet(isPresented: Binding(get: { !model.shareURLs.isEmpty }, set: { if !$0 { model.finishShare() } })) {
                ShareSheet(items: model.shareURLs)
            }
        }
        .onAppear {
            model.start()
            if model.opensOptionsOnAppear {
                model.opensOptionsOnAppear = false
                Task {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    showConfirm = true
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.appBecameActive() }
        }
    }

    private struct PreviewTarget: Identifiable {
        let id: String
    }

    // MARK: Pieces

    private var showsStatusPanel: Bool {
        model.isImporting || model.summary != nil || !model.queuedImports.isEmpty
            || (model.pendingResume != nil && model.pendingResume?.header.sourceID == model.currentSourceID)
    }

    private var showsResumeBanners: Bool {
        !model.isImporting && !model.otherUnfinishedSessions.isEmpty
    }

    private var hasTopPanels: Bool { showsResumeBanners || model.message != nil || showsStatusPanel || model.clockWarning != nil }

    /// An import (or its result) with no card or camera open, for example files already copied off
    /// the card going on to Photos after a relaunch: only the progress, nothing about an empty grid.
    private var showsOnlyProgress: Bool {
        model.currentSource == nil && model.items.isEmpty && (model.isImporting || model.summary != nil)
    }

    @ViewBuilder
    private var topPanels: some View {
        VStack(spacing: 0) {
            if showsResumeBanners {
                // Every unfinished import of another card is listed; none is ever replaced.
                ForEach(model.otherUnfinishedSessions, id: \.header.sessionID) { resume in
                    Banner(kind: .warning, title: "Import unfinished",
                           message: ImportSessionWording.interruptedMessage(resume),
                           actionTitle: "Resume", action: { model.resume(resume) })
                        .padding(.horizontal, Spacing.screen)
                        .padding(.bottom, Spacing.s)
                }
            }
            if let message = model.message {
                Banner(kind: .info, message: message, onDismiss: { model.message = nil })
                    .padding(.horizontal, Spacing.screen)
                    .padding(.bottom, Spacing.s)
            }
            if let warning = model.clockWarning {
                Banner(kind: .warning, title: "Check the camera's clock", message: warning.message,
                       onDismiss: { model.clockWarningDismissedFor = model.currentSourceID })
                    .padding(.horizontal, Spacing.screen)
                    .padding(.bottom, Spacing.s)
            }
            if showsStatusPanel {
                ImportStatusPanel(model: model, openCull: openCull)
                    .padding(.horizontal, Spacing.screen)
                    .padding(.bottom, Spacing.s)
            }
        }
        .padding(.top, Spacing.xs)
    }

    /// Below the progress when no card or camera is open.
    private var openSourceHint: some View {
        // Scrolls, so at the largest text sizes Browse Files never ends up under the tab bar.
        ScrollView {
        VStack(spacing: Spacing.m) {
            Text(model.isImporting && !model.canOpenAnotherSource
                 ? "Open a card or camera to import more once this one is off its card."
                 : (model.isImporting ? "Open a card or camera to import more: its import waits in line and starts when this one has finished."
                                      : "Open a card or camera to import more."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if model.canOpenAnotherSource {
                Button {
                    showFolderPicker = true
                } label: {
                    Label("Browse Files\u{2026}", systemImage: "folder")
                }
                .buttonStyle(.dsSecondary)
            }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.top, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private var content: some View {
        if showsOnlyProgress {
            openSourceHint
        } else {
            sourceContent
        }
    }

    @ViewBuilder
    private var sourceContent: some View {
        switch model.phase {
        case .noSource:
            emptyState
        case .listing(let text):
            if model.items.isEmpty {
                VStack(spacing: Spacing.m) {
                    ProgressView()
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                browser
            }
        case .browsing, .importing, .finished:
            browser
        }
    }

    private var emptyState: some View {
        ScrollView {
            EmptyStateView(symbol: "sdcard",
                           title: "Not connected",
                           message: "Plug in a USB-C card reader, or connect the camera with a cable and switch it on. It shows up here by itself.") {
                Button {
                    showFolderPicker = true
                } label: {
                    Label("Browse Files\u{2026}", systemImage: "folder")
                }
                .buttonStyle(.dsPrimary)
                if let name = model.rememberedFolderName {
                    Button("Open \u{201C}\(name)\u{201D} again") { model.useRememberedFolder() }
                        .buttonStyle(.dsSecondary)
                }
                Button {
                    showCullImport = true
                } label: {
                    Label("Cull Before Importing\u{2026}", systemImage: "rectangle.stack.badge.minus")
                }
                .buttonStyle(.dsSecondary)
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                Footnote("Nothing shows up? Choose the card, or its DCIM folder, with Choose a folder: anything that appears in the Files app works. If the camera asks, set its USB mode to storage, MTP or PTP.")
                if !model.deviceAuthorization.isEmpty {
                    Footnote("Access to connected cameras: \(model.deviceAuthorization)")
                }
            }
            .padding(.horizontal, Spacing.xl)
            .dsReadableWidth()
        }
    }

    @ViewBuilder
    private var browser: some View {
        VStack(spacing: 0) {
            scanHeader
            if model.visible.isEmpty && !model.isScanning {
                ScrollView {
                    EmptyStateView(symbol: "photo.on.rectangle",
                                   title: model.items.isEmpty ? "No photos or videos here" : "Nothing new to import") {
                        if model.filter.notYetImported && !model.items.isEmpty {
                            Button("Show Photos Imported Before") { model.filter.notYetImported = false }
                                .buttonStyle(.dsSecondary)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: .infinity)
            } else {
                // One grid instance in both layouts, so its scroll position, selection and zoom
                // survive a change of width (rotation, multitasking, a foldable opening).
                GeometryReader { geometry in
                    let wide = geometry.size.width >= 700
                    HStack(spacing: 0) {
                        ImportGridView(model: model) { id in
                            if wide { model.focusedID = id } else { previewID = id }
                        }
                        .frame(width: wide ? geometry.size.width * splitFraction : geometry.size.width)
                        if wide {
                            Rectangle()
                                .fill(Color.dsSeparator)
                                .frame(width: 1)
                                .overlay(Capsule().fill(Color.secondary).frame(width: 4, height: 36))
                                .contentShape(Rectangle().inset(by: -12))
                                .gesture(DragGesture().onChanged { value in
                                    let fraction = (geometry.size.width * splitFraction + value.translation.width) / geometry.size.width
                                    splitFraction = min(0.8, max(0.3, fraction))
                                })
                                .accessibilityLabel("Resize")
                            previewPane
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar
        }
    }

    /// Running counts, and the reading progress while the card is still being read.
    private var scanHeader: some View {
        HStack(spacing: Spacing.s) {
            if model.isScanning {
                ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.scanCounts.headline(isScanning: model.isScanning))
                    .font(.headline.monospacedDigit())
                    .lineLimit(2)
                    .contentTransition(.numericText())
                Text(([model.scanCounts.detail] + (scanDetail.map { [$0] } ?? [])).joined(separator: " \u{00B7} "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(showCountDetail ? nil : 1)
            }
            // The whole count area toggles the detail (a one-line footnote alone is too small to hit).
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
            .onTapGesture { showCountDetail.toggle() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(showCountDetail ? "Shows one line." : "Shows all counts.")
            Spacer(minLength: Spacing.s)
            Button {
                showFilter = true
            } label: {
                Label("Filter", systemImage: model.filter == ImportFilter() ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .frame(width: HitTarget.minimum, height: HitTarget.minimum)
            }
            .accessibilityLabel(model.filter == ImportFilter() ? "Filter" : "Filter, on")
        }
        .padding(.leading, Spacing.screen)
        .padding(.trailing, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .contain)
    }

    private var scanDetail: String? {
        var parts: [String] = []
        if case .listing(let text) = model.phase { parts.append(text) }
        if model.visible.count != model.items.count {
            parts.append("\(model.visible.count) shown")
        }
        if let progress = model.enrichProgress {
            parts.append("reading dates \(progress.done) of \(progress.total)")
        }
        if let index = model.libraryIndexProgress, index.total > 0 {
            parts.append("checking Photos \(index.done) of \(index.total)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var previewPane: some View {
        if let id = model.focusedID ?? model.visible.first?.id, let item = model.item(id) {
            VStack(spacing: 0) {
                ImportPreviewImage(model: model, item: item)
                    .background(Color.black)
                    .onTapGesture(count: 2) { previewID = id }
                ImportInspectorView(model: model, item: item)
                    .frame(height: 280)
            }
        } else {
            EmptyStateView(symbol: "photo", title: "No photo selected", message: "Tap a photo to see it here.")
        }
    }

    /// One bottom action area: where the photos go (tap to change the options), what is chosen, and
    /// one primary Import button. Cull is the second path, with a label.
    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button {
                showConfirm = true
            } label: {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "arrow.down.to.line.compact").accessibilityHidden(true)
                    Text(ImportDestinationSummary.current(model.options))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
                .font(.footnote)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Destination: \(ImportDestinationSummary.current(model.options))")
            .accessibilityHint("Shows the import options.")
            // One row when it fits; the count above the buttons when the text is large.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) {
                    barCount
                    Spacer(minLength: Spacing.s)
                    barButtons
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    barCount
                    HStack(spacing: Spacing.s) {
                        barButtons
                    }
                }
            }
        }
        .padding(.leading, Spacing.l)
        .padding(.trailing, Spacing.s)
        .padding(.vertical, Spacing.s)
        .dsFloatingBar()
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
        .dsReadableWidth()
    }

    private var barCount: some View {
        Text(model.isSelecting ? "\(model.selection.count) selected" : (model.isScanning ? "Finding photos\u{2026}" : "\(model.visible.count) shown"))
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
    }

    @ViewBuilder
    private var barButtons: some View {
        if model.isSelecting {
            Menu {
                Button("Select All") { model.selectAll() }
                Button("Select None") { model.selectNone() }
            } label: {
                Image(systemName: "checklist")
                    .frame(width: HitTarget.minimum, height: HitTarget.minimum)
            }
            .accessibilityLabel("Selection")
        } else {
            Button {
                showCullImport = true
            } label: {
                Label("Cull", systemImage: "rectangle.stack.badge.minus")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            .disabled(model.isImporting)
            .accessibilityHint("Review the bursts before importing.")
        }
        Button {
            if model.needsOptionsFirst { showConfirm = true } else { model.startImport() }
        } label: {
            let more = model.needsOptionsFirst ? "\u{2026}" : ""
            let verb = model.importWouldQueue ? "Queue" : "Import"
            Text((model.selection.isEmpty ? "\(verb) All" : "\(verb) \(model.selection.count)") + more)
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
        .disabled((model.isImporting && !model.importWouldQueue) || model.isScanning || model.visible.isEmpty)
        .accessibilityHint(model.importWouldQueue ? "Starts by itself when the running import has finished." : "")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !model.items.isEmpty {
                Button(model.isSelecting ? "Done" : "Select") {
                    model.isSelecting.toggle()
                    if !model.isSelecting { model.selectNone() }
                    model.selectionVersion += 1
                }
                .fontWeight(model.isSelecting ? .semibold : .regular)
            }
            Menu {
                Button { showCullImport = true } label: { Label("Cull Before Importing\u{2026}", systemImage: "rectangle.stack.badge.minus") }
                    .disabled(model.isImporting)
                Button { model.relist() } label: { Label("Read Again", systemImage: "arrow.clockwise") }
                    .disabled(model.isImporting || model.currentSource == nil)
                Button { showFolderPicker = true } label: { Label("Browse Files\u{2026}", systemImage: "folder") }
                    .disabled(!model.canOpenAnotherSource)
                if model.currentSource != nil {
                    Section {
                        Button { showSafeToFormat = true } label: { Label("Safe to Format?\u{2026}", systemImage: "checkmark.shield") }
                            // Only on a completely read listing (finding 10).
                            .disabled(!model.canUseCardTools)
                        if currentFolder != nil {
                            Button { showBackup = true } label: { Label("Back Up to a Drive\u{2026}", systemImage: "externaldrive.badge.checkmark") }
                                .disabled(model.isImporting)
                        } else {
                            Button { showFolderPicker = true } label: { Label("Back Up: Open the Card in Files\u{2026}", systemImage: "externaldrive") }
                                .disabled(model.isImporting)
                        }
                        Button { showRename = true } label: { Label("Rename Card\u{2026}", systemImage: "pencil") }
                            // Renaming remounts the card: never while it is being read (finding 18).
                            .disabled(!model.canUseCardTools)
                    }
                }
                Section {
                    Button { showHistory = true } label: { Label("Import History", systemImage: "clock.arrow.circlepath") }
                    Button { showLog = true } label: { Label("Import Log", systemImage: "doc.text") }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
    }
}

/// UIActivityViewController for sharing original files.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Gives its one child its ideal height, but at most `maxHeight` (a scroll view inside then scrolls).
struct CappedHeightLayout: Layout {
    var maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, max(maxHeight, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
