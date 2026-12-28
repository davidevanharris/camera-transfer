import SwiftUI

/// Five tabs: Home (a dashboard of what is going on, and the way to every other place), Import (cards,
/// cables and cameras in one list), Cull, In This App (what is kept in this app
/// but not in Photos, import history, RAW catch-up) and Learn (tips from your photos, camera guides,
/// manuals). Settings opens as a sheet from each tab root's More menu. On iPad the tabs stay in the tab
/// bar at the top: no tab sidebar, so the only sidebar button on screen is the Import or Cull list's own
/// (it shows and hides that list). The selected tab is kept per scene across backgrounding and relaunch.
@MainActor
struct RootView: View {
    @State private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual
    @SceneStorage("selectedTab") private var storedTab = AppTab.home.rawValue
    @State private var restoredTab = false

    init(app: AppModel? = nil) {
        _app = State(initialValue: app ?? RootView.launchModel)
    }

    /// The app's one model, made the first time it is asked for. SwiftUI may run this initializer again when the scene
    /// is rebuilt; a new `AppModel` each time (cameras, importer, FTP controller) was thrown away at once, but its
    /// initializer had already run.
    private static let launchModel = AppModel()

    var body: some View {
        tabs
            .sheet(isPresented: $app.showSettings) {
                SettingsSheet(app: app)
            }
            .onAppear {
                guard !restoredTab else { return }
                restoredTab = true
                if !SampleMode.isActive, !ShellRouter.shared.routedThisRun {
                    // Every launch opens Home, the dashboard (stored too, so becoming active keeps it).
                    storedTab = AppTab.home.rawValue
                    app.selectedTab = .home
                } else if LearnTabRoot.sampleVariant != nil {
                    // Screenshot mode with `-SampleLearnTab full|empty`: the Learn tab on sample data.
                    app.selectedTab = .learn
                }
            }
            .onChange(of: app.selectedTab) { _, tab in
                storedTab = tab.rawValue
            }
            // A PDF opened in this app from Safari or Files: a camera manual for Learn. The tab is stored
            // at once, so becoming active right after does not move back to the tab shown before.
            .onOpenURL { url in
                // A results file from another device (AirDrop, Files): merged, then said in words.
                if !SampleMode.isActive, ResultsManualShare.isResultsFile(url) {
                    Task { @MainActor in
                        let outcome = await ResultsManualShare.open(url, engine: ResultsLocalEngine.shared)
                        app.notice = AppModel.Notice(title: ResultsSyncWording.importTitle, message: outcome.message)
                    }
                    return
                }
                guard !SampleMode.isActive, app.openManualPDF(url) else { return }
                storedTab = AppTab.learn.rawValue
            }
            .onChange(of: scenePhase) { _, phase in
                guard !SampleMode.isActive else { return }
                switch phase {
                case .active:
                    // Coming back never moves you to another tab: the stored tab wins.
                    let stored = AppTab.restored(from: storedTab)
                    if app.selectedTab != stored { app.selectedTab = stored }
                    app.appBecameActive()
                case .background:
                    storedTab = app.selectedTab.rawValue
                    app.appEnteredBackground()
                default:
                    break
                }
            }
            .task { await app.startUp() }
            .alert(app.notice?.title ?? "", isPresented: Binding(get: { app.notice != nil },
                                                                 set: { if !$0 { app.notice = nil } }),
                   presenting: app.notice) { notice in
                if !notice.addFiles.isEmpty {
                    Button("Add Them Now") { app.addRepairFiles(notice) }
                    Button("Show Them") { app.showRepairFiles(notice) }
                    Button("Not Now", role: .cancel) {}
                } else {
                    Button("OK", role: .cancel) {}
                }
            } message: { notice in
                Text(notice.message)
            }
            .onChange(of: autoMode) { oldMode, newMode in
                guard !SampleMode.isActive else { return }
                app.autoModeChanged(from: oldMode, to: newMode)
            }
            // App shell (UI/Shell): activity pill, Undo, welcome, What's new, shortcuts, appearance.
            .shellRoot(app: app)
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $app.selectedTab) {
                Tab(AppTab.home.title, systemImage: AppTab.home.symbol, value: AppTab.home) {
                    homeTab
                }
                Tab(AppTab.importer.title, systemImage: AppTab.importer.symbol, value: AppTab.importer) {
                    importTab
                }
                Tab(AppTab.cull.title, systemImage: AppTab.cull.symbol, value: AppTab.cull) {
                    cullTab
                }
                Tab(AppTab.onDevice.title, systemImage: AppTab.onDevice.symbol, value: AppTab.onDevice) {
                    onDeviceTab
                }
                Tab(AppTab.learn.title, systemImage: AppTab.learn.symbol, value: AppTab.learn) {
                    learnTab
                }
            }
            // Not .sidebarAdaptable: its sidebar button sat beside the list's own, two look-alike buttons
            // with different effects. Five tabs fit the tab bar; the list's button is the one that matters.
            .tabViewStyle(.tabBarOnly)
        } else {
            TabView(selection: $app.selectedTab) {
                homeTab
                    .tabItem { Label(AppTab.home.title, systemImage: AppTab.home.symbol) }
                    .tag(AppTab.home)
                importTab
                    .tabItem { Label(AppTab.importer.title, systemImage: AppTab.importer.symbol) }
                    .tag(AppTab.importer)
                cullTab
                    .tabItem { Label(AppTab.cull.title, systemImage: AppTab.cull.symbol) }
                    .tag(AppTab.cull)
                onDeviceTab
                    .tabItem { Label(AppTab.onDevice.title, systemImage: AppTab.onDevice.symbol) }
                    .tag(AppTab.onDevice)
                learnTab
                    .tabItem { Label(AppTab.learn.title, systemImage: AppTab.learn.symbol) }
                    .tag(AppTab.learn)
            }
        }
    }

    private var homeTab: some View {
        HomeView(app: app)
            .shellAccessory(app: app, tab: .home)
    }

    private var importTab: some View {
        ImportHomeView(app: app)
            .shellAccessory(app: app, tab: .importer)
    }

    private var onDeviceTab: some View {
        NavigationStack {
            LibraryView(model: app.libraryModel,
                        refreshToken: app.ftpController.lastReceivedAt,
                        rawPairing: app.rawPairingModel,
                        cameras: app.orderedBrowsers,
                        importer: app.importer,
                        openSettings: { app.showSettings = true },
                        openImport: { app.selectedTab = .importer },
                        app: app)
        }
        .shellAccessory(app: app, tab: .onDevice,
                        immersive: ShellAccessoryPolicy.isImmersive(tab: .onDevice,
                                                                    librarySelecting: app.libraryModel.isSelecting))
    }

    /// Learn as a tab root: its own navigation stack (inside `LearnTabRoot`) and the root More menu.
    private var learnTab: some View {
        LearnTabRoot(app: app)
            .shellAccessory(app: app, tab: .learn)
    }

    private var cullTab: some View {
        CullRootView(importer: app.importer, openSettings: { app.showSettings = true }, session: app.sampleCullSession, app: app)
            .shellAccessory(app: app, tab: .cull)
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
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } }
                        }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        CloseButton { dismiss() }
                    }
                }
        }
        // Undo for settings changes shows inside the sheet, above its content; the pages in the stack lay
        // out above it (`ShellStackInset`: the SwiftUI inset alone does not reach them).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            UndoBanner(center: .shared).padding(.bottom, Spacing.s)
                .background { ShellStackInset(reserves: UndoCenter.shared.current != nil).accessibilityHidden(true) }
        }
    }
}

