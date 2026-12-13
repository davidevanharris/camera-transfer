import SwiftUI
import Observation

enum AppTab: String, Hashable, CaseIterable {
    case cameras, importer, library, cull

    var title: String {
        switch self {
        case .cameras: return "Cameras"
        case .importer: return "Import"
        case .library: return "Library"
        case .cull: return "Cull"
        }
    }

    var symbol: String {
        switch self {
        case .cameras: return "camera"
        case .importer: return "square.and.arrow.down"
        case .library: return "photo.on.rectangle"
        case .cull: return "rectangle.stack.badge.minus"
        }
    }

    /// The tab to show for a stored value (from scene storage); unknown or retired values, such as
    /// the old Settings tab, fall back to Cameras.
    static func restored(from stored: String?) -> AppTab {
        stored.flatMap(AppTab.init(rawValue:)) ?? .cameras
    }
}

/// Owns every camera's view model for the lifetime of the app, so leaving a camera's screen never
/// tears down an armed auto-transfer, a running FTP server, or an import in progress.
@MainActor
@Observable
final class AppModel {
    let browsers: [CameraModel: CameraBrowserViewModel]
    let ftpController: FTPServerController
    let libraryModel: LibraryViewModel
    let rawPairingModel: RawPairingViewModel
    let importer: ImporterModel
    var selectedTab: AppTab = .cameras
    /// Settings is a sheet (from the Cameras and Library toolbars) with its own navigation path.
    var showSettings = false
    var settingsPath: [SettingsRoute] = []
    /// DJI's official Bluetooth remote (R SDK); shared so a future Apple Watch target can use it too.
    let djiRemote: DJIRemoteController

    init() {
        ftpController = FTPServerController()
        libraryModel = LibraryViewModel()
        rawPairingModel = RawPairingViewModel()
        djiRemote = DJIRemoteController.shared
        var browsers: [CameraModel: CameraBrowserViewModel] = [:]
        for camera in CameraModel.wifiCameras {
            browsers[camera] = CameraBrowserViewModel(camera: camera)
        }
        self.browsers = browsers
        importer = ImporterModel()
    }

    func openImporter() {
        selectedTab = .importer
    }

    /// Wi-Fi camera models in Cameras-tab order.
    var orderedBrowsers: [CameraBrowserViewModel] {
        CameraModel.wifiCameras.compactMap { browsers[$0] }
    }

    // MARK: App lifecycle

    func appBecameActive() {
        PhoneBatteryMonitor.shared.refresh()
        for model in orderedBrowsers {
            model.appBecameActive()
        }
        ftpController.evaluatePolicy()
    }

    func appEnteredBackground() {
        for model in orderedBrowsers {
            model.autoTransfer.stopAfterCurrentFile()
        }
    }

    func autoModeChanged(from oldMode: AutoTransferMode, to newMode: AutoTransferMode) {
        if newMode == .manual {
            // Disarm: forget the baselines and stop polling.
            LibraryStore.shared.clearBaselines()
            for model in orderedBrowsers {
                model.autoTransfer.stop("Auto-transfer turned off.")
            }
        } else if oldMode == .manual {
            // Arm: the next camera listing records which photos already exist.
            LibraryStore.shared.clearBaselines()
            let browsers = orderedBrowsers
            Task {
                _ = await PhotoExporter.requestAddOnlyAccess()
                for model in browsers {
                    model.appBecameActive()
                }
            }
        }
        ftpController.evaluatePolicy()
    }

    // MARK: Status for the Cameras list

    func status(for camera: CameraModel) -> String? {
        if let model = browsers[camera] {
            var text = CameraStatusText.browser(model, mode: AutoTransferSettings.mode(), importing: nil)
            if camera == .djiAction6, djiRemote.phase == .connected {
                text = [text, "remote connected"].compactMap { $0 }.joined(separator: ", ")
            }
            return text
        }
        if camera.route == .ftpPush {
            return CameraStatusText.ftp(ftpController)
        }
        return camera.route == .cardOrUSB ? importer.statusLine : nil
    }
}

enum CameraStatusText {
    @MainActor
    static func browser(_ model: CameraBrowserViewModel, mode: AutoTransferMode, importing: ImporterModel?) -> String? {
        var parts: [String] = []
        switch model.connection {
        case .connected: parts.append("Connected")
        case .connecting: parts.append("Connecting...")
        case .needsManualJoin: parts.append("Join the camera's Wi-Fi")
        case .failed: parts.append("Not connected")
        case .idle: break
        }
        if model.isDownloading {
            parts.append("downloading \(model.completedCount)/\(model.totalCount)")
        }
        if model.autoTransfer.isRunning {
            parts.append("auto-transfer running")
        } else if mode != .manual {
            parts.append("auto-transfer armed")
        }
        if model.autoTransfer.transferredCount > 0 {
            parts.append("\(model.autoTransfer.transferredCount) sent to Photos")
        }
        if let importing, let text = importing.statusLine {
            parts.append(text)
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    @MainActor
    static func ftp(_ controller: FTPServerController) -> String? {
        var parts: [String] = []
        if controller.isRunning {
            parts.append("FTP server running")
        } else if controller.pausedReason != nil {
            parts.append("FTP server paused")
        }
        if controller.receivedCount > 0 {
            parts.append("\(controller.receivedCount) received")
        }
        if controller.photosAdded > 0 {
            parts.append("\(controller.photosAdded) sent to Photos")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
