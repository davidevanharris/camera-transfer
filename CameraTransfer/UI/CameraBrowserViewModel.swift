import SwiftUI
import UIKit
import Observation

enum RicohConnectError: LocalizedError {
    case manualJoinRequired(ssid: String, passphrase: String?, reason: String)

    var errorDescription: String? {
        switch self {
        case .manualJoinRequired(let ssid, _, let reason):
            return "Join the camera's Wi-Fi \"\(ssid)\" manually in Settings > Wi-Fi. \(reason)"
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
    }

    let camera: CameraModel

    var connection: ConnectionState = .idle
    /// The step currently running while connecting (shown under the Connect button).
    var stage: String?
    var cameraInfo: CameraDeviceInfo?
    var photos: [RemotePhoto] = []
    var filter: Filter = .all
    var isSelecting = false
    var selection: Set<String> = []
    var downloadedIDs: Set<String> = []
    var log: [String] = []

    var isDownloading = false
    var currentFileName: String?
    var currentFileProgress: Double = 0
    var completedCount = 0
    var totalCount = 0
    var downloadErrors: [String] = []
    var statusMessage: String?

    let thumbnails = RemoteThumbnailLoader()
    let autoTransfer: AutoTransferCoordinator
    @ObservationIgnored private var client: CameraClient?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    @ObservationIgnored private var powerTask: Task<Void, Never>?
    @ObservationIgnored private var batteryTask: Task<Void, Never>?
    /// DJI: the Bluetooth wake link, kept open (with a keepalive) until the Wi-Fi datalink is up.
    @ObservationIgnored private var djiWake: DJIMediaWake?
    /// DJI: the camera asks the user to confirm pairing on its screen.
    var djiApprovalPending = false
    private let store: LibraryStore

    init(camera: CameraModel, store: LibraryStore = .shared) {
        self.camera = camera
        self.store = store
        self.autoTransfer = AutoTransferCoordinator(camera: camera, store: store)
        self.downloadedIDs = store.downloadedIDs(for: camera)
        self.autoTransfer.host = self
        if camera == .ricoh {
            listenForRicohPowerOn()
        }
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
        case .newOnly: return photos.filter { !downloadedIDs.contains($0.id) }
        }
    }

    var newPhotos: [RemotePhoto] {
        photos.filter { !downloadedIDs.contains($0.id) }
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
        guard !isBusy else { return }
        startConnect(useBluetooth: camera == .ricoh || camera == .djiAction6)
    }

    /// Joins the Wi-Fi from a decoded camera QR code (OM System), then connects. Falls back to the
    /// manual-join card if iOS cannot join automatically.
    func joinFromQRCode(_ credentials: CameraQRCredentials) {
        guard !isBusy else { return }
        connection = .connecting
        appendLog("Joining \"\(credentials.ssid)\" from the camera's QR code (\(credentials.format))")
        connectTask = Task {
            self.setStage("Joining \"\(credentials.ssid)\"…")
            let result = await HotspotJoiner.join(ssid: credentials.ssid, passphrase: credentials.password.isEmpty ? nil : credentials.password)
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
        selection = []
        downloadedIDs = store.downloadedIDs(for: camera)
        connectTask = Task {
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
                try await self.load(newClient)
            } catch RicohConnectError.manualJoinRequired(let ssid, let passphrase, let reason) {
                if Task.isCancelled { return }
                self.setStage(nil)
                self.connection = .needsManualJoin(ssid: ssid, passphrase: passphrase, reason: reason)
            } catch {
                if Task.isCancelled { return }
                let message = CameraError.userMessage(for: error, baseURL: baseURL)
                self.appendLog("Failed: \(message)")
                self.setStage(nil)
                self.photos = []
                self.connection = .failed(message)
                self.stopBatteryRefresh()
            }
        }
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
        setStage("Waking the camera's Wi-Fi over Bluetooth…")
        let credentials = try await RicohBLE.shared.wakeWiFi()
        guard let passphrase = credentials.passphrase else {
            throw RicohConnectError.manualJoinRequired(
                ssid: credentials.ssid, passphrase: nil,
                reason: "The Wi-Fi password could not be read over Bluetooth (it may be encrypted). Use the password shown in the camera's Wi-Fi information screen.")
        }
        setStage("Joining \"\(credentials.ssid)\"…")
        var result = await HotspotJoiner.join(ssid: credentials.ssid, passphrase: passphrase)
        if case .failed(let reason) = result {
            // The camera's access point is sometimes not ready for the first join: wait and retry once.
            appendLog("First Wi-Fi join failed (\(reason)); retrying in 15 s")
            setStage("Waiting for the camera's Wi-Fi to come up…")
            try await Task.sleep(nanoseconds: 15_000_000_000)
            setStage("Joining \"\(credentials.ssid)\" again…")
            result = await HotspotJoiner.join(ssid: credentials.ssid, passphrase: passphrase)
        }
        if case .failed(let reason) = result {
            appendLog("Automatic join failed: \(reason)")
            throw RicohConnectError.manualJoinRequired(ssid: credentials.ssid, passphrase: passphrase, reason: reason)
        }
        let newClient = makeClient(baseURL: baseURL)
        setStage("Waiting for the camera to answer…")
        try await newClient.waitUntilReachable(timeout: 20)
        return newClient
    }

