import SwiftUI
import UIKit
import Observation

enum RicohConnectError: LocalizedError {
    case manualJoinRequired(ssid: String, passphrase: String?, reason: String)

    var errorDescription: String? {
        switch self {
        case .manualJoinRequired(let ssid, _, let reason):
            return "Couldn\u{2019}t join the camera\u{2019}s Wi-Fi \u{201C}\(ssid)\u{201D}. \(reason)"
        }
    }
}

@MainActor
@Observable
final class CameraBrowserViewModel: AutoTransferHost {
    enum ConnectionState: Equatable {
        case idle
        case connecting
        case connected(String)
        /// Ricoh: Wi-Fi was woken over Bluetooth but iOS could not join automatically.
        case needsManualJoin(ssid: String, passphrase: String?, reason: String)
        case failed(String)
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case jpeg = "JPEG"
        case raw = "RAW"
        case video = "Video"
        case newOnly = "New only"

        var id: String { rawValue }

        /// The one kind of file this filter shows (and Import then takes), if any.
        var kind: FileKind? {
            switch self {
            case .jpeg: return .jpeg
            case .raw: return .raw
            case .video: return .video
            case .all, .newOnly: return nil
            }
        }
    }

    let camera: CameraModel

    var connection: ConnectionState = .idle
    /// The last connect failed because the camera could not be reached at all: Local Network access
    /// may be off, so the error offers Open Settings.
    var failureMayBeLocalNetwork = false
    /// The step currently running while connecting (shown under the Connect button).
    var stage: String?
    var cameraInfo: CameraDeviceInfo?
    var photos: [RemotePhoto] = [] { didSet { refreshRejectedEarlier() } }
    /// Camera files rejected in Cull earlier (same name, size and capture time, or the partner of a
    /// rejected RAW or JPEG): not new, left out of "Download all new" and auto-transfer.
    var rejectedEarlierIDs: Set<String> = []
    /// What was decided in Cull, per file (replaceable in tests).
    @ObservationIgnored var reviewHistory: ReviewHistoryStore = .shared
    var filter: Filter = .all
    var isSelecting = false
    var selection: Set<String> = []
    var downloadedIDs: Set<String> = []
    var log: [String] = []

    var isDownloading = false
    var currentFileName: String?
    var currentFileProgress: Double = 0
    /// Photos done and the photos of the whole Import (a RAW+JPEG pair is one photo; the total stays
    /// the same across a pause in the background).
    var completedCount = 0
    var totalCount = 0
    @ObservationIgnored private var photoProgress = WirelessPhotoCount.Progress()
    var downloadErrors: [String] = []
    /// Not problems: pairs in Photos whose RAW check is still to come after the download ended.
    var downloadNotes: [String] = []
    /// "About 12 min left" while a download runs (nil when none runs).
    var timeLeftText: String?
    /// Time left of the running download (by bytes; see `WirelessDownloadEstimate`).
    @ObservationIgnored private var downloadEstimate: WirelessDownloadEstimate?
    @ObservationIgnored private var estimateTicker: Task<Void, Never>?
    /// Speed measured in this session (bytes per second), for the next estimate before Import.
    var sessionBytesPerSecond: Double?
    @ObservationIgnored var speedMemory = WirelessSpeedMemory()
    var statusMessage: String?
    /// What the current download is doing ("Downloading and adding to Photos").
    var progressVerb = "Downloading"
    /// Camera files downloaded into this app and not in Photos yet (pending; never "new").
    var pendingKeys: Set<String> = []
    var pendingCount = 0
    var isFinishingPending = false
    /// The last session's result, on screen until dismissed (also in Import History).
    var lastSession: WirelessSession?
    /// The kept-out videos of `lastSession` were added since.
    var lastSessionVideosAdded = false
    /// The camera's clock looks wrong for what was just downloaded.
    var clockWarning: CameraClockCheck.Warning?
    /// iOS ended the background time during a download, which was paused: it resumes by itself when
    /// the app is back (after listing the camera again).
    var pausedForBackground = false
    /// Shown on the download panel after a download that paused in the background went on again.
    var backgroundNotice: String?
    /// The camera files the paused download was asked for.
    @ObservationIgnored private var resumeIDs: Set<String> = []
    /// Background time for the download in progress (a grace period, and on iOS 26+ a continued
    /// task); its end in the background pauses the download cleanly.
    @ObservationIgnored let downloadBackground = WirelessDownloadBackground()
    /// Sizes recorded with downloaded paths (see `AutoTransferKeys.DownloadedIndex`).
    @ObservationIgnored private var downloadedIndex = AutoTransferKeys.DownloadedIndex([])

    let thumbnails = RemoteThumbnailLoader()
    let autoTransfer: AutoTransferCoordinator
    @ObservationIgnored private var client: CameraClient?
    /// Keeps the camera's Wi-Fi while it is in use and forgets it after (replaceable in tests).
    @ObservationIgnored var networkKeeper: CameraNetworkKeeper = .shared
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    @ObservationIgnored private var powerTask: Task<Void, Never>?
    @ObservationIgnored private var batteryTask: Task<Void, Never>?
    /// DJI: the Bluetooth wake link, kept open (with a keepalive) until the Wi-Fi datalink is up.
    @ObservationIgnored private var djiWake: DJIMediaWake?
    /// DJI: the camera asks the user to confirm pairing on its screen.
    var djiApprovalPending = false
    private let store: LibraryStore
    @ObservationIgnored let transfer: WirelessTransfer
    @ObservationIgnored private let deliveries: AppFileDeliveries

    init(camera: CameraModel, store: LibraryStore = .shared, deliveries: AppFileDeliveries = .shared) {
        self.camera = camera
        self.store = store
        self.deliveries = deliveries
        self.transfer = WirelessTransfer(camera: camera, store: store, deliveries: deliveries)
        self.autoTransfer = AutoTransferCoordinator(camera: camera, store: store)
        self.downloadedIDs = store.downloadedIDs(for: camera)
        self.downloadedIndex = AutoTransferKeys.DownloadedIndex(self.downloadedIDs)
        self.pendingKeys = deliveries.pendingKeys(camera: camera)
        self.pendingCount = deliveries.pending(camera: camera).count
        self.joinFailedUntilAsked = CameraWiFiJoinCoordinator.shared.isFailedUntilAsked(camera)
        self.autoTransfer.host = self
        self.downloadBackground.onPause = { [weak self] in
            self?.pauseForBackground()
        }
        if camera == .ricoh {
            listenForRicohPowerOn()
        }
        listenForBackground()
    }

