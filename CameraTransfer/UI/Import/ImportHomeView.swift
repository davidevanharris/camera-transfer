import SwiftUI

/// The Import tab: every way photos come in, in one list. What is connected right now comes first
/// (cards, cables and cameras that are connected, each with its battery where known), then the
/// person's cameras, then Browse Files. Every card or folder opens the same photo grid; each camera
/// opens its page with the battery pinned at the top. On wide layouts the list stays as a sidebar.
struct ImportHomeView: View {
    @Bindable var app: AppModel
    @SceneStorage("importRoute") private var storedRoute = ""
    @State private var restored = false
    @State private var showFolderPicker = false
    @State private var waitingForPickedSource = false
    @State private var showCameraDetails = false
    @State private var browseAfterHelp = false
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual
    @AppStorage(ImporterModel.deviceBrowsingKey) private var browsingDevices = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var importer: ImporterModel { app.importer }

    var body: some View {
        NavigationSplitView {
            List(selection: $app.importRoute) {
                if !browsingDevices && !SampleMode.isActive {
                    Section {
                        Button {
                            importer.startDeviceBrowsing()
                        } label: {
                            Label("Find Cards and Cameras on a Cable", systemImage: "cable.connector")
                                .frame(minHeight: HitTarget.minimum)
                        }
                    } footer: {
                        Text("iOS asks once whether this app may read a connected card or camera. After that they appear here by themselves.")
                    }
                }
                connectedSection
                Section {
                    ForEach(cameras) { camera in
                        NavigationLink(value: ImportRoute.camera(camera)) {
                            CameraCard(camera: camera, status: status(for: camera))
                        }
                    }
                } header: {
                    Text("Your Cameras")
                }
                Section {
                    Button {
                        showFolderPicker = true
                    } label: {
                        Label("Browse Files\u{2026}", systemImage: "folder")
                            .frame(minHeight: HitTarget.minimum)
                    }
                    .disabled(!importer.canOpenAnotherSource)
                    if let name = importer.rememberedFolderName, !importer.sources.contains(where: { $0.name == name }) {
                        Button {
                            importer.useRememberedFolder()
                            waitingForPickedSource = true
                        } label: {
                            Label("Open \u{201C}\(name)\u{201D} Again", systemImage: "clock.arrow.circlepath")
                                .frame(minHeight: HitTarget.minimum)
                        }
                        .disabled(!importer.canOpenAnotherSource)
                    }
                } footer: {
                    Text("A card reader or a camera on a cable appears at the top by itself. Anything in the Files app works too.")
                }
            }
            .navigationTitle("Import")
            .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 420)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        app.showSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        } detail: {
            detail
        }
        .sheet(item: $app.noCardSourceFor, onDismiss: {
            if browseAfterHelp {
                browseAfterHelp = false
                showFolderPicker = true
            }
        }) { camera in
            NoCardSourceSheet(camera: camera,
                              lookAgain: {
                                  app.noCardSourceFor = nil
                                  app.openImporter(for: camera)
                              },
                              browse: {
                                  browseAfterHelp = true
                                  app.noCardSourceFor = nil
                              },
                              cancel: { app.noCardSourceFor = nil })
        }
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            importer.folderPicked(result)
            waitingForPickedSource = true
        }
        .onAppear {
            importer.start()
            guard !restored else { return }
            restored = true
            if app.importRoute == nil, let route = ImportRoute(stored: storedRoute), isAvailable(route) {
                app.importRoute = route
            } else if app.importRoute == nil, sizeClass == .regular, !SampleMode.isActive {
                app.importRoute = importer.sources.first.map { .source($0.id) } ?? cameras.first.map(ImportRoute.camera)
            }
        }
        .onChange(of: app.importRoute) { _, route in
            storedRoute = route?.stored ?? ""
            if case .source(let id)? = route, id != importer.currentSourceID {
                importer.select(id)
            }
        }
        .onChange(of: importer.currentSourceID) { _, id in
            // A folder just picked (or opened again) opens straight away.
            if waitingForPickedSource, let id {
                waitingForPickedSource = false
                app.importRoute = .source(id)
            }
        }
    }

    // MARK: Sections

    /// Cameras with a live connection right now (Wi-Fi, or the Sony sending over FTP).
    private var connectedCameras: [CameraModel] {
        CameraModel.displayOrder.filter { camera in
            if let model = app.browsers[camera] { return model.isConnected || model.autoTransfer.isRunning }
            if camera.route == .ftpPush { return app.ftpController.connectedClients > 0 }
            return false
        }
    }

    /// The person's cameras that are not in "Connected".
    private var cameras: [CameraModel] {
        let connected = Set(connectedCameras)
        return CameraModel.displayOrder.filter { !connected.contains($0) }
    }

    @ViewBuilder
    private var connectedSection: some View {
        let live = connectedCameras
        if !importer.sources.isEmpty || !live.isEmpty {
            Section {
                ForEach(importer.sources) { entry in
                    NavigationLink(value: ImportRoute.source(entry.id)) {
                        ImportSourceRow(entry: entry,
                                        detail: entry.id == importer.currentSourceID ? sourceDetail : entry.kindLabel,
                                        nickname: importer.cardNames[entry.id])
                    }
                }
                ForEach(live) { camera in
                    NavigationLink(value: ImportRoute.camera(camera)) {
                        CameraCard(camera: camera, status: status(for: camera))
                    }
                }
            } header: {
                Text("Connected")
            }
        }
    }

    /// "46 new items" for the card that is open.
    private var sourceDetail: String {
        importer.isScanning && importer.scanCounts.found == 0
            ? "Finding photos\u{2026}"
            : importer.scanCounts.headline(isScanning: importer.isScanning)
    }

    private func status(for camera: CameraModel) -> CameraStatusSummary {
        _ = autoMode  // refresh when the mode changes
        return CameraStatusSummary.make(app: app, camera: camera)
    }

    private func isAvailable(_ route: ImportRoute) -> Bool {
        switch route {
        case .camera: return true
        case .source(let id): return importer.sources.contains { $0.id == id }
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch app.importRoute {
        case .source(let id)?:
            NavigationStack {
                if importer.sources.contains(where: { $0.id == id }) || importer.currentSourceID == id {
                    ImportTabView(model: importer, openCull: { app.selectedTab = .cull })
                } else {
                    EmptyStateView(symbol: "sdcard",
                                   title: "Not connected any more",
                                   message: "Connect the card or camera again, or choose another source.")
                }
            }
        case .camera(let camera)?:
            NavigationStack {
                CameraDestination(app: app, camera: camera)
            }
            .id(camera)
        case nil:
            EmptyStateView(symbol: "square.and.arrow.down",
                           title: "Import photos",
                           message: "Connect a card reader or a camera, or choose one of your cameras.")
        }
    }
}

/// One card, cable-connected camera or folder in the Import list.
struct ImportSourceRow: View {
    let entry: ImportSourceEntry
    let detail: String
    /// The card's name in this app, when it has one (its own name then shows below).
    var nickname: String? = nil

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(nickname ?? entry.name).font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(nickname == nil ? detail : "\(entry.name) \u{00B7} \(detail)")
                    .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch entry.kindLabel {
        case "Folder": return "folder"
        case "Card or drive": return "sdcard"
        default: return "camera"
        }
    }
}

/// "Import from the card or USB" found nothing: what to connect, per camera, and Browse Files.
struct NoCardSourceSheet: View {
    let camera: CameraModel
    let lookAgain: () -> Void
    let browse: () -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    Label("No card or camera found", systemImage: "cable.connector.slash")
                        .font(.headline)
                    Text(CardImportRouting.noneFoundMessage(camera: camera))
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Look Again", action: lookAgain)
                        .buttonStyle(.dsPrimary)
                    Button("Browse Files\u{2026}", action: browse)
                        .buttonStyle(.dsSecondary)
                }
                .padding(Spacing.screen)
            }
            .navigationTitle("Import from Card or USB")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancel)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
