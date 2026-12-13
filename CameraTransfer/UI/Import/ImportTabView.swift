import SwiftUI

/// The Import tab: opens straight to the detected card(s) or camera(s).
struct ImportTabView: View {
    @Bindable var model: ImporterModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var showFolderPicker = false
    @State private var showConfirm = false
    @State private var showFilter = false
    @State private var showLog = false
    @State private var previewID: String?
    @State private var splitFraction: CGFloat = 0.55

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sourceBar
                if let message = model.message {
                    Text(message)
                        .font(.footnote)
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.yellow.opacity(0.15))
                        .onTapGesture { model.message = nil }
                }
                if model.isImporting || model.summary != nil || model.pendingResume?.header.sourceID == model.currentSourceID && model.pendingResume != nil {
                    ImportStatusPanel(model: model)
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                }
                content
            }
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                model.folderPicked(result)
            }
            .sheet(isPresented: $showConfirm) {
                ImportConfirmSheet(model: model) { model.startImport() }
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
        .onAppear { model.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.appBecameActive() }
        }
    }

    private struct PreviewTarget: Identifiable {
        let id: String
    }

    // MARK: Pieces

    private var sourceBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.sources) { entry in
                    Button {
                        model.select(entry.id)
                    } label: {
                        Label("\(entry.name)", systemImage: entry.kindLabel == "Folder" ? "folder" : (entry.kindLabel == "Card or drive" ? "sdcard" : "camera"))
                            .font(.subheadline)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(entry.id == model.currentSourceID ? Color.accentColor.opacity(0.2) : Color(.secondarySystemBackground),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isImporting)
                }
                Button {
                    showFolderPicker = true
                } label: {
                    Label("Choose folder...", systemImage: "folder.badge.plus").font(.subheadline)
                }
                .disabled(model.isImporting)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .noSource:
            emptyState
        case .listing(let text):
            VStack(spacing: 12) {
                ProgressView()
                Text(text).font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .browsing, .importing, .finished:
            browser
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("Connect a card or camera", systemImage: "sdcard").font(.title3.bold())
                Text("Put the memory card in a USB-C card reader and plug it into this iPhone or iPad, or connect the camera with a USB-C cable and switch it on (set its USB mode to storage / MTP / PTP if it asks). It appears above automatically.")
                Text("Nothing shows up? Use Choose folder... and pick the card (or its DCIM folder) in the Files picker: anything that appears in Files works.")
                    .foregroundStyle(.secondary)
                if let name = model.rememberedFolderName {
                    Button("Use \"\(name)\" again") { model.useRememberedFolder() }
                        .buttonStyle(.bordered)
                }
                if !model.deviceAuthorization.isEmpty {
                    Text("Access to connected cameras: \(model.deviceAuthorization)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .padding()
        }
    }

    @ViewBuilder
    private var browser: some View {
        VStack(spacing: 0) {
            infoBar
            if model.visible.isEmpty {
                VStack(spacing: 8) {
                    Text(model.items.isEmpty ? "No photos or videos on this source." : "Nothing matches the filter.")
                    if model.filter.notYetImported && !model.items.isEmpty {
                        Button("Show already imported too") { model.filter.notYetImported = false }
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sizeClass == .regular {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        ImportGridView(model: model) { id in model.focusedID = id }
                            .frame(width: geometry.size.width * splitFraction)
                        Rectangle()
                            .fill(Color(.separator))
                            .frame(width: 6)
                            .overlay(Capsule().fill(Color.secondary).frame(width: 3, height: 36))
                            .contentShape(Rectangle().inset(by: -10))
                            .gesture(DragGesture().onChanged { value in
                                let fraction = (geometry.size.width * splitFraction + value.translation.width) / geometry.size.width
                                splitFraction = min(0.8, max(0.25, fraction))
                            })
                            .accessibilityLabel("Resize")
                        previewPane
                            .frame(maxWidth: .infinity)
                    }
                }
            } else {
                ImportGridView(model: model) { id in previewID = id }
            }
            bottomBar
        }
    }

    @ViewBuilder
    private var previewPane: some View {
        if let id = model.focusedID ?? model.visible.first?.id, let item = model.item(id) {
            VStack(spacing: 0) {
                ImportPreviewImage(model: model, item: item)
                    .background(Color.black)
                    .onTapGesture(count: 2) { previewID = id }
                ImportInspectorView(model: model, item: item)
                    .frame(height: 260)
            }
        } else {
            Text("Select a photo to preview it.").foregroundStyle(.secondary)
        }
    }

    private var infoBar: some View {
        HStack {
            Text("\(model.visible.count) shown\(model.items.count != model.visible.count ? " of \(model.items.count)" : "")")
            if let progress = model.enrichProgress {
                Text("reading dates \(progress.done)/\(progress.total)")
            }
            if let index = model.libraryIndexProgress, index.total > 0 {
                Text("indexing Photos \(index.done)/\(index.total)")
            }
            Spacer()
            Button {
                showFilter = true
            } label: {
                Label("Filter", systemImage: model.filter == ImportFilter() ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal)
        .padding(.vertical, 4)
    }

    private var bottomBar: some View {
        HStack {
            if model.isSelecting {
                Text("\(model.selection.count) selected, \(ImportFormat.bytes(model.selectedBytes))")
                    .font(.footnote.monospacedDigit())
                Spacer()
                Menu("Select") {
                    Button("All") { model.selectAll() }
                    Button("None") { model.selectNone() }
                }
            } else {
                Text("Tap Select to choose, or import everything shown.")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
            }
            Button {
                showConfirm = true
            } label: {
                Label(model.selection.isEmpty ? "Import all" : "Import \(model.selection.count)", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isImporting || model.visible.isEmpty)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button { model.relist() } label: { Label("Read again", systemImage: "arrow.clockwise") }
                    .disabled(model.isImporting || model.currentSource == nil)
                Button { showLog = true } label: { Label("Import log", systemImage: "doc.text") }
                ShareLink(item: DiagnosticsInfo.shareText(title: "Import log", lines: ImportLog.shared.lines())) {
                    Label("Share import log", systemImage: "square.and.arrow.up")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if model.phase == .browsing || model.phase == .finished {
                Button(model.isSelecting ? "Done" : "Select") {
                    model.isSelecting.toggle()
                    if !model.isSelecting { model.selectNone() }
                    model.selectionVersion += 1
                }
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