    // MARK: DJI (experimental Wi-Fi path)

    /// BLE pairing and wake, Wi-Fi credentials, join (one retry), then the datalink.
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
        setStage("Joining \"\(credentials.ssid)\"…")
        var result = await HotspotJoiner.join(ssid: credentials.ssid, passphrase: credentials.password)
        if case .failed(let reason) = result {
            // The access point can take a while to appear; the second attempt usually works (osmo-sync).
            appendLog("First Wi-Fi join failed (\(reason)); retrying in 8 s")
            setStage("Waiting for the camera's Wi-Fi to come up…")
            try await Task.sleep(nanoseconds: 8_000_000_000)
            setStage("Joining \"\(credentials.ssid)\" again…")
            result = await HotspotJoiner.join(ssid: credentials.ssid, passphrase: credentials.password)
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

    /// Called when the app becomes active or the auto mode changes.
    func appBecameActive() {
        guard AutoTransferSettings.mode() != .manual, !isDownloading, connection != .connecting else { return }
        if camera == .ricoh && !RicohBLE.shared.isPaired { return }
        if camera == .djiAction6 && !DJIIdentityStore.isMediaPaired() { return }
        autoTransfer.start(trigger: "app opened")
    }

    func startAutoTransfer() {
        guard !isDownloading, connection != .connecting else { return }
        autoTransfer.start(trigger: "manual start")
    }

    private func listenForRicohPowerOn() {
        let stream = RicohBLE.shared.powerStateStream
        powerTask = Task { [weak self] in
            for await poweredOn in stream {
                guard let self else { break }
                if poweredOn && UIApplication.shared.applicationState == .active {
                    self.appendLog("Camera switched on (Bluetooth notification)")
                    if AutoTransferSettings.mode() != .manual && !self.isDownloading && self.connection != .connecting {
                        self.autoTransfer.start(trigger: "camera switched on")
                    }
                }
            }
        }
    }

    func autoTransferPrepareClient() async throws -> CameraClient {
        guard let baseURL = AppDefaults.baseURL(for: camera) else {
            throw CameraError.invalidBaseURL("Settings")
        }
        if camera == .djiAction6 {
            return DJIIdentityStore.isMediaPaired()
                ? try await prepareDJIOverBluetooth(baseURL: baseURL)
                : try await prepareDJIDirect(baseURL: baseURL)
        }
        let client: CameraClient
        if camera == .ricoh && RicohBLE.shared.isPaired {
            client = try await prepareRicohOverBluetooth(baseURL: baseURL)
        } else {
            client = try await prepareDirect(baseURL: baseURL)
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
    }

    func autoTransferDidSave(_ photo: RemotePhoto) {
        downloadedIDs.insert(photo.id)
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
        let chosen = photos.filter { selection.contains($0.id) }
        startDownloads(chosen)
    }

    func downloadAllNew() {
        startDownloads(newPhotos)
    }

    func cancelDownloads() {
        downloadTask?.cancel()
    }

    private func startDownloads(_ items: [RemotePhoto]) {
        guard !isDownloading, !autoTransfer.isRunning, let client, !items.isEmpty else { return }
        isDownloading = true
        totalCount = items.count
        completedCount = 0
        currentFileProgress = 0
        currentFileName = nil
        downloadErrors = []
        statusMessage = nil
        thumbnails.isPaused = true

        let camera = self.camera
        let store = self.store
        let exportAfterDownload = WirelessDestination.current().destination == .photos
        let albumTitle: String? = PhotoAlbums.isEnabled() && PhotoAccess.hasFullLibrary() ? PhotoAlbums.chosenTitle() : nil
        let folderPath = AppIdentity.filesPath(camera.folderName)
        // DJI videos follow the importer's video options (off by default; see ImportOptions).
        let exportVideos = camera == .djiAction6 ? ImportOptions.load().addsWiFiVideosToPhotos : true

        downloadTask = Task {
            var saved: [URL] = []
            var wasCancelled = false
            for photo in items {
                if Task.isCancelled {
                    wasCancelled = true
                    break
                }
                self.currentFileName = photo.filename
                self.currentFileProgress = 0
                // Never overwrites a file already kept under that name (finding 13).
                let destination = AutoTransferKeys.freeDestination(store.destination(for: photo, camera: camera))
                do {
                    try await client.download(photo, to: destination, progress: { [weak self] fraction in
                        Task { @MainActor in
                            self?.currentFileProgress = fraction
                        }
                    })
                    store.markDownloaded(photo.id, camera: camera)
                    store.markDownloaded(AutoTransferKeys.key(photo), camera: camera)
                    self.downloadedIDs.insert(photo.id)
                    self.selection.remove(photo.id)
                    saved.append(destination)
                } catch {
                    if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                        wasCancelled = true
                        break
                    }
                    self.downloadErrors.append("\(photo.filename): \(CameraError.userMessage(for: error, baseURL: nil))")
                }
                self.completedCount += 1
                self.currentFileProgress = 0
            }

            var toExport = saved
            var notAdded = 0
            var videoNote = ""
            if !exportVideos {
                let videos = saved.filter { FileKind.classify(filename: $0.lastPathComponent) == .video }
                toExport = saved.filter { FileKind.classify(filename: $0.lastPathComponent) != .video }
                if exportAfterDownload && !videos.isEmpty {
                    notAdded += videos.count
                    videoNote = " Videos from this camera are added to Photos only if \u{201C}Add DJI Videos to Photos\u{201D} is on in the import options."
                }
            }
            var added: Int? = nil
            var exportError = ""
            if exportAfterDownload {
                added = 0
                if !toExport.isEmpty {
                    do {
                        let result = try await PhotoExporter.export(toExport, camera: camera)
                        added = result.added
                        notAdded += result.failures.count
                        self.downloadErrors.append(contentsOf: result.failures)
                    } catch {
                        notAdded += toExport.count
                        exportError = " " + CameraError.userMessage(for: error, baseURL: nil)
                    }
                }
            }
            let message = WirelessDestination.resultLine(saved: saved.count, requested: items.count, cancelled: wasCancelled,
                                                         addedToPhotos: added, notAdded: notAdded,
                                                         albumTitle: albumTitle, folder: folderPath) + videoNote + exportError

            self.statusMessage = message
            self.isDownloading = false
            await self.refreshBatteryNow(reason: "after download")
            self.currentFileName = nil
            self.thumbnails.isPaused = false
            if self.selection.isEmpty {
                self.isSelecting = false
            }
        }
    }
}
