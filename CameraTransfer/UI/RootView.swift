import SwiftUI

@MainActor
struct RootView: View {
    @State private var app: AppModel

    init(app: AppModel? = nil) {
        _app = State(initialValue: app ?? AppModel())
    }
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual

    var body: some View {
        TabView(selection: $app.selectedTab) {
            CamerasView(app: app)
                .tabItem { Label("Cameras", systemImage: "camera") }
                .tag(AppTab.cameras)

            ImportTabView(model: app.importer)
                .tabItem { Label("Import", systemImage: "sdcard") }
                .tag(AppTab.importer)

            NavigationStack {
                LibraryView(model: app.libraryModel,
                            refreshToken: app.ftpController.lastReceivedAt,
                            rawPairing: app.rawPairingModel,
                            cameras: app.orderedBrowsers)
            }
            .tabItem { Label("Library", systemImage: "photo.stack") }
            .tag(AppTab.library)

            CullRootView()
                .tabItem { Label("Cull", systemImage: "camera.aperture") }
                .tag(AppTab.cull)

            NavigationStack {
                SettingsView(ftpController: app.ftpController, importer: app.importer)
            }
            .tabItem { Label("Settings", systemImage: "gearshape") }
            .tag(AppTab.settings)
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
}

/// The Cameras tab: one row per camera; tapping opens that camera's screen.
@MainActor
struct CamerasView: View {
    let app: AppModel
    @State private var path: [CameraModel] = []
    @State private var restored = false
    @AppStorage(SettingsKey.lastOpenedCamera) private var lastOpened = ""
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual

    var body: some View {
        NavigationStack(path: $path) {
            List(CameraModel.displayOrder) { camera in
                NavigationLink(value: camera) {
                    CameraRow(camera: camera, status: status(for: camera))
                }
            }
            .navigationTitle("Cameras")
            .navigationDestination(for: CameraModel.self) { camera in
                CameraDestination(app: app, camera: camera)
                    .cameraStatusHeader(app: app, camera: camera)
            }
        }
        .onAppear {
            // Reopen the camera that was open last, once per launch.
            guard !restored else { return }
            restored = true
            if path.isEmpty, let camera = CameraModel(rawValue: lastOpened) {
                path = [camera]
            }
        }
        .onChange(of: path) { _, newPath in
            if let camera = newPath.last {
                lastOpened = camera.rawValue
            }
        }
    }

    private func status(for camera: CameraModel) -> String? {
        _ = autoMode  // refresh when the mode changes
        return app.status(for: camera)
    }
}

struct CameraRow: View {
    let camera: CameraModel
    let status: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: camera.systemImage)
                .font(.title3)
                .frame(width: 30)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(camera.displayName).font(.body.weight(.semibold))
                Text(camera.connectionSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let status {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }
            Spacer(minLength: 8)
            CameraBatteryBadge(camera: camera)
        }
        .padding(.vertical, 2)
    }
}

/// The existing screen of each camera.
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
