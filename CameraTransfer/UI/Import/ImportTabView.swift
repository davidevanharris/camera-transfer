import SwiftUI

/// The Import tab: opens straight to the detected card(s) or camera(s). While a card is read, the
/// grid fills in with thumbnails and each one shows whether it is new or already imported.
struct ImportTabView: View {
    @Bindable var model: ImporterModel
    var openSettings: (() -> Void)? = nil
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var showFolderPicker = false
    @State private var showConfirm = false
    @State private var showFilter = false
    @State private var showLog = false
    @State private var showHistory = false
    @State private var showCullImport = false

    /// The picked card folder, if the current source is one (the cull-and-import flow starts there).
    private var currentFolder: URL? { (model.currentSource as? FolderImportSource)?.root }
    @State private var previewID: String?
    @State private var splitFraction: CGFloat = 0.6

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !model.sources.isEmpty {
                    sourceBar
                }
                if let resume = model.pendingResume, !model.isImporting, resume.header.sourceID != model.currentSourceID {
                    Banner(kind: .warning, title: "Import interrupted",
                           message: "The import from \(resume.header.sourceName) stopped with \(resume.remaining(includingFailed: false).count) items to go. Connect it and tap Resume; items already imported are skipped.",
                           actionTitle: "Resume", action: { model.resume() })
                        .padding(.horizontal, Spacing.screen)
                        .padding(.bottom, Spacing.s)
                }
                if let message = model.message {
                    Banner(kind: .info, message: message, onDismiss: { model.message = nil })
                        .padding(.horizontal, Spacing.screen)
                        .padding(.bottom, Spacing.s)
                }
                if model.isImporting || model.summary != nil || (model.pendingResume != nil && model.pendingResume?.header.sourceID == model.currentSourceID) {
                    ImportStatusPanel(model: model)
                        .padding(.horizontal, Spacing.screen)
                        .padding(.bottom, Spacing.s)
                }
                content
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle(model.currentSource?.displayName ?? "Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                model.folderPicked(result)
            }
            .sheet(isPresented: $showConfirm) {
                ImportConfirmSheet(model: model) { model.startImport() }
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

    private func sourceSymbol(_ entry: ImportSourceEntry) -> String {
        switch entry.kindLabel {
        case "Folder": return "folder.fill"
        case "Card or drive": return "sdcard.fill"
        default: return "camera.fill"
        }
    }

    private var sourceBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                ForEach(model.sources) { entry in
                    let isOn = entry.id == model.currentSourceID
                    Button {
                        model.select(entry.id)
                    } label: {
                        Label(entry.name, systemImage: sourceSymbol(entry))
                            .font(.subheadline.weight(isOn ? .semibold : .regular))
                            .padding(.horizontal, Spacing.m)
                            .frame(minHeight: 36)
                            .foregroundStyle(isOn ? Color.white : Color.primary)
                            .background(isOn ? Color.accentColor : Color.dsFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isImporting)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.s)
        }
    }

    @ViewBuilder
    private var content: some View {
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
                           title: "Connect a card or camera",
                           message: "Plug in a USB-C card reader, or connect the camera with a cable and switch it on. It shows up here by itself.") {
                Button {
                    showFolderPicker = true
                } label: {
                    Label("Choose a folder…", systemImage: "folder")
                }
                .buttonStyle(.dsPrimary)
                if let name = model.rememberedFolderName {
                    Button("Open \u{201C}\(name)\u{201D} again") { model.useRememberedFolder() }
                        .buttonStyle(.dsSecondary)
                }
                Button {
                    showCullImport = true
                } label: {
                    Label("Cull and import…", systemImage: "rectangle.stack.badge.minus")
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
                EmptyStateView(symbol: "photo.on.rectangle",
                               title: model.items.isEmpty ? "No photos or videos here" : "Nothing matches the filter") {
                    if model.filter.notYetImported && !model.items.isEmpty {
                        Button("Show already imported too") { model.filter.notYetImported = false }
                            .buttonStyle(.dsSecondary)
                    }
                }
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
                Text(model.scanCounts.summary)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(2)
                    .contentTransition(.numericText())
                if let detail = scanDetail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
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

    private var bottomBar: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 1) {
                if model.isSelecting {
                    Text("\(model.selection.count) selected")
                        .font(.subheadline.weight(.semibold))
                    Text(ImportFormat.bytes(model.selectedBytes))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(model.isScanning ? "Still reading…" : "\(model.visible.count) items")
                        .font(.subheadline.weight(.semibold))
                    Text(model.isScanning ? "You can look and select meanwhile" : "Import all, or Select some first")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            Spacer(minLength: Spacing.s)
            if !model.isSelecting {
                Button {
                    showCullImport = true
                } label: {
                    Label("Cull and import", systemImage: "rectangle.stack.badge.minus")
                        .labelStyle(.iconOnly)
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                }
                .disabled(model.isImporting)
                .accessibilityLabel("Cull and import")
            }
            if model.isSelecting {
                Menu {
                    Button("Select all") { model.selectAll() }
                    Button("Select none") { model.selectNone() }
                } label: {
                    Image(systemName: "checklist")
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                }
                .accessibilityLabel("Selection")
            }
            Button {
                showConfirm = true
            } label: {
                Text(model.selection.isEmpty ? "Import all" : "Import \(model.selection.count)")
            }
            .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
            .disabled(model.isImporting || model.isScanning || model.visible.isEmpty)
        }
        .padding(.leading, Spacing.l)
        .padding(.trailing, Spacing.s)
        .padding(.vertical, Spacing.s)
        .dsFloatingBar()
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
        .dsReadableWidth()
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button { showFolderPicker = true } label: { Label("Choose a folder…", systemImage: "folder") }
                    .disabled(model.isImporting)
                Button { showCullImport = true } label: { Label("Cull and import…", systemImage: "rectangle.stack.badge.minus") }
                    .disabled(model.isImporting)
                Button { model.relist() } label: { Label("Read again", systemImage: "arrow.clockwise") }
                    .disabled(model.isImporting || model.currentSource == nil)
                Button { showHistory = true } label: { Label("Import history", systemImage: "clock.arrow.circlepath") }
                Section("Troubleshooting") {
                    Button { showLog = true } label: { Label("Import log", systemImage: "doc.text") }
                }
                if let openSettings {
                    Button(action: openSettings) { Label("Settings", systemImage: "gearshape") }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if !model.items.isEmpty {
                Button(model.isSelecting ? "Done" : "Select") {
                    model.isSelecting.toggle()
                    if !model.isSelecting { model.selectNone() }
                    model.selectionVersion += 1
                }
                .fontWeight(model.isSelecting ? .semibold : .regular)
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