    /// The time-left figure pauses only while the app is really in the background, whichever screen is
    /// shown: it listened only on the download bar (so leaving with another screen in front was never
    /// seen) and took a pulled-down Control Center (inactive, the download still running) for background.
    private func listenForBackground() {
        let center = NotificationCenter.default
        for (name, active) in [(UIApplication.didEnterBackgroundNotification, false),
                               (UIApplication.willEnterForegroundNotification, true)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setDownloadInForeground(active) }
            }
        }
    }

    /// Whether time in this app state counts for the download speed: everything but the background
    /// (inactive is Control Center, a system alert or the app switcher, with the app still on screen).
    nonisolated static func countsTowardSpeed(_ state: UIApplication.State) -> Bool {
        state != .background
    }

    // MARK: Derived state

    var isConnected: Bool {
        if case .connected = connection { return true }
        return false
    }

    var isBusy: Bool {
        connection == .connecting || isDownloading || autoTransfer.isRunning
    }

    /// The client of the current connection (used by RAW catch-up to list and download RAW files).
    var activeClient: CameraClient? {
        isConnected ? client : nil
    }

    var filteredPhotos: [RemotePhoto] {
        switch filter {
        case .all: return photos
        case .jpeg: return photos.filter { $0.kind == .jpeg }
        case .raw: return photos.filter { $0.kind == .raw }
        case .video: return photos.filter { $0.kind == .video }
        case .newOnly: return newPhotos
        }
    }

    /// Not downloaded yet (files downloaded but waiting for Photos are not new: they are finished
    /// from this app's copy, never downloaded again).
    var newPhotos: [RemotePhoto] {
        photos.filter { !isDownloaded($0) && !isWaitingForPhotos($0) && !rejectedEarlierIDs.contains($0.id) }
    }

    /// What "Import N" takes when nothing is selected: the new files, or only the new files of the
    /// kind the filter shows (JPEG only: the RAWs stay on the camera, still new).
    var importCandidates: [RemotePhoto] {
        guard let kind = filter.kind else { return newPhotos }
        return newPhotos.filter { $0.kind == kind }
    }

    /// Photos (a RAW+JPEG pair is one) the screen counts.
    var newPhotoCount: Int { WirelessPhotoCount.photos(newPhotos) }
    var photoCountOnCamera: Int { WirelessPhotoCount.photos(photos) }
    var importCandidateCount: Int { WirelessPhotoCount.photos(importCandidates) }
    var selectedPhotoCount: Int { WirelessPhotoCount.photos(photos.filter { selection.contains($0.id) }) }

    /// The files Import would take now (the selection while selecting).
    var filesToImport: [RemotePhoto] {
        isSelecting ? photos.filter { selection.contains($0.id) && !isWaitingForPhotos($0) } : importCandidates
    }

    /// Speed for estimates before Import: this session's, else the last one measured with this camera
    /// model, else a slow default.
    var plannedBytesPerSecond: Double {
        sessionBytesPerSecond ?? speedMemory.bytesPerSecond(camera) ?? WirelessImportPlanText.defaultBytesPerSecond
    }

    /// "436 files · 9.8 GB · about 25 min" and, with RAW+JPEG pairs, "JPEG only: 2.1 GB · about 5 min.
    /// RAWs stay on the camera."
    func importPlan(for files: [RemotePhoto]) -> (line: String?, jpegOnly: String?) {
        guard !files.isEmpty else { return (nil, nil) }
        let sizes = WirelessSizeGuess(listed: photos, remembered: speedMemory.sizes(camera))
        let rate = plannedBytesPerSecond
        let all = WirelessImportPlanText.cost(of: files, sizes: sizes, bytesPerSecond: rate)
        var jpegLine: String?
        if let jpegs = WirelessImportPlanText.jpegOnly(of: files) {
            let cost = WirelessImportPlanText.cost(of: jpegs, sizes: sizes, bytesPerSecond: rate)
            jpegLine = WirelessImportPlanText.jpegOnlyLine(all: all, jpegOnly: cost)
        }
        return (WirelessImportPlanText.line(all), jpegLine)
    }

    /// While the filter limits Import to one kind: what stays on the camera.
    var importLimitedLine: String? {
        guard !isSelecting, let kind = filter.kind else { return nil }
        // Counted in files: under the JPEG filter, a pair's RAW is what stays.
        return WirelessImportPlanText.limitedLine(kind: kind, left: newPhotos.count - importCandidates.count)
    }

    /// Not downloaded and rejected in Cull earlier (still downloadable by selecting them).
    var rejectedEarlierPhotos: [RemotePhoto] {
        photos.filter { rejectedEarlierIDs.contains($0.id) && !isDownloaded($0) && !isWaitingForPhotos($0) }
    }

    func refreshRejectedEarlier() {
        rejectedEarlierIDs = CameraBrowserViewModel.rejectedEarlier(photos, index: reviewHistory.index())
    }

    static func rejectedEarlier(_ photos: [RemotePhoto], index: ReviewHistoryIndex) -> Set<String> {
        ReviewPairRule.rejectedCameraFiles(photos, index: index)
    }

    /// Downloaded before: this very file (a new shot at a reused path with another size is new).
    func isDownloaded(_ photo: RemotePhoto) -> Bool {
        downloadedIndex.contains(photo, in: downloadedIDs)
    }

    func isWaitingForPhotos(_ photo: RemotePhoto) -> Bool {
        pendingKeys.contains(photo.id) || pendingKeys.contains(AutoTransferKeys.key(photo))
    }

    /// What a tile says about a camera file.
    func deliveryState(_ photo: RemotePhoto) -> RemoteDeliveryState {
        if isWaitingForPhotos(photo) { return .waitingForPhotos }
        guard isDownloaded(photo) else { return rejectedEarlierIDs.contains(photo.id) ? .rejectedEarlier : .new }
        let key = AutoTransferKeys.key(photo)
        switch deliveries.delivered(key, camera: camera) ?? deliveries.delivered(photo.id, camera: camera) {
        case .photosConfirmed?: return .inPhotos
        case .photosUnconfirmed?: return .sentToPhotos
        case .keptInApp?: return .inThisApp
        case nil: return .downloadedBefore
        }
    }

    func refreshDeliveryState() {
        refreshRejectedEarlier()
        downloadedIDs = store.downloadedIDs(for: camera)
        downloadedIndex = AutoTransferKeys.DownloadedIndex(downloadedIDs)
        pendingKeys = deliveries.pendingKeys(camera: camera)
        pendingCount = deliveries.pending(camera: camera).count
    }

    var overallProgress: Double {
        guard totalCount > 0 else { return 0 }
        let value = (Double(completedCount) + min(1, max(0, currentFileProgress))) / Double(totalCount)
        return min(1, value)
    }

    /// The camera battery as the auto-transfer policy sees it (fresh value or unknown).
    var cameraBatteryReading: CameraBatteryReading {
        CameraBatteryStore.shared.policyReading(for: camera)
    }

    // MARK: Logging

    func appendLog(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        log.append("\(formatter.string(from: Date())) \(text)")
        if log.count > 3000 {
            log.removeFirst(log.count - 3000)
        }
    }

    private func setStage(_ text: String?) {
        stage = text
        if let text { appendLog(text) }
    }

    // MARK: Connection

    /// Ricoh: Bluetooth wake -> join -> ping -> list. OM-3: ping -> list (Wi-Fi joined manually).
    /// DJI: Bluetooth pairing/wake -> Wi-Fi credentials -> join -> datalink -> list (experimental).
    func connect() {
        if autoTransfer.isRunning { return whenCameraIsFree(for: .connect) { [weak self] in self?.connect() } }
        guard !isBusy else { return }
        let useBluetooth = camera == .ricoh || camera == .djiAction6
        // Ricoh and DJI join the camera's Wi-Fi themselves: on a call, ask once first (CameraWiFiJoinGate).
        guard useBluetooth && !isConnected else { return startConnect(useBluetooth: useBluetooth) }
        askToJoinCameraWiFi(.person) { [weak self] in
            guard let self, !self.isBusy else { return }
            self.startConnect(useBluetooth: useBluetooth)
        }
    }

    /// Joins the Wi-Fi from a decoded camera QR code (OM System), then connects. Falls back to the
    /// manual-join card if iOS cannot join automatically.
    func joinFromQRCode(_ credentials: CameraQRCredentials) {
        if autoTransfer.isRunning { return whenCameraIsFree(for: .connect) { [weak self] in self?.joinFromQRCode(credentials) } }
        guard !isBusy else { return }
        askToJoinCameraWiFi(.person) { [weak self] in self?.joinFromQRCodeNow(credentials) }
    }

    private func joinFromQRCodeNow(_ credentials: CameraQRCredentials) {
        guard !isBusy else { return }
        connection = .connecting
        appendLog("Joining \"\(credentials.ssid)\" from the camera's QR code (\(credentials.format))")
        connectTask = Task {
            self.setStage("Joining \"\(credentials.ssid)\"…")
            let result = await self.joinCameraWiFi(ssid: credentials.ssid, passphrase: credentials.password.isEmpty ? nil : credentials.password,
                                                   isOnNetwork: CameraBrowserViewModel.cameraNetworkCheck(AppDefaults.baseURL(for: self.camera)))
            if Task.isCancelled { return }
            self.setStage(nil)
            if case .failed(let reason) = result {
                self.appendLog("Automatic join failed: \(reason)")
                self.connection = .needsManualJoin(ssid: credentials.ssid,
                                                   passphrase: credentials.password.isEmpty ? nil : credentials.password,
                                                   reason: reason)
                return
            }
            self.connection = .idle
            self.connectWithoutBluetooth()
        }
    }

    /// Skips Bluetooth (the phone is already on the camera's Wi-Fi, or testing with the mock server).
    func connectWithoutBluetooth() {
        if autoTransfer.isRunning { return whenCameraIsFree(for: .connect) { [weak self] in self?.connectWithoutBluetooth() } }
        guard !isBusy || connection == .connecting else { return }
        startConnect(useBluetooth: false)
    }

    private func startConnect(useBluetooth: Bool) {
        connectTask?.cancel()
        guard let baseURL = AppDefaults.baseURL(for: camera) else {
            connection = .failed("The camera address in Settings is not a valid URL.")
            return
        }
        connection = .connecting
        failureMayBeLocalNetwork = false
        selection = []
        downloadedIDs = store.downloadedIDs(for: camera)
        connectTask = Task {
            // DJI: the datalink this attempt opened, closed again unless the page keeps it (a failed
            // or cancelled listing would otherwise leave its hold loop and socket running).
            var openedDatalink: CameraClient?
            do {
                let newClient: CameraClient
                if self.camera == .djiAction6 {
                    newClient = useBluetooth
                        ? try await self.prepareDJIOverBluetooth(baseURL: baseURL)
                        : try await self.prepareDJIDirect(baseURL: baseURL)
                } else if useBluetooth {
                    newClient = try await self.prepareRicohOverBluetooth(baseURL: baseURL)
                } else {
                    newClient = try await self.prepareDirect(baseURL: baseURL)
                }
                if newClient is DJIClient { openedDatalink = newClient }
                try await self.load(newClient)
                if let opened = openedDatalink, self.client as AnyObject? !== opened as AnyObject {
                    await opened.finishSession()
                }
            } catch RicohConnectError.manualJoinRequired(let ssid, let passphrase, let reason) {
                self.joinPermit = nil
                if Task.isCancelled { return }
                self.setStage(nil)
                self.connection = .needsManualJoin(ssid: ssid, passphrase: passphrase, reason: reason)
            } catch {
                await openedDatalink?.finishSession()
                self.joinPermit = nil
                if Task.isCancelled { return }
                let message = CameraError.userMessage(for: error, baseURL: baseURL)
                self.appendLog("Failed: \(message)")
                self.setStage(nil)
                self.photos = []
                self.failureMayBeLocalNetwork = CameraError.mayBeLocalNetworkPermission(error)
                self.connection = .failed(message)
                self.stopBatteryRefresh()
                // Joined but the camera never answered: leave its network.
                self.networkKeeper.release(camera: self.camera, event: .connectFailed,
                                           transferRunning: self.isDownloading || self.autoTransfer.isRunning)
            }
        }
    }

    /// Joins the camera's Wi-Fi through CameraNetworkKeeper: an old configuration for the name is
    /// dropped first, a joined network is remembered (to forget it later), a failed one forgotten.
    /// Only with a permit (the person's tap or answer, or "Ask" off) and while no other camera joins:
    /// otherwise iOS is not asked at all. A failure is kept (no automatic try until the person taps);
    /// only iOS's silent `pending` refusal keeps the permit for the one allowed second request.
    func joinCameraWiFi(ssid: String, passphrase: String?, isOnNetwork: (@MainActor () -> Bool)? = nil) async -> HotspotJoinResult {
        guard joinPermit != nil else {
            appendLog("Not joining \"\(ssid)\": nobody asked.")
            joinNotAsked = true
            return .failed(CameraWiFiJoinCoordinator.noPermitReason)
        }
        guard joinCoordinator.begin(camera, permit: joinPermit) else {
            appendLog("Not joining \"\(ssid)\": another camera is joining its Wi-Fi.")
            joinPermit = nil
            requestsUnderPermit = 0
            return .failed(CameraWiFiJoinCoordinator.busyReason)
        }
        networkKeeper.prepareJoin(ssid: ssid, camera: camera)
        requestsUnderPermit += 1
        let result = await hotspotJoin(ssid, passphrase, isOnNetwork)
        networkKeeper.joinFinished(ssid: ssid, camera: camera, result: result, transferRunning: isDownloading)
        switch result {
        case .joined:
            joinCoordinator.finish(camera, joined: true)
            joinFailedUntilAsked = false
            joinPermit = nil
        case .failed(let reason) where HotspotJoiner.isSilentFailure(reason) && requestsUnderPermit < 2:
            joinCoordinator.cancel(camera)
        case .failed:
            joinCoordinator.finish(camera, joined: false)
            joinFailedUntilAsked = true
            joinPermit = nil
        }
        if joinPermit == nil { requestsUnderPermit = 0 }
        return result
    }

    /// iOS may report success without joining: the join counts once this device has an address on the
    /// camera's network (checked only for a numeric camera address). Used by every join (Ricoh, the OM
    /// QR code, DJI), so a silent failure shows the join card, not a "can't reach" error 20 s later.
    static func cameraNetworkCheck(_ baseURL: URL?) -> (@MainActor () -> Bool)? {
        guard let host = baseURL?.host, NetworkInterfaces.isIPv4(host) else { return nil }
        return { NetworkInterfaces.hasWiFiAddress(onNetworkOf: host, in: NetworkInterfaces.ipv4Addresses()) }
    }

    private func makeClient(baseURL: URL) -> CameraClient {
        switch camera.route {
        case .olympusWiFi:
            return OlympusClient(baseURL: baseURL)
        case .ricohWiFi, .ftpPush, .cardOrUSB, .djiWiFi:
            // DJI clients are made by prepareDJIDirect (they need an open datalink).
            return RicohClient(baseURL: baseURL)
        }
    }

    private func prepareDirect(baseURL: URL) async throws -> CameraClient {
        let newClient = makeClient(baseURL: baseURL)
        setStage("Waiting for the camera at \(baseURL.host ?? baseURL.absoluteString)…")
        try await newClient.waitUntilReachable(timeout: 20)
        return newClient
    }

    private func prepareRicohOverBluetooth(baseURL: URL) async throws -> CameraClient {
        let newClient = makeClient(baseURL: baseURL)
        let check = CameraBrowserViewModel.cameraNetworkCheck(baseURL)
        let wake: () async throws -> (ssid: String, passphrase: String?) = { try await RicohBLE.shared.wakeWiFi() }
        let join: (String, String) async -> HotspotJoinResult = { ssid, passphrase in
            await self.joinCameraWiFi(ssid: ssid, passphrase: passphrase, isOnNetwork: check)
        }
        let reach: () async throws -> Void = { try await newClient.waitUntilReachable(timeout: 20) }
        let sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
        let progress: (String) -> Void = { [weak self] text in self?.setStage(text) }
        let log: (String) -> Void = { [weak self] text in self?.appendLog(text) }
        let steps = RicohWiFiConnect(wake: wake, join: join, reach: reach, sleep: sleep, progress: progress, log: log)
        try await steps.run()
        return newClient
    }

    // MARK: DJI (experimental Wi-Fi path)

    /// BLE pairing and wake, Wi-Fi credentials, one join request (again only after a silent `pending`), then the datalink.
    private func prepareDJIOverBluetooth(baseURL: URL) async throws -> CameraClient {
        djiWake?.finish(reason: "starting a new connection")
        if DJIRemoteController.shared.phase == .connected {
            // DJI's two Bluetooth protocols are never mixed on one connection.
            appendLog("Disconnecting the remote: the Wi-Fi transfer needs the camera's Bluetooth link")
            DJIRemoteController.shared.disconnectRemote()
        }
        let wake = DJIMediaWake()
        djiWake = wake
        setStage("Pairing with the camera over Bluetooth…")
        let credentials: DJIWiFiCredentials
        do {
            credentials = try await wake.run(identifier: DJIIdentityStore.pairingIdentifier(), onApprovalNeeded: { [weak self] in
                self?.djiApprovalPending = true
                self?.setStage("Confirm the connection on the camera's screen…")
            })
        } catch {
            djiApprovalPending = false
            wake.finish(reason: "pairing or wake failed")
            djiWake = nil
            throw error
        }
        djiApprovalPending = false
        // One join request per tap, as for the Ricoh: a failed join can raise iOS's own "Unable to join"
        // alert, so only a request iOS turned down without trying (`pending`) is asked again.
        var result = HotspotJoinResult.failed("")
        for attempt in 1...2 {
            setStage("Joining \"\(credentials.ssid)\"…")
            result = await joinCameraWiFi(ssid: credentials.ssid, passphrase: credentials.password,
                                          isOnNetwork: CameraBrowserViewModel.cameraNetworkCheck(baseURL))
            guard case .failed(let reason) = result else { break }
            appendLog("Wi-Fi join request \(attempt) failed: \(reason)")
            guard CameraWiFiJoinGate.asksAgain(afterFailure: reason, attempt: attempt) else { break }
            setStage("Waiting for the camera's Wi-Fi to come up…")
            try await Task.sleep(nanoseconds: 8_000_000_000)
        }
        if case .failed(let reason) = result {
            appendLog("Automatic join failed: \(reason)")
            // The Bluetooth keepalive keeps running while the user joins by hand.
            throw RicohConnectError.manualJoinRequired(ssid: credentials.ssid, passphrase: credentials.password, reason: reason)
        }
        return try await prepareDJIDirect(baseURL: baseURL)
    }

    /// Opens the UDP datalink (the phone must be on the camera's Wi-Fi) and returns a DJI client.
    private func prepareDJIDirect(baseURL: URL) async throws -> CameraClient {
        let host = baseURL.host ?? "192.168.2.1"
        setStage("Opening the Wi-Fi session with the camera at \(host)…")
        let session = DJIDatalinkSession(host: host, log: { DJIBLE.logFromAnywhere("UDP: \($0)") })
        do {
            try await session.open()
        } catch {
            await session.close()
            djiWake?.finish(reason: "the Wi-Fi session could not be opened")
            djiWake = nil
            throw error
        }
        // The datalink holds the camera from here on; the Bluetooth link is not needed any more.
        djiWake?.finish(reason: "the Wi-Fi session is open")
        djiWake = nil
        return DJIClient(baseURL: baseURL, session: session, log: { DJIBLE.logFromAnywhere("HTTP: \($0)") })
    }

    private func load(_ newClient: CameraClient) async throws {
        setStage("Reading the camera's details…")
        let info = try await newClient.deviceInfo()
        recordBattery(from: info)
        if let firmware = ReportedFirmware.fromDeviceInfo(info) { FirmwareSightingStore.shared.record(firmware) }
        if camera.route == .olympusWiFi {
            // OM-3 and OM-5 share the protocol and address: never store one body's files as the other's.
            if let recognized = CameraIdentity.recognized(reportedModel: info.model), recognized != camera {
                throw CameraError.wrongCamera(CameraIdentity.mismatchMessage(expected: camera, reportedModel: info.model))
            }
            CameraIdentity.setLastConnected(camera)
        }
        setStage("Listing files…")
        let list = try await newClient.listPhotos()
        if Task.isCancelled { return }
        client = newClient
        thumbnails.reset(client: newClient)
        cameraInfo = info
        photos = CameraBrowserViewModel.sortedNewestFirst(list)
        if AutoTransferSettings.mode() != .manual && store.baselineIDs(for: camera) == nil {
            store.setBaseline(AutoTransferKeys.record(list), for: camera)
        }
        setStage(nil)
        connection = .connected(info.summary)
        appendLog("Connected: \(info.summary), \(list.count) files")
        startBatteryRefresh()
        await reconcileDownloaded(list)
        if pausedForBackground {
            resumeAfterBackground()
        } else if pendingCount > 0 {
            finishPending(trigger: "connected")
        }
    }

    /// Camera files marked downloaded by an earlier version without a confirmed delivery (no copy in
    /// this app, not found in Photos, not waiting) are offered again as new. Needs Photos read access
    /// (without it, absence cannot be confirmed, so nothing changes).
    private func reconcileDownloaded(_ list: [RemotePhoto]) async {
        guard PhotoAccess.canReadOwnAssets else { return }
        let store = self.store
        let camera = self.camera
        let deliveries = self.deliveries
        let found: [RemotePhoto] = await Task.detached(priority: .utility) {
            let knowledge = PhotosKnowledgeLoader.load(deliveries: deliveries)
            let unconfirmed = DownloadReconciler.unconfirmed(
                listed: list, downloaded: store.downloadedIDs(for: camera),
                pendingKeys: deliveries.pendingKeys(camera: camera),
                delivered: { deliveries.delivered($0, camera: camera) != nil },
                hasLocalCopy: { store.hasLocalCopy(of: $0, camera: camera) },
                inPhotos: { knowledge.cameraFileInPhotos(name: $0.filename, camera: camera, date: $0.date) })
            if !unconfirmed.isEmpty {
                store.unmarkDownloaded(Set(WirelessTransfer.keys(unconfirmed)), camera: camera)
            }
            return unconfirmed
        }.value
        guard !found.isEmpty else { return }
        refreshDeliveryState()
        let text = "\(PhotosWording.items(found.count)) marked downloaded before are neither in this app nor in Photos. They show as new again: download them to get them."
        appendLog(text + " (" + found.prefix(20).map(\.filename).joined(separator: ", ") + ")")
        ImportLog.shared.append("\(camera.displayName): " + text)
        statusMessage = text
    }

    /// Adds files downloaded earlier but not in Photos yet (from this app's copies; no camera needed).
    func finishPending(trigger: String, force: Bool = false) {
        guard !isDownloading, !isFinishingPending else { return }
        let waiting = deliveries.pending(camera: camera).filter { force || $0.attempts < 3 }
        guard !waiting.isEmpty else { return }
        isFinishingPending = true
        let intro = WirelessSession.finishingLine(waiting, camera: camera)
        statusMessage = intro + "\u{2026}"
        appendLog(intro + " (\(trigger))")
        Task {
            var session = WirelessSession(camera: self.camera, origin: .finishing)
            session.results = await self.transfer.finishPending(maxAttempts: force ? Int.max : 3, addAgainIfRAWMissing: force)
            session.endedAt = Date()
            session.record()
            self.lastSession = session
            self.lastSessionVideosAdded = false
            self.statusMessage = intro + ": " + session.line
            self.refreshDeliveryState()
            self.isFinishingPending = false
            if self.pausedForBackground { self.resumeAfterBackground() }
        }
    }

    /// "Add the 4 videos to Photos" after a session that kept them in this app.
    func addKeptVideosToPhotos() {
        guard let session = lastSession, !session.videosKeptOut.isEmpty, !isDownloading else { return }
        let urls = session.videosKeptOut
        isFinishingPending = true
        Task {
            do {
                let result = try await PhotoExporter.export(urls, camera: self.camera)
                self.statusMessage = result.line
                ImportLog.shared.append("\(self.camera.displayName): added kept videos: \(result.line)")
                if result.failures.isEmpty { self.lastSessionVideosAdded = true }
                self.downloadErrors.append(contentsOf: result.failures)
            } catch {
                self.statusMessage = CameraError.userMessage(for: error, baseURL: nil)
            }
            self.isFinishingPending = false
        }
    }

    func disconnect() {
        connectTask?.cancel()
        cancelDownloads()
        let finishing = client
        client = nil
        thumbnails.reset(client: nil)
        photos = []
        selection = []
        isSelecting = false
        cameraInfo = nil
        connection = .idle
        stopBatteryRefresh()
        djiApprovalPending = false
        djiWake?.finish(reason: "disconnected")
        djiWake = nil
        // Auto-Transfer may still be using the camera: it forgets the network when it ends.
        networkKeeper.release(camera: camera, event: .disconnected, transferRunning: autoTransfer.isRunning)
        let isRicoh = camera == .ricoh
        Task {
            if let finishing { await finishing.finishSession() }
            if isRicoh { await RicohBLE.shared.stopWiFi() }
        }
    }

    static func sortedNewestFirst(_ list: [RemotePhoto]) -> [RemotePhoto] {
        list.sorted { lhs, rhs in
            if let l = lhs.date, let r = rhs.date, l != r { return l > r }
            return lhs.id > rhs.id
        }
    }

    // MARK: Auto-transfer

    /// The person's own connection is open or opening, or their import runs: the camera is theirs for
    /// this visit, and Auto-Transfer does not start by itself.
    var userHasCamera: Bool {
        isConnected || connection == .connecting || isDownloading
    }

    /// Where Auto-Transfer stands, as the person sees it.
    var autoTransferState: AutoTransferState {
        autoTransfer.state(userHasCamera: userHasCamera)
    }

    /// Called when the app becomes active or the auto mode changes.
    /// `otherCameraReady`: another camera could also join by itself now (AppModel): ask, never race.
    func appBecameActive(otherCameraReady: Bool = false) {
        if pausedForBackground {
            if !isDownloading { resumeAfterBackground() }
            return
        }
        startAutoTransferByItself(.appOpened, otherCameraReady: otherCameraReady)
    }

    /// Whether Auto-Transfer would try this camera's Wi-Fi by itself on opening the app (AppModel
    /// counts these to ask which camera instead of joining two at once).
    var wouldJoinByItself: Bool {
        autoTransferJoinsWiFi && !pausedForBackground
            && AutoTransferStartRule.mayStartByItself(mode: AutoTransferSettings.mode(), cameraReady: cameraReadyForAutoTransfer,
                                                      userHasCamera: userHasCamera)
            && !autoTransfer.isRunning && !joinFailedUntilAsked && !connectionFailed && !declinedAutomaticJoin
    }

    func startAutoTransfer() {
        guard !isDownloading, connection != .connecting else { return }
        let start: () -> Void = { [weak self] in
            guard let self, !self.isDownloading, self.connection != .connecting else { return }
            self.clearStaleFailure()
            self.autoTransfer.start(trigger: "manual start")
        }
        if autoTransferJoinsWiFi && !isConnected {
            askToJoinCameraWiFi(.person, start)
        } else {
            start()
        }
    }

    // MARK: Joining the camera's Wi-Fi (CameraWiFiJoinGate)

    /// The question on the camera page and Import home before this device leaves its usual Wi-Fi for
    /// the camera's; nil when nothing is being asked.
    var joinPrompt: CameraWiFiJoinGate.Prompt?
    /// Who the open question is for.
    @ObservationIgnored private var joinRequester: CameraWiFiJoinRequester = .person
    @ObservationIgnored private var joinAction: (() -> Void)?
    /// "Not Now" or "Wait" to an automatic question: no new automatic question until the person asks
    /// or the camera is next switched on.
    @ObservationIgnored private(set) var declinedAutomaticJoin = false
    /// A join (automatic or the person's) failed since the person last asked: nothing is tried again
    /// by itself (`CameraWiFiJoinGate.mayTryByItself`). Kept across launches by the coordinator; this
    /// copy is what the screen observes.
    private(set) var joinFailedUntilAsked = false
    /// One join at a time across cameras, and the failure kept across launches.
    @ObservationIgnored var joinCoordinator: CameraWiFiJoinCoordinator = .shared {
        didSet { joinFailedUntilAsked = joinCoordinator.isFailedUntilAsked(camera) }
    }
    /// Why the next join may happen (the person's tap or answer, or "Ask" off); nil: no join.
    @ObservationIgnored private(set) var joinPermit: CameraWiFiJoinPermit?
    /// Requests sent to iOS under the current permit (a second only after a silent `pending`).
    @ObservationIgnored private var requestsUnderPermit = 0
    /// Auto-Transfer's last join was not tried at all (no permit): iOS was never asked, so it is not
    /// kept as a failed join.
    @ObservationIgnored private var joinNotAsked = false
    /// Asks iOS to join (replaced in tests; the only caller of `HotspotJoiner.join`).
    @ObservationIgnored var hotspotJoin: (String, String?, (@MainActor () -> Bool)?) async -> HotspotJoinResult = { ssid, passphrase, check in
        await HotspotJoiner.join(ssid: ssid, passphrase: passphrase, isOnNetwork: check)
    }

    /// Kept across launches only for cameras this app joins itself (Ricoh, DJI); the others' Wi-Fi is
    /// joined by the person in Settings, so their state stays with this run.
    private func setJoinFailed(_ failed: Bool) {
        if autoTransferJoinsWiFi || !failed { joinCoordinator.setFailedUntilAsked(camera, failed) }
        joinFailedUntilAsked = failed
    }
    /// Whether the Import tab (camera pages, Import home) is on show; set by `AppModel`.
    @ObservationIgnored var isOnScreen: () -> Bool = { true }

    /// Ricoh and DJI join the camera's Wi-Fi themselves (over Bluetooth); the others are joined in iOS
    /// Settings by the person.
    private var autoTransferJoinsWiFi: Bool {
        camera == .ricoh || camera == .djiAction6
    }

    /// Runs `action` (which joins the camera's Wi-Fi) now if the gate allows; otherwise asks first and
    /// runs it only on "Join and Copy" / "Join Anyway".
    func askToJoinCameraWiFi(_ requester: CameraWiFiJoinRequester, _ action: @escaping () -> Void) {
        askToJoinCameraWiFi(requester, usage: CameraWiFiUsageProbe.current(),
                            askBeforeJoining: CameraWiFiJoinGate.askBeforeJoining(), action)
    }

    /// `askToJoinCameraWiFi` with the device's signals given (tested). `otherCameraReady`: another
    /// camera could join by itself too, so the person is asked which one (never a race).
    func askToJoinCameraWiFi(_ requester: CameraWiFiJoinRequester, usage: CameraWiFiUsage, askBeforeJoining: Bool,
                             otherCameraReady: Bool = false, _ action: @escaping () -> Void) {
        if requester == .person {
            declinedAutomaticJoin = false
            setJoinFailed(false)
        }
        let decision = CameraWiFiJoinGate.decide(requester: requester, usage: usage, askBeforeJoining: askBeforeJoining,
                                                 otherCameraReady: otherCameraReady)
        guard let prompt = CameraWiFiJoinGate.prompt(decision: decision, camera: camera.displayName,
                                                     device: DeviceWords.word, usage: usage) else {
            joinPrompt = nil
            joinAction = nil
            joinCoordinator.questionClosed(camera)
            joinPermit = requester == .person ? .personTapped : .askTurnedOff
            requestsUnderPermit = 0
            return action()
        }
        appendLog("Asking before joining the camera's Wi-Fi (\(requester == .person ? "asked" : "automatic"), call \(usage.callActive), other sound \(usage.otherAudio)).")
        joinRequester = requester
        joinAction = action
        joinPrompt = prompt
        if requester == .automatic {
            // Another camera's join starting takes this question back.
            joinCoordinator.questionOpened(camera) { [weak self] in
                guard let self, self.joinRequester == .automatic, self.joinPrompt != nil else { return }
                self.joinPrompt = nil
                self.joinAction = nil
            }
        }
    }

    /// The answer to `joinPrompt`: join (Join and Copy, Join Anyway) or not (Not Now, Wait).
    func answerJoinPrompt(join: Bool) {
        let action = joinAction
        joinPrompt = nil
        joinAction = nil
        joinCoordinator.questionClosed(camera)
        if join {
            joinPermit = .promptAnswered
            requestsUnderPermit = 0
            action?()
        } else if joinRequester == .automatic {
            declinedAutomaticJoin = true
        }
    }

    /// The person asked for the camera (Connect, Import): Auto-Transfer stops after the file in flight
    /// (never in the middle of one), then `action` runs. At once when Auto-Transfer is not running.
    func whenCameraIsFree(for purpose: AutoTransferYieldPurpose, _ action: @escaping () -> Void) {
        if autoTransfer.isRunning {
            appendLog("Auto-Transfer stops after the current file: the person asked to \(purpose == .connect ? "connect" : "import").")
        }
        autoTransfer.yield(for: purpose, then: action)
    }

    private var cameraReadyForAutoTransfer: Bool {
        if camera == .ricoh { return RicohBLE.shared.isPaired }
        if camera == .djiAction6 { return DJIIdentityStore.isMediaPaired() }
        return true
    }

    private func startAutoTransferByItself(_ trigger: CameraWiFiAutoTrigger, otherCameraReady: Bool = false) {
        guard AutoTransferStartRule.mayStartByItself(mode: AutoTransferSettings.mode(),
                                                     cameraReady: cameraReadyForAutoTransfer,
                                                     userHasCamera: userHasCamera) else { return }
        let label = trigger == .cameraWoke ? "camera switched on" : "app opened"
        let start: () -> Void = { [weak self] in
            guard let self, AutoTransferSettings.mode() != .manual, !self.userHasCamera else { return }
            self.clearStaleFailure()
            self.autoTransfer.start(trigger: label)
        }
        // The others' Wi-Fi was joined by the person in iOS Settings: nothing to ask.
        guard autoTransferJoinsWiFi else { return start() }
        // Still winding down for the background: let it end. A new run would join the Wi-Fi again, so
        // it goes through the question like any other (no join without a tap).
        guard !autoTransfer.isRunning else { return }
        // Never joins the camera's Wi-Fi silently: asks (unless turned off and nothing seems in use),
        // and after "Not Now" waits for the person or the camera's next switch-on.
        // After a failed join: not again until the person taps (each failure shows an iOS alert, and that
        // alert's own inactive → active used to start the next try). Never from another tab or screen.
        // The kept failure may have been cleared meanwhile (pairing again).
        joinFailedUntilAsked = joinCoordinator.isFailedUntilAsked(camera)
        // One join at a time across cameras, and no automatic try while any camera's failure waits.
        guard CameraWiFiJoinGate.mayTryByItself(trigger: trigger, declined: declinedAutomaticJoin,
                                                failedUntilAsked: joinFailedUntilAsked || connectionFailed
                                                    || !joinCoordinator.mayTryByItself(camera),
                                                onScreen: isOnScreen()) else { return }
        if trigger == .cameraWoke { declinedAutomaticJoin = false }
        if joinPrompt != nil { return }
        askToJoinCameraWiFi(.automatic, usage: CameraWiFiUsageProbe.current(), askBeforeJoining: CameraWiFiJoinGate.askBeforeJoining(),
                            otherCameraReady: otherCameraReady, start)
    }

    /// An old "Couldn't connect" of the person's own attempt is not shown under a running Auto-Transfer.
    private func clearStaleFailure() {
        if case .failed = connection {
            connection = .idle
            failureMayBeLocalNetwork = false
        }
    }

    private func listenForRicohPowerOn() {
        let stream = RicohBLE.shared.powerStateStream
        powerTask = Task { [weak self] in
            for await poweredOn in stream {
                guard let self else { break }
                if poweredOn && UIApplication.shared.applicationState == .active {
                    self.appendLog("Camera switched on (Bluetooth notification)")
                    self.startAutoTransferByItself(.cameraWoke)
                }
            }
        }
    }

    func autoTransferPrepareClient() async throws -> CameraClient {
        joinNotAsked = false
        // The person's connection is open: Auto-Transfer uses it (nothing to wake or join, and
        // `autoTransferFinish` leaves it open).
        if isConnected, let open = self.client { return open }
        guard let baseURL = AppDefaults.baseURL(for: camera) else {
            throw CameraError.invalidBaseURL("Settings")
        }
        let client: CameraClient
        do {
            if camera == .djiAction6 {
                return DJIIdentityStore.isMediaPaired()
                    ? try await prepareDJIOverBluetooth(baseURL: baseURL)
                    : try await prepareDJIDirect(baseURL: baseURL)
            }
            if camera == .ricoh && RicohBLE.shared.isPaired {
                client = try await prepareRicohOverBluetooth(baseURL: baseURL)
            } else {
                client = try await prepareDirect(baseURL: baseURL)
            }
        } catch {
            joinPermit = nil
            // Auto-Transfer could not use the camera: leave its network unless the page is connected.
            networkKeeper.release(camera: camera, event: .sessionEnded, transferRunning: isDownloading, stillConnected: isConnected)
            throw error
        }
        if camera.route == .olympusWiFi {
            let model = try await client.deviceInfo().model
            guard CameraIdentity.accepts(camera, reportedModel: model, lastConnected: CameraIdentity.lastConnected()) else {
                throw CameraError.wrongCamera(CameraIdentity.mismatchMessage(expected: camera, reportedModel: model))
            }
        }
        return client
    }

    /// Same store as the UI: only a fresh reading counts; stale or missing is `.unknown`.
    func autoTransferCameraBattery(info: CameraDeviceInfo?) -> CameraBatteryReading {
        CameraBatteryStore.shared.policyReading(for: camera)
    }

    func autoTransferDidReadInfo(_ info: CameraDeviceInfo) {
        CameraBatteryStore.shared.setLink(.wifi, connected: true, camera: camera)
        recordBattery(from: info)
        if camera == .ricoh {
            Task { _ = await RicohBLE.shared.refreshBattery() }
        }
    }

    func autoTransferFinish(client finishing: CameraClient) async {
        setStage(nil)
        djiWake?.finish(reason: "auto-transfer finished")
        djiWake = nil
        // Keep a manually opened session alive; otherwise end the camera's Wi-Fi.
        if !isConnected {
            CameraBatteryStore.shared.setLink(.wifi, connected: false, camera: camera)
            await finishing.finishSession()
            if camera == .ricoh { await RicohBLE.shared.stopWiFi() }
        }
        networkKeeper.release(camera: camera, event: .sessionEnded, transferRunning: isDownloading, stillConnected: isConnected)
    }

    func autoTransferCouldNotReachCamera() {
        if !joinNotAsked { setJoinFailed(true) }
        // Joined but the camera never answered (a failed join was forgotten already): leave its network
        // now, unless the person's own connection is using it.
        if !isConnected {
            networkKeeper.release(camera: camera, event: .connectFailed, transferRunning: isDownloading)
        }
        appendLog("Auto-Transfer could not reach the camera: no new attempt until you tap Try Again.")
    }

    /// The quiet "Couldn't join the camera's Wi-Fi" line with Try Again (camera page, Import home).
    var showsJoinFailure: Bool {
        joinFailedUntilAsked && joinPrompt == nil && !autoTransfer.isRunning && !userHasCamera
            && AutoTransferSettings.mode() != .manual
    }

    /// The person's own connect failed: Auto-Transfer does not try by itself either.
    private var connectionFailed: Bool {
        if case .failed = connection { return true }
        if case .needsManualJoin = connection { return true }
        return false
    }

    func autoTransferDidSave(_ photo: RemotePhoto) {
        refreshDeliveryState()
    }

    // MARK: Camera battery

    /// Records the battery field of a device-info answer (Ricoh `/v1/props`). The OM System API has
    /// no battery field, so nothing is recorded for those cameras.
    private func recordBattery(from info: CameraDeviceInfo) {
        CameraBatteryStore.shared.setLink(.wifi, connected: true, camera: camera)
        guard camera.route == .ricohWiFi else { return }
        let reading = BatteryReading(percent: info.batteryPercent, source: .wifiAPI,
                                     raw: info.batteryRaw ?? "(no battery field)",
                                     detail: "GET /v1/props \"battery\"")
        CameraBatteryStore.shared.update(camera: camera, reading: reading)
    }

    /// While connected, refresh about every 45 s (the cheapest source first).
    private func startBatteryRefresh() {
        batteryTask?.cancel()
        guard case .readable = camera.batteryAvailability else { return }
        let camera = self.camera
        batteryTask = Task { [weak self] in
            // /v1/props was just read by load(); on connect only the Bluetooth value is added.
            if camera == .ricoh && RicohBLE.shared.isPaired && RicohBLE.shared.isConnected {
                _ = await RicohBLE.shared.refreshBattery()
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                if Task.isCancelled { return }
                await self?.refreshBatteryNow(reason: "periodic")
            }
        }
    }

    private func stopBatteryRefresh() {
        batteryTask?.cancel()
        batteryTask = nil
        CameraBatteryStore.shared.setLink(.wifi, connected: false, camera: camera)
    }

    /// Ricoh: Bluetooth Battery Level when the paired camera's Bluetooth link is up (no Wi-Fi traffic);
    /// otherwise `/v1/props` over the open Wi-Fi session (skipped while files are downloading).
    func refreshBatteryNow(reason: String) async {
        guard case .readable = camera.batteryAvailability else { return }
        if camera == .ricoh && RicohBLE.shared.isPaired && RicohBLE.shared.isConnected {
            if await RicohBLE.shared.refreshBattery() { return }
        }
        guard let client = activeClient, !isDownloading, !autoTransfer.isRunning else { return }
        do {
            let info = try await client.deviceInfo()
            recordBattery(from: info)
        } catch {
            CameraBatteryStore.shared.note(camera: camera, "Wi-Fi read (\(reason)) failed: \(CameraError.userMessage(for: error, baseURL: nil))")
        }
    }

    // MARK: Selection

    func toggleSelection(_ photo: RemotePhoto) {
        if selection.contains(photo.id) {
            selection.remove(photo.id)
        } else {
            selection.insert(photo.id)
        }
    }

    func selectAllVisible() {
        selection = Set(filteredPhotos.map(\.id))
    }

    // MARK: Downloads

    func downloadSelected() {
        let chosen = photos.filter { selection.contains($0.id) && !isWaitingForPhotos($0) }
        startDownloads(chosen)
    }

    /// Downloads everything new; files downloaded before but not in Photos yet are finished from
    /// this app's copies first (never skipped, never downloaded twice).
    func downloadAllNew() {
        startDownloads(importCandidates)
    }

    // MARK: Time left

    /// The app left or came back to the screen: time in the background does not count for the speed.
    func setDownloadInForeground(_ active: Bool) {
        guard isDownloading, downloadEstimate != nil else { return }
        if active { downloadEstimate?.resume(at: Date()) } else { downloadEstimate?.pause(at: Date()) }
        publishTimeLeft()
    }

    private func estimateProgress(file id: String, fraction: Double) {
        downloadEstimate?.progress(file: id, fraction: fraction, at: Date())
        publishTimeLeft()
    }

    private func estimateFinished(file id: String, bytes: Double) {
        downloadEstimate?.finished(file: id, bytes: bytes, at: Date())
        publishTimeLeft()
    }

    private func publishTimeLeft() {
        let text = downloadEstimate?.text
        if text != timeLeftText { timeLeftText = text }
    }

    /// The download ended: keep its speed for the next estimate (this session and this camera model).
    private func endEstimate() {
        estimateTicker?.cancel()
        estimateTicker = nil
        if let estimate = downloadEstimate {
            if let rate = estimate.measuredRate { sessionBytesPerSecond = rate }
            speedMemory.remember(camera, bytesPerSecond: estimate.measuredRate, sizes: estimate.sizes.downloadedAverage)
        }
        downloadEstimate = nil
        timeLeftText = nil
    }

    func cancelDownloads() {
        pausedForBackground = false
        backgroundNotice = nil
        resumeIDs = []
        downloadTask?.cancel()
    }

    /// iOS is ending the background time: stop the file in flight cleanly now (it stays new on the
    /// camera; nothing is marked failed), and pick the download up again when the app is back.
    private func pauseForBackground() {
        guard isDownloading else { return }
        pausedForBackground = true
        appendLog("Background time ended: pausing the download; it continues when the app is back.")
        downloadTask?.cancel()
    }

    /// Back in front after a pause: list the camera again (it may have slept or changed its files)
    /// and download what the paused run still had to do. Without the camera, it waits for the next
    /// connection.
    private func resumeAfterBackground() {
        guard pausedForBackground, !isDownloading, !isFinishingPending else { return }
        guard let client, isConnected else {
            statusMessage = WirelessDownloadWording.pausedConnect
            return
        }
        pausedForBackground = false
        let wanted = resumeIDs
        appendLog("Back in front: listing the camera to continue the paused download.")
        Task {
            do {
                let list = try await client.listPhotos()
                self.photos = CameraBrowserViewModel.sortedNewestFirst(list)
                self.refreshDeliveryState()
                let items = self.pausedDownloadItems(wanted: wanted)
                self.appendLog("Continuing the paused download: \(PhotosWording.items(items.count)) still to do.")
                if !items.isEmpty || self.pendingCount > 0 {
                    self.startDownloads(items, continuing: true)
                    self.backgroundNotice = WirelessDownloadWording.continued
                } else {
                    self.resumeIDs = []
                }
            } catch {
                self.pausedForBackground = true
                // The camera's own error goes to the log; the screen says what to do.
                self.appendLog("Continuing the paused download failed: \(CameraError.userMessage(for: error, baseURL: nil))")
                self.cameraLostAfterPause()
            }
        }
    }

    /// The camera did not answer when the app came back to a paused download (iOS left its Wi-Fi while the app
    /// was away). The screen used to go on saying "connected", with no way to continue but leaving the app and
    /// coming back. Now the connection shows as lost, with Connect: connecting again lists the camera and the
    /// paused download continues (`load`). The remaining files are still new on the camera.
    func cameraLostAfterPause() {
        pausedForBackground = true
        stopBatteryRefresh()
        client = nil
        thumbnails.reset(client: nil)
        connection = .failed(WirelessDownloadWording.pausedWake)
    }

    /// What a paused download still has to do: the files it was asked for that are on the camera and
    /// not finished. Not `newPhotos`: a file the person selected although it was rejected in Cull
    /// earlier (or downloaded before) is still theirs to get, and was dropped silently on resume.
    /// Files the paused part finished left `resumeIDs` as they finished.
    func pausedDownloadItems(wanted: Set<String>) -> [RemotePhoto] {
        WirelessResume.items(wanted: wanted, new: photos.filter { !isWaitingForPhotos($0) })
    }

    private func startDownloads(_ items: [RemotePhoto], continuing: Bool = false) {
        let hasPending = pendingCount > 0
        guard !isDownloading, !isFinishingPending, !autoTransfer.isRunning, let client, !items.isEmpty || hasPending else { return }
        isDownloading = true
        KeepAwake.begin(.wirelessDownload)
        let camera = self.camera
        let plan = WirelessDestination.plan(for: camera)
        let units = WirelessUnit.group(items)
        photoProgress.start(photos: units.count, continuing: continuing)
        totalCount = photoProgress.total
        completedCount = photoProgress.done
        currentFileProgress = 0
        currentFileName = nil
        // A continued import keeps what the paused part found.
        if !continuing {
            downloadErrors = []
            downloadNotes = []
        }
        statusMessage = nil
        lastSession = nil
        lastSessionVideosAdded = false
        clockWarning = nil
        thumbnails.isPaused = true
        pausedForBackground = false
        resumeIDs = Set(items.map(\.id))

        let transfer = self.transfer
        // Until iOS ends the background time, a locked phone keeps downloading; then it pauses cleanly.
        downloadBackground.begin(name: "CameraTransfer.\(camera.rawValue).download",
                                 title: "Downloading from \(camera.shortName)", subtitle: PhotosWording.items(items.count))
        downloadEstimate = WirelessDownloadEstimate(files: items, listed: photos, remembered: speedMemory.sizes(camera))
        if !Self.countsTowardSpeed(UIApplication.shared.applicationState) { downloadEstimate?.pause(at: Date()) }
        timeLeftText = downloadEstimate?.text
        // Now and then without progress too, so a stalled camera does not leave a figure counting down.
        estimateTicker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.downloadEstimate?.tick(at: Date())
                self.publishTimeLeft()
            }
        }

        downloadTask = Task {
            if hasPending { self.progressVerb = "Adding earlier downloads to Photos" }
            var session = await WirelessRun.run(
                camera: camera, units: units, plan: plan, transfer: transfer, finishPendingFirst: hasPending,
                download: { photo, destination in
                    // The app may leave, be suspended (iOS drops the camera's Wi-Fi then) and be back in front
                    // before the lost connection is reported: that still pauses (below), it is not a failure.
                    let departures = BackgroundCompute.departuresSoFar
                    do {
                        try await client.download(photo, to: destination, progress: { [weak self] fraction in
                            Task { @MainActor in
                                guard let self else { return }
                                self.currentFileProgress = fraction
                                self.estimateProgress(file: photo.id, fraction: fraction)
                                self.downloadBackground.report(done: self.completedCount, total: self.totalCount,
                                                               fileFraction: fraction, subtitle: self.currentFileName)
                            }
                        })
                        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.doubleValue ?? 0
                        await MainActor.run { self.estimateFinished(file: photo.id, bytes: size) }
                    } catch {
                        // iOS left the camera's Wi-Fi while the app was in the background: pause (the
                        // file stays new on the camera) instead of failing every remaining file.
                        if LeaveAppPolicy.pausesInsteadOfFailing(connectionLost: WirelessTransfer.isConnectionLoss(error),
                                                                 appInBackground: BackgroundCompute.leftTheApp(since: departures)) {
                            self.pauseForBackground()
                            throw CancellationError()
                        }
                        throw error
                    }
                },
                pendingFinished: { self.refreshDeliveryState() },
                willStart: { unit in
                    self.currentFileName = unit.raw == nil ? unit.primary.filename : "\(unit.primary.filename) + RAW"
                    self.currentFileProgress = 0
                    self.progressVerb = WirelessDestination.progressVerb(destination: plan.destination, goesToPhotos: plan.goesToPhotos(unit))
                },
                didFinish: { unit, result in
                    // A pair whose RAW check is still to come is in Photos: not a problem (checked when
                    // the download ends).
                    if let row = WirelessProblemWording.row(result) { self.downloadErrors.append(row) }
                    switch result.outcome {
                    case .inPhotos, .keptInApp:
                        for file in unit.files { self.selection.remove(file.id) }
                    case .waitingForPhotos where result.isRAWCheckPending:
                        for file in unit.files { self.selection.remove(file.id) }
                    case .downloadFailed, .waitingForPhotos, .cancelled:
                        break
                    }
                    // Done (in Photos, in this app, or waiting with this app's copy): a resume after a
                    // pause does not take it again. Failed or stopped files stay to be tried again.
                    switch result.outcome {
                    case .inPhotos, .keptInApp, .waitingForPhotos:
                        for file in unit.files { self.resumeIDs.remove(file.id) }
                    case .downloadFailed, .cancelled:
                        break
                    }
                    self.downloadEstimate?.dropped(files: unit.files.map(\.id), at: Date())
                    if let note = result.note { self.downloadErrors.append(note) }
                    self.refreshDeliveryState()
                    if result.outcome != .cancelled { self.photoProgress.finishedOne() }
                    self.completedCount = self.photoProgress.done
                    self.currentFileProgress = 0
                    LiveActivityKeepAwake.report(.wirelessDownload, done: self.completedCount, total: self.totalCount, phase: self.currentFileName)
                })
            self.endEstimate()
            // The end-of-download RAW check: a pair it could not confirm says why; one it could not
            // run yet is a note, not a problem.
            for result in session.results where result.isPair {
                if case .waitingForPhotos = result.outcome, !result.isRAWCheckPending,
                   let row = WirelessProblemWording.row(result), !self.downloadErrors.contains(row) {
                    self.downloadErrors.append(row)
                }
            }
            if let note = WirelessProblemWording.checkLater(pairs: session.results.filter(\.isRAWCheckPending).count) {
                self.downloadNotes = [note]
            }
            let paused = self.pausedForBackground && session.cancelled
            if !paused { self.pausedForBackground = false }
            session.pausedForBackground = paused
            session.endedAt = Date()
            session.record()
            self.lastSession = session
            // Paused: what was done, then the pause once (it was said twice: "… paused while the app was in the
            // background: 3 items not done yet. The download paused because the app was in the background. …").
            let done = session.summaryLine(includingStop: false)
            self.statusMessage = paused
                ? (done.isEmpty ? "" : done + ". ") + WirelessDownloadWording.pausedLine
                : session.line
            if !paused { self.backgroundNotice = nil }
            let dates = session.results.filter { !$0.localFiles.isEmpty }.compactMap(\.captureDate)
            self.clockWarning = CameraClockCheck.check(dates: dates)
            for line in session.logLines.prefix(200) { self.appendLog(line) }
            self.isDownloading = false
            let copied = session.results.filter { result in
                switch result.outcome {
                case .inPhotos, .keptInApp: return true
                default: return false
                }
            }.count
            WirelessDownloadBackground.notifyIfAllowed(
                LeaveAppPolicy.wirelessNotification(camera: camera.shortName, appInBackground: BackgroundCompute.isBackground,
                                                    paused: paused, cancelledByPerson: session.cancelled && !paused,
                                                    requested: session.requested, copied: copied,
                                                    failed: session.downloadFailures.count, waiting: session.waiting.count),
                id: session.id)
            self.downloadBackground.finish(paused ? .paused : session.cancelled ? .cancelled : (self.downloadErrors.isEmpty ? .success : .failure))
            if !paused { LiveActivityKeepAwake.finish(.wirelessDownload, outcome: session.cancelled ? .cancelled : (self.downloadErrors.isEmpty ? .success : .failure)) }
            KeepAwake.end(.wirelessDownload)
            if !paused { self.resumeIDs = [] }
            self.refreshDeliveryState()
            self.currentFileName = nil
            self.thumbnails.isPaused = false
            if self.selection.isEmpty {
                self.isSelecting = false
            }
            if paused {
                // Back in front already (the app returned before the stopped file had wound down).
                if UIApplication.shared.applicationState == .active { self.resumeAfterBackground() }
            } else {
                await self.refreshBatteryNow(reason: "after download")
            }
        }
    }
}

