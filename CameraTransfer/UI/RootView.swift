import SwiftUI

/// Tabs: Cameras, Import, Library, Cull. Settings opens as a sheet from the Cameras and Library
/// toolbars (it is rarely needed, so it does not take a tab). On iPad (iOS 18 and later) the tab bar
/// can become a sidebar. The selected tab is kept per scene across backgrounding and relaunch.
@MainActor
struct RootView: View {
    @State private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual
    @SceneStorage("selectedTab") private var storedTab = AppTab.cameras.rawValue
    @State private var restoredTab = false

    init(app: AppModel? = nil) {
        _app = State(initialValue: app ?? AppModel())
    }

    var body: some View {
        tabs
            .sheet(isPresented: $app.showSettings) {
                SettingsSheet(app: app)
            }
            .onAppear {
                guard !restoredTab else { return }
                restoredTab = true
                if !SampleMode.isActive {
                    app.selectedTab = AppTab.restored(from: storedTab)
                }
            }
            .onChange(of: app.selectedTab) { _, tab in
                storedTab = tab.rawValue
            }
            .onChange(of: scenePhase) { _, phase in
                guard !SampleMode.isActive else { return }
                switch phase {
                case .active:
                    app.appBecameActive()
                case .background:
                    app.appEnteredBackground()
                default:
                    break
                }
            }
            .onChange(of: autoMode) { oldMode, newMode in
                guard !SampleMode.isActive else { return }
                app.autoModeChanged(from: oldMode, to: newMode)
            }
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $app.selectedTab) {
                Tab(AppTab.cameras.title, systemImage: AppTab.cameras.symbol, value: AppTab.cameras) {
                    camerasTab
                }
                Tab(AppTab.importer.title, systemImage: AppTab.importer.symbol, value: AppTab.importer) {
                    importTab
                }
                Tab(AppTab.library.title, systemImage: AppTab.library.symbol, value: AppTab.library) {
                    libraryTab
                }
                Tab(AppTab.cull.title, systemImage: AppTab.cull.symbol, value: AppTab.cull) {
                    cullTab
                }
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: $app.selectedTab) {
                camerasTab
                    .tabItem { Label(AppTab.cameras.title, systemImage: AppTab.cameras.symbol) }
                    .tag(AppTab.cameras)
                importTab
                    .tabItem { Label(AppTab.importer.title, systemImage: AppTab.importer.symbol) }
                    .tag(AppTab.importer)
                libraryTab
                    .tabItem { Label(AppTab.library.title, systemImage: AppTab.library.symbol) }
                    .tag(AppTab.library)
                cullTab
                    .tabItem { Label(AppTab.cull.title, systemImage: AppTab.cull.symbol) }
                    .tag(AppTab.cull)
            }
        }
    }

    private var camerasTab: some View {
        CamerasView(app: app)
    }

    private var importTab: some View {
        ImportTabView(model: app.importer, openSettings: { app.showSettings = true })
    }

    private var libraryTab: some View {
        NavigationStack {
            LibraryView(model: app.libraryModel,
                        refreshToken: app.ftpController.lastReceivedAt,
                        rawPairing: app.rawPairingModel,
                        cameras: app.orderedBrowsers,
                        openSettings: { app.showSettings = true })
        }
    }

    private var cullTab: some View {
        CullRootView()
    }
}

/// Settings in a sheet with its own navigation and a Done button.
@MainActor
struct SettingsSheet: View {
    @Bindable var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $app.settingsPath) {
            SettingsView(app: app)
                .navigationDestination(for: SettingsRoute.self) { route in
                    route.destination(app: app)
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// The Cameras tab: one card per camera; selecting one opens its page. On iPad the list stays as a
/// sidebar beside the camera page.
@MainActor
struct CamerasView: View {
    let app: AppModel
    @State private var selection: CameraModel?
    @State private var restored = false
    @AppStorage(SettingsKey.lastOpenedCamera) private var lastOpened = ""
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    ForEach(CameraModel.displayOrder) { camera in
                        NavigationLink(value: camera) {
                            CameraCard(camera: camera, status: status(for: camera))
                        }
                    }
                }
                Section {
                    Button {
                        app.openImporter()
                    } label: {
                        NavigationRowLabel(title: "Import from a card or USB",
                                           subtitle: "Any camera's memory card, or a camera on a cable",
                                           symbol: "sdcard.fill")
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Cameras")
            .navigationSplitViewColumnWidth(min: 320, ideal: 360, max: 420)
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
            if let camera = selection {
                NavigationStack {
                    CameraDestination(app: app, camera: camera)
                        .cameraStatusHeader(app: app, camera: camera)
                }
                .id(camera)
            } else {
                EmptyStateView(symbol: "camera",
                               title: "Choose a camera",
                               message: "Pick a camera from the list to connect to it and see its photos.")
            }
        }
        .onAppear {
            // Reopen the camera that was open last, once per launch (on iPad, or the first camera).
            guard !restored else { return }
            restored = true
            if let camera = CameraModel(rawValue: lastOpened) {
                selection = camera
            } else if sizeClass == .regular && !SampleMode.isActive {
                selection = CameraModel.displayOrder.first
            }
        }
        .onChange(of: selection) { _, camera in
            if let camera {
                lastOpened = camera.rawValue
            }
        }
    }

    private func status(for camera: CameraModel) -> CameraStatusSummary {
        _ = autoMode  // refresh when the mode changes
        return CameraStatusSummary.make(app: app, camera: camera)
    }
}

/// The page of each camera.
@MainActor
struct CameraDestination: View {
    let app: AppModel
    let camera: CameraModel

    var body: some View {
        switch camera.route {
        case .ricohWiFi, .olympusWiFi:
            if let model = app.browsers[camera] {
                CameraBrowserView(model: model, openImporter: { app.openImporter() })
            }
        case .djiWiFi:
            if let model = app.browsers[camera] {
                CameraBrowserView(model: model, openImporter: { app.openImporter() }, djiRemote: app.djiRemote)
            }
        case .ftpPush:
            SonyFTPView(controller: app.ftpController)
        case .cardOrUSB:
            CardOnlyCameraView(camera: camera, openImporter: { app.openImporter() })
        }
    }
}
