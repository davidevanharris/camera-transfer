import Foundation
import UIKit
import Observation

/// Observes the phone's battery (UIDevice battery monitoring).
@MainActor
@Observable
final class PhoneBatteryMonitor {
    static let shared = PhoneBatteryMonitor()

    /// 0...100, or nil when unknown (the Simulator reports -1).
    private(set) var percent: Int?
    /// Charging or full.
    private(set) var isCharging = false

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        refresh()
        let center = NotificationCenter.default
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            }
            observers.append(token)
        }
    }

    func refresh() {
        let level = UIDevice.current.batteryLevel
        percent = level < 0 ? nil : Int((level * 100).rounded())
        let state = UIDevice.current.batteryState
        isCharging = state == .charging || state == .full
    }

    func decision(for camera: CameraBatteryReading, mode: AutoTransferMode? = nil) -> TransferDecision {
        refresh()
        return TransferPolicy.evaluate(mode: mode ?? AutoTransferSettings.mode(),
                                       phonePercent: percent,
                                       phoneCharging: isCharging,
                                       camera: camera,
                                       allowWhenCameraBatteryUnknown: AutoTransferSettings.allowWhenCameraBatteryUnknown())
    }
}

/// Lets the app finish an in-flight file for a short time after going to the background. When that
/// time runs out, `onExpire` runs (before iOS suspends the app): the work pauses cleanly there.
@MainActor
final class BackgroundTaskBox {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    /// Called when iOS ends the background time (the work should stop cleanly now).
    var onExpire: (() -> Void)?

    func begin(_ name: String) {
        end()
        identifier = GraceTime.begin(name) { [weak self] in
            self?.expire()
        }
    }

    /// What the expiration handler does (tests call it directly).
    func expire() {
        end()
        onExpire?()
    }

    var isHeld: Bool { identifier != .invalid }

    func end() {
        guard identifier != .invalid else { return }
        GraceTime.end(identifier)
        identifier = .invalid
    }
}

/// What a camera tab provides to its auto-transfer coordinator.
@MainActor
protocol AutoTransferHost: AnyObject {
    /// Wakes / reaches the camera and returns a ready client (Ricoh: BLE wake, join, ping).
    func autoTransferPrepareClient() async throws -> CameraClient
    func autoTransferCameraBattery(info: CameraDeviceInfo?) -> CameraBatteryReading
    func autoTransferFinish(client: CameraClient) async
    func autoTransferDidSave(_ photo: RemotePhoto)
    /// Called with every device-info answer read during auto-transfer (battery refresh).
    func autoTransferDidReadInfo(_ info: CameraDeviceInfo)
    /// The camera could not be reached (wake or Wi-Fi join failed): nothing is tried again by itself.
    func autoTransferCouldNotReachCamera()
}

extension AutoTransferHost {
    func autoTransferDidReadInfo(_ info: CameraDeviceInfo) {}
    func autoTransferCouldNotReachCamera() {}
}

/// Polls a camera for new shots and sends their full-size JPEGs to Photos (add-only) while the
/// transfer policy allows. Runs only while the app is active; an in-flight file may finish in the
/// background thanks to a background task, nothing more.
@MainActor
@Observable
final class AutoTransferCoordinator {
    /// Facts only; the words are `AutoTransferWording`'s.
    enum Phase: Equatable {
        case idle
        case connecting
        /// The camera stopped answering; trying again.
        case retrying
        case polling
        case transferring(String)
        /// Held back by the battery rule (the policy's own sentence).
        case paused(String)
        case failed(AutoTransferFailure)
        case stopped(AutoTransferStopReason)
    }

    let camera: CameraModel
    private(set) var phase: Phase = .idle
    private(set) var isRunning = false
    /// New JPEGs added to Photos (this app session).
    private(set) var transferredCount = 0
    /// New JPEGs kept in this app only, because that is the chosen destination (this app session).
    private(set) var keptInAppCount = 0
    /// Making way for the person's own Connect or Import: stops after the file in flight.
    private(set) var yielding: AutoTransferYieldPurpose?
    /// Where the photos of the current (or last) run go.
    private(set) var destination: WirelessDestination = .photos
    private(set) var lastError: String?

