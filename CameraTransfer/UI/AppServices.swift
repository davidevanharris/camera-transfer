import SwiftUI

/// What every window of the app shares: the cameras' models, the importer, the FTP server, RAW pairing and
/// the DJI remote. Made once for the app, so a second iPad window never starts a second importer or FTP
/// server, and work started in one window shows in the other.
///
/// What each window shows (its tab, its sheets, its navigation, its selection) is NOT here: that is the
/// window's own `AppModel`, so opening Settings in one window no longer opens it in every window.
@MainActor
final class AppServices {
    /// The app's one set, made the first time a window asks for it.
    static let shared = AppServices()

    let browsers: [CameraModel: CameraBrowserViewModel]
    let ftpController: FTPServerController
    let rawPairingModel: RawPairingViewModel
    let importer: ImporterModel
    let djiRemote: DJIRemoteController
    /// The once-per-launch start-up (finishing downloads, the one-time check) has run, in any window.
    var startedUp = false

    /// The windows' own models, weakly: a window that closed (or a model SwiftUI made and threw away)
    /// drops out by itself.
    private var windows: [WeakWindow] = []

    private struct WeakWindow {
        weak var model: AppModel?
    }

    /// `makeCameras` false: no camera models (unit tests of the per-window split).
    init(makeCameras: Bool = true) {
        ftpController = FTPServerController()
        rawPairingModel = RawPairingViewModel()
        djiRemote = DJIRemoteController.shared
        var browsers: [CameraModel: CameraBrowserViewModel] = [:]
        if makeCameras {
            for camera in CameraModel.wifiCameras {
                browsers[camera] = CameraBrowserViewModel(camera: camera)
            }
        }
        self.browsers = browsers
        importer = ImporterModel()
        // Auto-Transfer never tries the camera's Wi-Fi while no window shows the Import tab (or every
        // window that does has Settings over it).
        for model in browsers.values {
            model.isOnScreen = { [weak self] in self?.anyWindowShowsImport ?? false }
        }
        guard makeCameras else { return }
        // A camera network left joined by an earlier run (closed mid-transfer) is forgotten now.
        CameraNetworkKeeper.shared.forgetLeftovers()
        Task { await CameraNetworkKeeper.shared.forgetEveryLeftover() }
    }

    /// A window's model joins (from `AppModel.init`).
    func register(_ window: AppModel) {
        windows.removeAll { $0.model == nil }
        windows.append(WeakWindow(model: window))
    }

    /// The windows still open.
    var openWindows: [AppModel] { windows.compactMap(\.model) }

    /// Some window shows the Import tab with no Settings sheet over it.
    var anyWindowShowsImport: Bool {
        openWindows.contains { $0.selectedTab == .importer && !$0.showSettings }
    }
}
