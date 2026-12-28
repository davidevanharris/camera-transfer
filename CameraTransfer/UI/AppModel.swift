import SwiftUI
import Observation

/// Five tabs, named for what people do there: Home (what is going on now, and the way to every other
/// place), Import (every way photos come in), Cull, the place for what is kept in this app but not in
/// Photos ("In This App"), and Learn (tips from your own photos, camera guides and your manuals). The order
/// of `allCases` is the order in the tab bar.
enum AppTab: String, Hashable, CaseIterable {
    case home
    case importer
    case cull
    /// Raw value kept from the old Library tab so a stored selection carries over.
    case onDevice = "library"
    case learn

    var title: String {
        switch self {
        case .home: return HomeWording.title
        case .importer: return ShellOptions.importTabTitle
        case .cull: return ShellOptions.cullTabTitle
        case .onDevice: return AppTab.onDeviceTitle(device: AppIdentity.deviceWord)
        case .learn: return ShellOptions.learnTabTitle
        }
    }

    /// Pure, for tests: "In This App" on every device.
    static func onDeviceTitle(device: String) -> String {
        ShellOptions.onDeviceTabTitle(device: device)
    }

    var symbol: String {
        switch self {
        case .home: return "house"
        case .importer: return "square.and.arrow.down"
        case .cull: return "rectangle.stack.badge.minus"
        case .onDevice: return AppIdentity.deviceWord == "iPad" ? "ipad" : "iphone"
        case .learn: return "graduationcap"
        }
    }

    /// The tab to show for a stored value (from scene storage). The retired Cameras tab is now part of
    /// Import; no value (first launch) and unknown values (such as the old Settings tab) open Home.
    static func restored(from stored: String?) -> AppTab {
        if stored == "cameras" { return .importer }
        return stored.flatMap(AppTab.init(rawValue:)) ?? .home
    }
}

/// What the Import tab shows: a connected card or folder (by source id), or one of the cameras.
enum ImportRoute: Hashable {
    case source(String)
    case camera(CameraModel)
    /// Trips (from the Today page).
    case trips
    /// Library Analysis (from the Today page).
    case libraryAnalysis

    /// For scene storage: "source:<id>", "camera:<raw value>" or "trips".
    var stored: String {
        switch self {
        case .source(let id): return "source:" + id
        case .camera(let camera): return "camera:" + camera.rawValue
        case .trips: return "trips"
        case .libraryAnalysis: return "library-analysis"
        }
    }