    @ObservationIgnored weak var host: AutoTransferHost?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var stopAfterCurrent = false
    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let background = BackgroundTaskBox()
    /// Held from leaving the app until the run has ended, camera clean-up included (`autoTransferFinish`: end the
    /// camera's session, turn its Wi-Fi off, forget its network). The per-file time above is handed back as each
    /// file ends, so the clean-up, and a leave during the wait between polls, used to run with no time at all:
    /// iOS could suspend the app with the phone still joined to the camera's Wi-Fi.
    @ObservationIgnored private let windDown = BackgroundTaskBox()
    @ObservationIgnored private let wireless: WirelessTransfer
    @ObservationIgnored private let deliveries: AppFileDeliveries
    /// This connection's results (one Import History entry per connection).
    @ObservationIgnored private var session: WirelessSession?
    /// Camera files that failed this connection (not retried every poll).
    @ObservationIgnored private var failedKeys: [String: Int] = [:]
    /// The last connection's result.
    private(set) var lastSessionLine: String?
    /// iOS ended the background time and the run was stopped: it starts again when the app is back.
    @ObservationIgnored private var pausedForBackground = false
    /// The app came back while a paused (or pausing) run was still ending: start again when it has.
    @ObservationIgnored private var restartTrigger: String?
    /// A file is being copied (or an earlier one finished into Photos): making way waits for it.
    @ObservationIgnored private var fileInFlight = false
    /// What runs once the run has made way (the person's Connect or Import).
    @ObservationIgnored private var afterYield: (() -> Void)?

    private static let pollInterval: UInt64 = 3_000_000_000
    private static let maxConsecutiveFailures = 5

    init(camera: CameraModel, store: LibraryStore = .shared, deliveries: AppFileDeliveries = .shared) {
        self.camera = camera
        self.store = store
        self.deliveries = deliveries
        self.wireless = WirelessTransfer(camera: camera, store: store, deliveries: deliveries)
        background.onExpire = { [weak self] in
            self?.pauseForBackground()
        }
        windDown.onExpire = { [weak self] in
            self?.pauseForBackground()
        }
    }

    /// The state as the person sees it (`AutoTransferWording`).
    func state(userHasCamera: Bool, mode: AutoTransferMode = AutoTransferSettings.mode()) -> AutoTransferState {
        AutoTransferWording.state(.init(mode: mode, isRunning: isRunning, phase: phase, yielding: yielding,
                                        userHasCamera: userHasCamera, destination: destination,
                                        addedToPhotos: transferredCount, keptInApp: keptInAppCount))
    }

    func start(trigger: String) {
        if isRunning {
            // Back in front while a run winds down for the background: keep it going, or start
            // again as soon as it has ended.
            if stopAfterCurrent || pausedForBackground {
                stopAfterCurrent = false
                restartTrigger = trigger
                windDown.end()
            }
            return
        }
        guard AutoTransferSettings.mode() != .manual else { return }
        isRunning = true
        pausedForBackground = false
        restartTrigger = nil
        stopAfterCurrent = false
        lastError = nil
        yielding = nil
        afterYield = nil
        destination = AutoTransferDestination.resolve(WirelessDestination.current())
        phase = .connecting
        task = Task { [weak self] in
            await self?.run()
        }
    }

    func stop(_ reason: AutoTransferStopReason = .byYou) {
        restartTrigger = nil
        pausedForBackground = false
        task?.cancel()
        task = nil
        if isRunning {
            phase = .stopped(reason)
        }
    }

    /// The person asked for the camera (Connect or Import): stop after the file in flight, never in the
    /// middle of one, then run `action`. Runs `action` at once when nothing is running. Asking again
    /// while it makes way replaces the action (one Import, not two).
    func yield(for purpose: AutoTransferYieldPurpose, then action: @escaping () -> Void) {
        guard isRunning else {
            action()
            return
        }
        yielding = purpose
        afterYield = action
        restartTrigger = nil
        if AutoTransferYieldRule.action(fileInFlight: fileInFlight) == .stopNow {
            task?.cancel()
        }
    }

