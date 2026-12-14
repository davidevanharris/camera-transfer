import SwiftUI
import Observation

/// Three tabs, named for what people do there: Import (every way photos come in), Cull, and the
/// place for what is kept in this app but not in Photos ("On iPhone" / "On iPad", the way the Files
/// app names this device's storage; "Library" would collide with Photos' own Library).
enum AppTab: String, Hashable, CaseIterable {
    case importer
    case cull
    /// Raw value kept from the old Library tab so a stored selection carries over.
    case onDevice = "library"

    var title: String {
        switch self {
        case .importer: return "Import"
        case .cull: return "Cull"
        case .onDevice: return AppTab.onDeviceTitle(device: AppIdentity.deviceWord)
        }
    }

    /// Pure, for tests: "On iPhone" or "On iPad".
    static func onDeviceTitle(device: String) -> String {
        "On \(device)"
    }

    var symbol: String {
        switch self {
        case .importer: return "square.and.arrow.down"
        case .cull: return "rectangle.stack.badge.minus"
        case .onDevice: return AppIdentity.deviceWord == "iPad" ? "ipad" : "iphone"
        }
    }

    /// The tab to show for a stored value (from scene storage). The retired Cameras tab is now part of
    /// Import; unknown values (such as the old Settings tab) fall back to Import.
    static func restored(from stored: String?) -> AppTab {
        if stored == "cameras" { return .importer }
        return stored.flatMap(AppTab.init(rawValue:)) ?? .importer
    }
}

/// What the Import tab shows: a connected card or folder (by source id), or one of the cameras.
enum ImportRoute: Hashable {
    case source(String)
    case camera(CameraModel)

    /// For scene storage: "source:<id>" or "camera:<raw value>".
    var stored: String {
        switch self {
        case .source(let id): return "source:" + id
        case .camera(let camera): return "camera:" + camera.rawValue
        }
    }

    init?(stored: String) {
        if stored.hasPrefix("source:") {
            self = .source(String(stored.dropFirst("source:".count)))
        } else if stored.hasPrefix("camera:"), let camera = CameraModel(rawValue: String(stored.dropFirst("camera:".count))) {
            self = .camera(camera)
        } else {
            return nil
        }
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
    var selectedTab: AppTab = .importer
    /// Screenshot mode only: a culling session with sample bursts for the Cull tab.
    var sampleCullSession: CullSessionModel?
    /// What the Import tab shows (nil: the list of sources and cameras).
    var importRoute: ImportRoute?
    /// Settings is a sheet (a gear on each tab's root screen) with its own navigation path.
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

    /// Opens the Import tab at the current card or folder, or at the list of sources.
    func openImporter() {
        selectedTab = .importer
        importRoute = importer.currentSourceID.map(ImportRoute.source)
    }

    /// Wi-Fi camera models in Cameras-tab order.
    var orderedBrowsers: [CameraBrowserViewModel] {
        CameraModel.wifiCameras.compactMap { browsers[$0] }
    }

    // MARK: Start-up: finishing downloads, one-time check

    /// An alert shown over the app (finished downloads, the one-time check).
    struct Notice: Identifiable {
        let id = UUID()
        var title: String
        var message: String
        /// Files the one-time check offers to add to Photos.
        var addFiles: [URL] = []
        var camera: CameraModel?
    }

    var notice: Notice?
    @ObservationIgnored private var startedUp = false

    /// Once per launch: finishes downloads that never reached Photos (the app was suspended or
    /// ended in between), then, once after updating, checks for files that were meant for Photos.
    func startUp() async {
        guard !startedUp, !SampleMode.isActive else { return }
        startedUp = true
        var lines: [String] = []
        let waiting = AppFileDeliveries.shared.pending().filter { $0.attempts < 3 }
        for camera in CameraModel.displayOrder {
            let mine = waiting.filter { $0.camera == camera.rawValue }
            guard !mine.isEmpty else { continue }
            let intro = WirelessSession.finishingLine(mine, camera: camera)
            ImportLog.shared.append(intro + " (app opened)")
            var session = WirelessSession(camera: camera, origin: .finishing)
            session.results = await (browsers[camera]?.transfer ?? WirelessTransfer(camera: camera)).finishPending()
            session.endedAt = Date()
            session.record()
            browsers[camera]?.refreshDeliveryState()
            if session.hasAnything { lines.append(intro + ": " + session.line + ".") }
        }
        var offer: Notice?
        if !DeliveryRepair.isDone() {
            let findings = await Task.detached(priority: .utility) { DeliveryRepair.scanAll() }.value
            DeliveryRepair.markDone()
            for finding in findings {
                ImportLog.shared.append("One-time check: " + finding.message.replacingOccurrences(of: "\n\n", with: " "))
            }
            if !findings.isEmpty {
                offer = Notice(title: "Downloads Not in Photos",
                               message: findings.map(\.message).joined(separator: "\n\n"),
                               addFiles: findings.flatMap(\.notAdded),
                               camera: findings.first { !$0.notAdded.isEmpty }?.camera ?? findings.first?.camera)
            }
        }
        if var offer {
            if !lines.isEmpty { offer.message = lines.joined(separator: "\n") + "\n\n" + offer.message }
            notice = offer
        } else if !lines.isEmpty {
            notice = Notice(title: "Finished Earlier Downloads", message: lines.joined(separator: "\n"))
        }
    }

    /// "Add Them Now" in the one-time check.
    func addRepairFiles(_ offer: Notice) {
        let files = offer.addFiles
        guard !files.isEmpty else { return }
        Task {
            do {
                let result = try await PhotoExporter.export(files)
                ImportLog.shared.append("One-time check, added: \(result.line)")
                var text = result.line
                if !result.failures.isEmpty { text += "\n" + result.failures.prefix(5).joined(separator: "\n") }
                self.notice = Notice(title: "Added to Photos", message: text)
            } catch {
                self.notice = Notice(title: "Could Not Add to Photos", message: CameraError.userMessage(for: error, baseURL: nil))
            }
            NotificationCenter.default.post(name: .importHistoryChanged, object: nil)
        }
    }

    /// "Show Them": the On iPhone tab, filtered to files only in this app.
    func showRepairFiles(_ offer: Notice) {
        if let camera = offer.camera { libraryModel.camera = camera }
        libraryModel.filter = .onlyHere
        selectedTab = .onDevice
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
        case .connecting: parts.append("Connecting\u{2026}")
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
            parts.append("\(model.autoTransfer.transferredCount) added to Photos")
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
            parts.append("\(controller.photosAdded) added to Photos")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