    init?(stored: String) {
        if stored == "trips" {
            self = .trips
        } else if stored == "library-analysis" {
            self = .libraryAnalysis
        } else if stored.hasPrefix("source:") {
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
    var selectedTab: AppTab = .home
    /// A PDF manual the app was just asked to open (from Safari or Files), being added: the Learn tab shows
    /// it on the Camera Manuals screen, then clears this.
    var openedManuals: LearnManualsModel?
    /// Screenshot mode only: a culling session with sample bursts for the Cull tab.
    var sampleCullSession: CullSessionModel?
    /// What the Import tab shows (nil: the list of sources and cameras).
    var importRoute: ImportRoute?
    /// Settings is a sheet (a gear on each tab's root screen) with its own navigation path.
    var showSettings = false
    var settingsPath: [SettingsRoute] = []
    /// App shell (UI/Shell): the keyboard shortcuts sheet, the first-launch welcome, the "What's new"
    /// card, and a Home Screen quick action or App Shortcut for Cull to act on.
    var showShortcuts = false
    var showHistory = false
    var showWelcome = false
    var whatsNew: WhatsNewEntry?
    var pendingCullAction: ShellQuickAction?
    /// A capture day to open in Cull (from Trips): Cull starts Apple Photos' photos of that day.
    var pendingCullDay: Date?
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
        // Auto-Transfer never tries the camera's Wi-Fi while another tab or screen is on show.
        for model in browsers.values {
            model.isOnScreen = { [weak self] in
                guard let self else { return false }
                return self.selectedTab == .importer && !self.showSettings
            }
        }
        // A camera network left joined by an earlier run (closed mid-transfer) is forgotten now.
        CameraNetworkKeeper.shared.forgetLeftovers()
        Task { await CameraNetworkKeeper.shared.forgetEveryLeftover() }
    }

    /// "Import from the card or USB" on a camera page: none found (help sheet with Browse Files).
    var noCardSourceFor: CameraModel?
    @ObservationIgnored private var cardRoutingTask: Task<Void, Never>?

    /// Learn has one screen, the tab: Settings, In This App and Import switch to it instead of pushing a
    /// second copy. Closes Settings when it is open.
    func openLearnTab() {
        showSettings = false
        settingsPath = []
        selectedTab = .learn
    }

    /// Whether a URL the app was asked to open is a PDF (a camera manual from Safari or Files).
    nonisolated static func isManualPDF(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == "pdf"
    }

    /// A PDF opened in this app: added to Camera Manuals (copied in, matched to its camera, made
    /// searchable), then the Learn tab shows the Camera Manuals screen with what happened.
    @discardableResult
    func openManualPDF(_ url: URL) -> Bool {
        guard AppModel.isManualPDF(url) else { return false }
        let manuals = LearnManualsModel()
        manuals.add([url])
        openedManuals = manuals
        openLearnTab()
        return true
    }

    /// "Import from the card or USB": straight into card or cable import. Leaves the camera page for
    /// the Import list, looks for cards and cameras on a cable (iOS asks once), then opens the one
    /// found, shows the list when there are several, or explains what to connect when there are none.
    func openImporter(for camera: CameraModel? = nil) {
        selectedTab = .importer
        importRoute = nil
        if !UserDefaults.standard.bool(forKey: ImporterModel.deviceBrowsingKey) {
            importer.startDeviceBrowsing()
        } else {
            importer.start()
        }
        cardRoutingTask?.cancel()
        cardRoutingTask = Task { [weak self] in
            // Cards and cables appear a moment after browsing starts.
            for _ in 0..<12 {
                guard let self, !Task.isCancelled else { return }
                if !CardImportRouting.deviceSourceIDs(self.importer.sources).isEmpty { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard let self, !Task.isCancelled else { return }
            switch CardImportRouting.decide(sourceIDs: CardImportRouting.deviceSourceIDs(self.importer.sources)) {
            case .open(let id):
                self.importRoute = .source(id)
            case .noneFound:
                self.noCardSourceFor = camera ?? .djiAction6
            case .chooseFromList:
                // The Import list, with Connected at its top.
                self.importRoute = nil
            }
        }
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
        // Two cameras that would each join their Wi-Fi by themselves: both ask, the person picks one.
        let browsers = orderedBrowsers
        let joiningByThemselves = browsers.filter(\.wouldJoinByItself).count
        for model in browsers {
            model.appBecameActive(otherCameraReady: joiningByThemselves > 1)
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
                model.autoTransfer.stop(.turnedOff)
            }
        } else if oldMode == .manual {
            // Arm: the next camera listing records which photos already exist.
            LibraryStore.shared.clearBaselines()
            let browsers = orderedBrowsers
            Task {
                _ = await PhotoExporter.requestAddOnlyAccess()
                let joiningByThemselves = browsers.filter(\.wouldJoinByItself).count
                for model in browsers {
                    model.appBecameActive(otherCameraReady: joiningByThemselves > 1)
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

/// Where "Import from the card or USB" leads (pure, for tests).
enum CardImportRouting: Equatable {
    /// Exactly one card or camera on a cable: its photo grid.
    case open(String)
    /// None: what to connect, and Browse Files.
    case noneFound
    /// Several: the Import list (Connected at the top).
    case chooseFromList

    static func decide(sourceIDs: [String]) -> CardImportRouting {
        switch sourceIDs.count {
        case 0: return .noneFound
        case 1: return .open(sourceIDs[0])
        default: return .chooseFromList
        }
    }

    /// Cards and cameras on a cable (not folders picked in Files).
    static func deviceSourceIDs(_ entries: [ImportSourceEntry]) -> [String] {
        entries.filter { $0.kindLabel != "Folder" }.map(\.id)
    }

    /// The help when nothing is found, with the camera's own mode where it needs one (under the heading
    /// "No card or camera found", so it does not repeat it).
    static func noneFoundMessage(camera: CameraModel?) -> String {
        var text = "Connect the card reader or the camera's USB-C cable (camera in USB / file transfer mode), or tap Browse Files\u{2026}"
        switch camera {
        case .djiAction6?:
            text += "\n\nOsmo Action 6: connect the cable, then on the camera swipe down \u{203A} Settings \u{203A} USB Mode and choose the file transfer (storage) mode, not webcam. Or take the microSD card out and use a card reader."
        case .ricoh?:
            text += "\n\nGR IV: set the USB connection to storage (mass storage) mode in the camera's setup menu, or use a card reader."
        case .olympus?, .om5?:
            text += "\n\nOM System: when the camera asks after you connect the cable, choose Storage."
        case .sony?:
            text += "\n\nSony: set USB Connection Mode to Mass Storage in the camera's menu, or use a card reader."
        case nil:
            break
        }
        return text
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