    /// Called when the app goes to the background: finish the current file, then stop.
    func stopAfterCurrentFile() {
        stopAfterCurrent = true
        // Begun here, inside didEnterBackground: a later hop could come after iOS suspended the app.
        if isRunning { windDown.begin("CameraTransfer.\(camera.rawValue).autoTransferWindDown") }
    }

    /// Background time held for the wind-down (tests).
    var holdsWindDownTime: Bool { windDown.isHeld }

    /// iOS ends the background time: stop the file in flight cleanly now (it stays new on the camera,
    /// nothing is marked failed) instead of letting it fail after the app is suspended.
    private func pauseForBackground() {
        guard isRunning, !pausedForBackground else { return }
        pausedForBackground = true
        phase = .stopped(.background)
        task?.cancel()
    }

    private func decision(info: CameraDeviceInfo?) -> TransferDecision {
        let reading = host?.autoTransferCameraBattery(info: info) ?? .unknown
        return PhoneBatteryMonitor.shared.decision(for: reading)
    }

    private func run() async {
        session = WirelessSession(camera: camera, origin: .autoTransfer)
        failedKeys = [:]
        var endedForBackground = false
        defer {
            isRunning = false
            task = nil
            fileInFlight = false
            background.end()
            windDown.end()
            if pausedForBackground { session?.pausedForBackground = true }
            recordSession()
            let again = restartTrigger
            let paused = pausedForBackground || endedForBackground
            restartTrigger = nil
            pausedForBackground = false
            if let action = afterYield {
                // Made way for the person: their Connect or Import goes on now; no restart.
                phase = .stopped(.forYou)
                yielding = nil
                afterYield = nil
                action()
            } else if let again, paused {
                start(trigger: again)
            }
        }
        guard let host = self.host else { return }

        // Check the phone side before waking anything up.
        let early = PhoneBatteryMonitor.shared.decision(for: .notApplicable)
        if !early.allowed {
            phase = .paused(early.reason)
            return
        }

        let client: CameraClient
        do {
            phase = .connecting
            client = try await host.autoTransferPrepareClient()
        } catch {
            if !Task.isCancelled {
                phase = .failed(.unreachable(CameraError.userMessage(for: error, baseURL: nil)))
                host.autoTransferCouldNotReachCamera()
            }
            return
        }
        if Task.isCancelled || yielding != nil {
            await host.autoTransferFinish(client: client)
            return
        }

        var info = try? await client.deviceInfo()
        if let info { host.autoTransferDidReadInfo(info) }
        // Downloads of an earlier connection that never reached Photos are finished first.
        fileInFlight = true
        let earlier = await wireless.finishPending()
        fileInFlight = false
        session?.results.append(contentsOf: earlier)
        var failures = 0
        var cycle = 0

        polling: while !Task.isCancelled && !stopAfterCurrent && yielding == nil {
            if AutoTransferSettings.mode() == .manual {
                phase = .stopped(.turnedOff)
                break
            }
            if cycle > 0 && cycle % 10 == 0, let fresh = try? await client.deviceInfo() {
                info = fresh
                host.autoTransferDidReadInfo(fresh)
            }
            cycle += 1

            let gate = decision(info: info)
            if !gate.allowed {
                phase = .paused(gate.reason)
                break
            }

            do {
                let list = try await client.listPhotos()
                let baseline: Set<String>
                if let existing = store.baselineIDs(for: camera) {
                    baseline = existing
                } else {
                    // First listing since arming: everything already on the card is "old".
                    baseline = AutoTransferKeys.record(list)
                    store.setBaseline(baseline, for: camera)
                }
                // Known by path + size + date: a new shot that reuses a path (after a format, a
                // counter reset, or OM names repeating each year) is new (finding 13).
                var baselineIndex = AutoTransferKeys.Index(baseline)
                // Paths recorded by older versions without size and date are pinned to the file at that
                // path in this listing, so a later, different shot at the same path is new (audit L8).
                let baselineUpgrade = AutoTransferKeys.upgradeLegacy(baseline, listing: list)
                if !baselineUpgrade.isEmpty {
                    store.setBaseline(baseline.union(baselineUpgrade), for: camera)
                    baselineIndex = AutoTransferKeys.Index(baseline.union(baselineUpgrade))
                }
                let downloadedKeys = store.downloadedIDs(for: camera)
                let downloadedUpgrade = AutoTransferKeys.upgradeLegacy(downloadedKeys, listing: list)
                for key in downloadedUpgrade { store.markDownloaded(key, camera: camera) }
                let downloadedIndex = AutoTransferKeys.Index(downloadedKeys.union(downloadedUpgrade))
                // Waiting for Photos (a copy is in this app) or failed twice this connection: not again.
                let pendingKeys = deliveries.pendingKeys(camera: camera)
                // Rejected in Cull earlier: not new here either.
                let rejected = ReviewPairRule.rejectedCameraFiles(list, index: ReviewHistoryStore.shared.index())
                let fresh = list
                    .filter { $0.kind == .jpeg && !baselineIndex.isKnown($0) && !downloadedIndex.isKnown($0) && !rejected.contains($0.id) }
                    .filter { !pendingKeys.contains($0.id) && (failedKeys[AutoTransferKeys.key($0)] ?? 0) < 2 }
                    .sorted { lhs, rhs in
                        if let l = lhs.date, let r = rhs.date, l != r { return l < r }
                        return lhs.id < rhs.id
                    }
                for photo in fresh {
                    if Task.isCancelled || yielding != nil { break polling }
                    let fileGate = decision(info: info)
                    if !fileGate.allowed {
                        phase = .paused(fileGate.reason)
                        break polling
                    }
                    phase = .transferring(photo.filename)
                    try await transfer(photo, with: client)
                    if stopAfterCurrent || yielding != nil { break polling }
                }
                if !fresh.isEmpty, let after = try? await client.deviceInfo() {
                    // Battery after transferring.
                    info = after
                    host.autoTransferDidReadInfo(after)
                }
                failures = 0
                phase = .polling
            } catch {
                if Task.isCancelled { break }
                failures += 1
                lastError = CameraError.userMessage(for: error, baseURL: nil)
                if failures >= AutoTransferCoordinator.maxConsecutiveFailures {
                    phase = .failed(.lost(lastError ?? ""))
                    lastError = nil
                    // The camera was lost: opening the app again does not try by itself either.
                    host.autoTransferCouldNotReachCamera()
                    break
                }
                phase = .retrying
            }

            do {
                try await Task.sleep(nanoseconds: AutoTransferCoordinator.pollInterval)
            } catch {
                break
            }
        }

        if stopAfterCurrent && yielding == nil {
            endedForBackground = true
            phase = .stopped(.background)
        }
        await host.autoTransferFinish(client: client)
    }