private struct OpenCameraFirmwareKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    /// Opens the camera's Firmware sheet (set by the camera page's host).
    var openCameraFirmware: (() -> Void)? {
        get { self[OpenCameraFirmwareKey.self] }
        set { self[OpenCameraFirmwareKey.self] = newValue }
    }
}

/// The page of each camera, with its status line (connection and battery) pinned at the top.
@MainActor
struct CameraDestination: View {
    let app: AppModel
    let camera: CameraModel
    /// The connection and auto-transfer sheet of a Wi-Fi camera (opened from the status line).
    @State private var showDetails = false
    @State private var showFirmware = false

    var body: some View {
        page
            .cameraStatusHeader(app: app, camera: camera,
                                onDetails: CameraDestination.offersDetails(app.browsers[camera]) ? { showDetails = true } : nil)
            // Pages with their own More menu put Firmware in it (one "…" on screen); the others get it here.
            .environment(\.openCameraFirmware, { showFirmware = true })
            .toolbar {
                if camera.route == .cardOrUSB {
                    ToolbarItem(placement: .secondaryAction) {
                        Button { showFirmware = true } label: { Label("Firmware", systemImage: "cpu") }
                    }
                }
            }
            .sheet(isPresented: $showFirmware) {
                NavigationStack {
                    Form { FirmwareSection(camera: camera) }
                        .navigationTitle("Firmware")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { CloseButton { showFirmware = false } }
                        }
                }
            }
    }

    /// The details sheet repeats the connection and auto-transfer cards, which the page itself shows
    /// while not connected: offered only once connected (then the photos fill the page), so an error
    /// is never on screen twice.
    static func offersDetails(_ model: CameraBrowserViewModel?) -> Bool {
        model?.isConnected ?? false
    }

    @ViewBuilder
    private var page: some View {
        switch camera.route {
        case .ricohWiFi, .olympusWiFi:
            if let model = app.browsers[camera] {
                CameraBrowserView(model: model, openImporter: { app.openImporter(for: camera) }, showDetails: $showDetails)
            }
        case .djiWiFi:
            if let model = app.browsers[camera] {
                CameraBrowserView(model: model, openImporter: { app.openImporter(for: camera) }, djiRemote: app.djiRemote, showDetails: $showDetails)
            }
        case .ftpPush:
            SonyFTPView(controller: app.ftpController)
        case .cardOrUSB:
            CardOnlyCameraView(camera: camera, openImporter: { app.openImporter(for: camera) })
        }
    }
}