/// What a camera file's tile and preview say.
enum RemoteDeliveryState: Equatable, Sendable {
    case new
    /// Not downloaded; rejected in Cull earlier (not counted as new).
    case rejectedEarlier
    /// Downloaded into this app, not in Photos yet (it will be added from this app's copy).
    case waitingForPhotos
    /// Read back from Photos.
    case inPhotos
    /// Sent to Photos with add-only access (cannot be confirmed).
    case sentToPhotos
    /// Kept in this app (its destination).
    case inThisApp
    /// Marked downloaded by an earlier version (no record of where it went).
    case downloadedBefore

    var label: String {
        switch self {
        case .new: return "Not downloaded yet"
        case .rejectedEarlier: return "Rejected earlier, not downloaded"
        case .waitingForPhotos: return "Downloaded, not in Photos yet (kept in this app)"
        case .inPhotos: return "In Photos"
        case .sentToPhotos: return "Sent to Photos (cannot confirm with add-only access)"
        case .inThisApp: return "Kept in this app"
        case .downloadedBefore: return "Downloaded before"
        }
    }

    var isDone: Bool {
        switch self {
        case .new, .rejectedEarlier, .waitingForPhotos: return false
        default: return true
        }
    }
}

/// What the Wi-Fi download panel says about leaving the app. Wording only.
enum WirelessDownloadWording {
    /// Always on the download panel while it runs: what leaving the app does on this iOS version
    /// (see `LeaveAppPolicy`).
    static var keepOpen: String { LeaveAppPolicy.line(.wirelessDownload) }
    /// After a pause in the background, once the download went on again.
    static let continued = "The download paused while the app was in the background, and continued when you came back."
    /// Added to the result line when the download paused.
    static let pausedLine = "The download paused because the app was in the background. It continues when you come back to the app."
    /// Paused, and the camera is not connected now.
    static let pausedConnect = "The download paused while the app was in the background. Photos already copied are safe. Connect to the camera to continue: the remaining files are still new on it."
    /// Paused, and the camera did not answer when the app came back.
    static let pausedWake = "The download paused while the app was in the background. Photos already copied are safe. Wake the camera, then connect to continue: the remaining files are still new on it."
}