    /// Downloads the full-size JPEG, checks it, and (destination Photos) adds it to Photos and reads it
    /// back. Only a copy that Photos confirmed is deleted from this app (unless "Keep a copy in the app
    /// folder" is on); a file that did not reach Photos, or cannot be confirmed (add-only access), stays
    /// in this app. With the destination "Keep in This App Only" the file stays in this app.
    private func transfer(_ photo: RemotePhoto, with client: CameraClient) async throws {
        background.begin("CameraTransfer.\(camera.rawValue).\(photo.filename)")
        fileInFlight = true
        defer {
            fileInFlight = false
            background.end()
        }

        let plan = WirelessPlan(destination: destination, videosToPhotos: true)
        let result = await wireless.transfer(WirelessUnit(primary: photo, raw: nil), plan: plan) { photo, destination in
            try await client.download(photo, to: destination, progress: { _ in })
        }
        session?.results.append(result)
        switch result.outcome {
        case .inPhotos(let check):
            host?.autoTransferDidSave(photo)
            transferredCount += 1
            if check == .confirmed && !AutoTransferSettings.keepCopy() {
                for url in result.localFiles { try? store.deleteFile(at: url) }
            }
        case .keptInApp:
            host?.autoTransferDidSave(photo)
            keptInAppCount += 1
        case .waitingForPhotos(let reason):
            if !result.isRAWCheckPending {
                lastError = "\(photo.filename) is not in Photos yet (kept in this app): \(reason)"
            }
        case .downloadFailed(let reason):
            failedKeys[AutoTransferKeys.key(photo), default: 0] += 1
            lastError = "\(photo.filename): \(reason)"
        case .cancelled:
            throw CancellationError()
        }
    }

    private func recordSession() {
        guard var finished = session, finished.hasAnything else { return }
        finished.endedAt = Date()
        finished.record()
        lastSessionLine = finished.line
        session = nil
    }
}

/// What auto-transfer remembers about a camera file: its path plus size and date, so a different
/// shot at a reused path is never taken for one already transferred (finding 13).
enum AutoTransferKeys {
    static func key(_ photo: RemotePhoto) -> String {
        let size = photo.size.map { String($0) } ?? "?"
        let date = photo.date.map { String(Int64($0.timeIntervalSince1970.rounded(.down))) } ?? "?"
        return "\(photo.id)|\(size)|\(date)"
    }

    /// Keys for a listing (the paths too, for screens that show "downloaded" by path).
    static func record(_ photos: [RemotePhoto]) -> Set<String> {
        Set(photos.map(key(_:))).union(photos.map(\.id))
    }

    /// Full keys (path + size + date) for the files of `listing` whose path `keys` knows only by
    /// path (recorded by older versions). Recording them pins each such path to the file there now,
    /// so a different shot later at that path is no longer taken as known (audit L8).
    static func upgradeLegacy(_ keys: Set<String>, listing: [RemotePhoto]) -> Set<String> {
        let index = Index(keys)
        var upgrades: Set<String> = []
        for photo in listing where keys.contains(photo.id) && !index.keyedPaths.contains(photo.id) {
            upgrades.insert(key(photo))
        }
        return upgrades
    }

    /// A set of recorded keys, indexed once per listing.
    struct Index {
        let keys: Set<String>
        /// Paths that have at least one key with size and date.
        let keyedPaths: Set<String>

        init(_ keys: Set<String>) {
            self.keys = keys
            var paths: Set<String> = []
            for key in keys {
                let parts = key.components(separatedBy: "|")
                if parts.count >= 3 { paths.insert(parts.dropLast(2).joined(separator: "|")) }
            }
            keyedPaths = paths
        }

        /// The very file (same path, size and date) was recorded; or only its path was, by a version
        /// that did not record more (kept as known, as before).
        func isKnown(_ photo: RemotePhoto) -> Bool {
            if keys.contains(AutoTransferKeys.key(photo)) { return true }
            return keys.contains(photo.id) && !keyedPaths.contains(photo.id)
        }
    }

    /// What the camera page counts as downloaded: by path, except that a path recorded with a size
    /// is known only for that size, so a new shot at a reused path (after a format or a counter
    /// reset) shows as new. Sizes, not dates: listed dates follow the phone's time zone.
    struct DownloadedIndex {
        private let sizesByPath: [String: Set<String>]

        init(_ keys: Set<String>) {
            var sizes: [String: Set<String>] = [:]
            for key in keys {
                let parts = key.components(separatedBy: "|")
                guard parts.count >= 3 else { continue }
                let size = parts[parts.count - 2]
                guard size != "?" else { continue }
                sizes[parts.dropLast(2).joined(separator: "|"), default: []].insert(size)
            }
            sizesByPath = sizes
        }

        /// `ids` is the live set (this index only adds the sizes recorded when it was built).
        func contains(_ photo: RemotePhoto, in ids: Set<String>) -> Bool {
            if ids.contains(AutoTransferKeys.key(photo)) { return true }
            guard ids.contains(photo.id) else { return false }
            guard let size = photo.size, let recorded = sizesByPath[photo.id], !recorded.isEmpty else { return true }
            return recorded.contains(String(size))
        }
    }

    /// `destination`, or the same name in a numbered sibling folder when a file is already there.
    static func freeDestination(_ destination: URL, fileManager: FileManager = .default) -> URL {
        guard fileManager.fileExists(atPath: destination.path) else { return destination }
        let name = destination.lastPathComponent
        let folder = destination.deletingLastPathComponent()
        let parent = folder.deletingLastPathComponent()
        var n = 2
        while true {
            let candidate = parent.appendingPathComponent("\(folder.lastPathComponent) (\(n))", isDirectory: true)
                .appendingPathComponent(name)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }
}
