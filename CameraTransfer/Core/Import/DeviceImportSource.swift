import Foundation
import CoreGraphics
#if canImport(ImageCaptureCore)
import ImageCaptureCore
#endif

// Automatic detection of cards in a card reader and cameras connected by USB, with ImageCaptureCore
// (iOS/iPadOS 13+). Apple documents for iOS: ICDeviceBrowser (requestContentsAuthorization iOS 14+,
// browsedDeviceTypeMask iOS 15.2+), ICCameraDevice (mediaFiles, requestDeleteFiles, mountPoint for
// mass storage, mediaPresentation iOS 14+), ICCameraFile.requestDownload(options:completion:) ->
// Progress?, requestThumbnailData / requestMetadataDictionary. The only Info.plist key Apple names for
// iOS is NSCameraUsageDescription; no entitlement is documented for iOS.

#if canImport(ImageCaptureCore)

/// Watches for cameras and card readers. Plain class: ImageCaptureCore calls its delegates on the main
/// thread; observers are notified on the main queue.
final class DeviceBrowserService: NSObject, ICDeviceBrowserDelegate {
    static let shared = DeviceBrowserService()

    private let browser = ICDeviceBrowser()
    private(set) var cameras: [ICCameraDevice] = []
    private(set) var authorizationText = "Not requested"
    private(set) var isRunning = false
    private var observers: [UUID: () -> Void] = [:]

    func observe(_ handler: @escaping () -> Void) -> UUID {
        let id = UUID()
        observers[id] = handler
        return id
    }

    func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    private func notify() {
        DispatchQueue.main.async {
            for handler in self.observers.values { handler() }
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        browser.delegate = self
        let mask = ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
        if let combined = ICDeviceTypeMask(rawValue: mask) {
            browser.browsedDeviceTypeMask = combined
        }
        browser.requestContentsAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                self.authorizationText = DeviceBrowserService.describe(status)
                self.browser.start()
                self.notify()
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        browser.stop()
        isRunning = false
    }

    /// Whether `describe` said access was refused (card reading cannot work until it is allowed).
    static func isOff(_ text: String) -> Bool {
        text == describe(.denied) || text == describe(.restricted)
    }

    static func describe(_ status: ICAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "Allowed"
        case .denied: return "Not allowed"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not determined"
        default: return status.rawValue
        }
    }

    // MARK: ICDeviceBrowserDelegate

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        if let camera = device as? ICCameraDevice, !cameras.contains(camera) {
            cameras.append(camera)
            ImportLog.shared.append("Detected \(camera.name ?? "a device") (\(camera.transportType ?? "unknown transport"))")
        }
        if !moreComing { notify() }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        cameras.removeAll { $0 == device }
        ImportLog.shared.append("Disconnected \(device.name ?? "a device")")
        if !moreGoing { notify() }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, deviceDidChangeName device: ICDevice) { notify() }
}

/// A camera or card found by ImageCaptureCore.
final class DeviceImportSource: NSObject, ImportSource, ICCameraDeviceDelegate {
    /// The device object. After the phone sleeps and wakes, ImageCaptureCore can hand the same card
    /// back as a new object: the source then adopts it (`adoptReturnedDevice`) and lists it again.
    private var currentDevice: ICCameraDevice
    var device: ICCameraDevice {
        lock.lock()
        defer { lock.unlock() }
        return currentDevice
    }
    private var relisting: Task<Void, Error>?
    let id: String
    let displayName: String
    let kindLabel: String
    private var filesByID: [String: ICCameraFile] = [:]
    /// Item ids of the current listing (with the storage folder; older id forms still resolve).
    private var ids = DeviceItemIDs()
    private let lock = NSLock()
    private var catalogComplete = false
    private var listingPercent: Int?

    var incompleteListingPercent: Int? {
        lock.lock()
        defer { lock.unlock() }
        return listingPercent
    }

    static func sourceID(of device: ICCameraDevice) -> String {
        "device:" + (device.uuidString ?? device.name ?? "device")
    }

    init(device: ICCameraDevice) {
        self.currentDevice = device
        // serialNumberString and persistentIDString are unavailable on iOS.
        let stable = device.uuidString ?? device.name ?? "device"
        id = "device:" + stable
        displayName = device.name ?? "Camera"
        if device.transportType == ICDeviceTransport.transportTypeMassStorage.rawValue {
            kindLabel = "Card or drive"
        } else {
            kindLabel = "Camera (USB)"
        }
        super.init()
    }

    var supportsDelete: Bool { !device.isLocked }
    var needsListingAfterSuspension: Bool { true }

    /// The listed file of `item` (also under the id form of older versions, when that is unambiguous),
    /// and only while it still has the listed size (audit finding 7).
    private func file(for item: ImportItem) throws -> ICCameraFile {
        lock.lock()
        defer { lock.unlock() }
        guard let id = ids.resolve(item.id), let file = filesByID[id] else { throw ImportSourceError.unknownItem(item.filename) }
        guard DeviceFileMatch.matches(item, size: Int64(file.fileSize)) else {
            throw ImportSourceError.unknownItem(item.filename)
        }
        return file
    }

    static func relativePath(of file: ICCameraFile) -> String {
        DeviceItemIDs.split(components(of: file)).path
    }

    /// The folders above DCIM (the card slot or storage of a camera), "" when there are none.
    static func storage(of file: ICCameraFile) -> String {
        DeviceItemIDs.split(components(of: file)).storage
    }

    private static func components(of file: ICCameraFile) -> [String] {
        var components: [String] = [file.name ?? file.originalFilename ?? "file"]
        var folder = file.parentFolder
        while let current = folder {
            if let name = current.name, !name.isEmpty { components.insert(name, at: 0) }
            folder = current.parentFolder
        }
        return components
    }

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] {
        try await listItems(progress: progress, found: { _ in })
    }

    func listItems(progress: @escaping (Int) -> Void, found: @escaping ([ImportItem]) -> Void) async throws -> [ImportItem] {
        device.delegate = self
        if #available(iOS 14.0, *) {
            device.mediaPresentation = .originalAssets
        }
        if !device.hasOpenSession {
            // A new session builds a new catalogue: "complete" from an earlier session (iOS closes
            // the session when the app is suspended, for example during an interrupted import) must
            // not end the wait at once, or the listing comes back with no files.
            resetCatalog()
            // A camera that never answers is given up on (the screen said "Reading" for ever): the
            // listing fails with a plain reason, and Try Again reads it again.
            let device = self.device
            // A slow camera is still working while its catalogue fills in: that counts as a sign of life.
            // Read on the main thread, where ImageCaptureCore changes it (the watchdog polls from another).
            let life = MainThreadSnapshot {
                Int64(max(0, device.contentCatalogPercentCompleted)) * 1_000_000 + Int64(device.mediaFiles?.count ?? 0)
            }
            try await DeviceRequestTimeout.openSession(name: displayName, signsOfLife: { life.value }) { answer in
                device.requestOpenSession(options: nil) { error in answer(error) }
            }
        }
        var map: [String: ICCameraFile] = [:]
        var assigner = DeviceItemIDs()
        var items: [ImportItem] = []
        var seen = Set<ObjectIdentifier>()
        // Turns the files the catalogue holds so far into items, once each, and publishes them.
        func collect() -> [ImportItem] {
            let files = (device.mediaFiles ?? []).compactMap { $0 as? ICCameraFile }
            var fresh: [ImportItem] = []
            for file in files where !seen.contains(ObjectIdentifier(file)) {
                seen.insert(ObjectIdentifier(file))
                let name = file.name ?? file.originalFilename ?? ""
                guard let kind = ImportMediaKind.classify(name) else { continue }
                let path = DeviceImportSource.relativePath(of: file)
                let id = assigner.assign(path: path, storage: DeviceImportSource.storage(of: file), handle: "\(file.ptpObjectHandle)")
                map[id] = file
                // ImageCaptureCore returns the EXIF date as a Date; it is assumed to have been read in the
                // device's local time zone and is turned back into the camera's naive clock reading.
                let capture = file.exifCreationDate.map { CaptureTimeReader.cameraClock(fromLocal: $0) }
                var item = ImportItem(id: id, filename: name, relativePath: path, kind: kind, size: Int64(file.fileSize),
                                      captureDate: capture, modified: file.fileModificationDate ?? file.modificationDate)
                if file.width > 0 { item.pixelWidth = file.width }
                if file.height > 0 { item.pixelHeight = file.height }
                items.append(item)
                fresh.append(item)
            }
            if !fresh.isEmpty {
                lock.lock()
                filesByID = map
                ids = assigner
                lock.unlock()
            }
            return fresh
        }
        // Wait for the complete catalogue, reporting the percentage as a negative number, and hand over
        // the files found so far on each pass. A camera still filling its catalogue is waited for (a big
        // card on a slow camera takes minutes); one that shows no progress for a minute, or has taken
        // `DeviceListingWait.total` in all, is cut short, and the list says it is incomplete.
        var wait = DeviceListingWait(now: StallGuard.monotonic())
        while !isCatalogComplete && device.contentCatalogPercentCompleted < 100 {
            try Task.checkCancellation()
            progress(-device.contentCatalogPercentCompleted)
            let fresh = collect()
            if !fresh.isEmpty { found(fresh) }
            if wait.shouldStop(now: StallGuard.monotonic(), signOfLife: Int64(device.contentCatalogPercentCompleted) * 1_000_000 + Int64(items.count)) {
                break
            }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        let rest = collect()
        if !rest.isEmpty { found(rest) }
        // Cut at the deadline: the list is partial, and is said to be (audit finding 8).
        let percent = Int(device.contentCatalogPercentCompleted)
        let cut = DeviceListing.cutShortPercent(catalogComplete: isCatalogComplete, percent: percent)
        lock.lock()
        listingPercent = cut
        lock.unlock()
        if let cut {
            ImportLog.shared.append("\(displayName): the camera listed only \(cut)% of its files (\(wait.reason)); the list is incomplete")
        }
        // Right after a wake the catalogue can report 100% before it holds any file: look again a
        // few times before taking an empty card as empty.
        var retries = 0
        while items.isEmpty && retries < 5 {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            retries += 1
            let late = collect()
            if !late.isEmpty {
                ImportLog.shared.append("\(displayName): the listing was empty at first; \(late.count) files after \(retries) s")
                found(late)
            }
        }
        progress(items.count)
        return items
    }

    private func resetCatalog() {
        lock.lock()
        catalogComplete = false
        lock.unlock()
    }

    private func signalReady() {
        lock.lock()
        catalogComplete = true
        lock.unlock()
    }

    private var isCatalogComplete: Bool {
        lock.lock()
        defer { lock.unlock() }
        return catalogComplete
    }

    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {
        // Camera models need the metadata dictionary, which is a request per file on PTP cameras;
        // fetched lazily for the inspector instead of for every file here.
    }

    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? {
        guard let file = try? self.file(for: item) else { return nil }
        // A camera that never answers is given up on after 30 s (audit finding 9).
        let data: Data? = try? await StallGuard.run(limit: StallGuard.requestLimit, onStall: {}) { _, finish in
            file.requestThumbnailData(options: [.imageSourceThumbnailMaxPixelSize: maxPixelSize]) { data, _ in
                finish(.success(data))
            }
        }
        guard let data else { return nil }
        return ThumbnailGenerator.imageThumbnail(from: data, maxPixelSize: maxPixelSize)
    }

    func metadata(for item: ImportItem) async -> ImportMetadata? {
        guard let file = try? self.file(for: item) else { return nil }
        let dictionary: [AnyHashable: Any]? = try? await StallGuard.run(limit: StallGuard.requestLimit, onStall: {}) { _, finish in
            file.requestMetadataDictionary(options: nil) { metadata, _ in
                finish(.success(MetadataBox(value: metadata)))
            }
        }.value
        var properties: [String: Any] = [:]
        for (key, value) in dictionary ?? [:] {
            if let key = key as? String { properties[key] = value }
        }
        if let firmware = ReportedFirmware.fromEXIF(properties) { FirmwareSightingStore.shared.record(firmware) }
        var metadata = ImportMetadata.parse(properties)
        if metadata.pixelWidth == nil, file.width > 0 { metadata.pixelWidth = file.width }
        if metadata.pixelHeight == nil, file.height > 0 { metadata.pixelHeight = file.height }
        if file.duration > 0 { metadata.duration = file.duration }
        if !metadata.hasGPS, let gps = file.gpsString, !gps.isEmpty { metadata.hasGPS = true }
        return metadata
    }

    /// Whether the card is connected, and whether it came back as a new object (adopted here).
    private func adoptReturnedDevice() async -> (connected: Bool, changed: Bool) {
        let sourceID = id
        // The browser's list lives on the main thread.
        let match: ICCameraDevice? = await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume(returning: DeviceBrowserService.shared.cameras.first { DeviceImportSource.sourceID(of: $0) == sourceID })
            }
        }
        guard let match else { return (false, false) }
        lock.lock()
        let changed = match !== currentDevice
        if changed {
            currentDevice = match
            catalogComplete = false
        }
        lock.unlock()
        if changed { ImportLog.shared.append("\(displayName) came back as a new device object; reading its files again") }
        return (true, changed)
    }

    /// Lists the card again (once at a time; callers wait for the same listing). Stop, Pause or
    /// the end of background time cancels the listing too, and a cancelled listing is never shared
    /// with the next caller (import-engine-02).
    private func relist() async throws {
        lock.lock()
        let task: Task<Void, Error>
        if let running = relisting, !running.isCancelled {
            task = running
        } else {
            task = Task { _ = try await self.listItems(progress: { _ in }) }
            relisting = task
        }
        lock.unlock()
        defer {
            lock.lock()
            if relisting == task { relisting = nil }
            lock.unlock()
        }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// The card's file for an item; when the listing no longer has it (the card came back as a new
    /// object, or was listed before it was ready), the card is listed again once.
    private func resolveFile(for item: ImportItem) async throws -> ICCameraFile {
        if let file = try? self.file(for: item) { return file }
        let (connected, _) = await adoptReturnedDevice()
        guard connected else { throw ImportSourceError.notAvailable(displayName) }
        try await relist()
        return try self.file(for: item)
    }

    /// The camera's session is open, or opened again by listing the card (iOS closes it while the
    /// app is suspended). A card that cannot be opened is "not connected": the import pauses and can
    /// resume, instead of failing every file in turn (audit findings 5 and 6).
    private func ensureOpenSession() async throws {
        guard !device.hasOpenSession else { return }
        // After a wake the camera usually comes back as a new object: adopt it first, so the card is
        // listed through the object that answers, not the dead one (outside review R1 #22). Gone: paused.
        let (connected, _) = await adoptReturnedDevice()
        guard connected else { throw ImportSourceError.notAvailable(displayName) }
        if device.hasOpenSession { return }
        ImportLog.shared.append("\(displayName): its session was closed; reading the card again")
        do {
            try await relist()
        } catch let error where error is CancellationError {
            throw error
        } catch {
            throw ImportSourceError.notAvailable(displayName)
        }
        guard device.hasOpenSession else { throw ImportSourceError.notAvailable(displayName) }
    }

    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        try await ensureOpenSession()
        let file = try await resolveFile(for: item)
        do {
            try await download(file, item: item, to: destination, progress: progress)
        } catch let error where error is CancellationError {
            throw error
        } catch {
            // After a wake the old object's downloads fail, a closed session fails every download,
            // and a camera can stop answering mid-file: if the card is still there, list it again
            // and try once more; if it is gone or still does not answer, the item stays to do.
            let (connected, changed) = await adoptReturnedDevice()
            let stalled = error is DeviceDownloadStall
            switch DeviceCopyRecovery.afterFailure(connected: connected, changed: changed,
                                                   sessionOpen: device.hasOpenSession, stalled: stalled) {
            case .notAvailable: throw ImportSourceError.notAvailable(displayName)
            case .fail: throw error
            case .listAgainAndRetry: break
            }
            if stalled { ImportLog.shared.append("\(displayName): \(item.filename) stopped moving for a minute; reading the card again and trying once more") }
            do {
                try await relist()
            } catch let relistError where relistError is CancellationError {
                throw relistError
            } catch {
                throw ImportSourceError.notAvailable(displayName)
            }
            guard device.hasOpenSession else { throw ImportSourceError.notAvailable(displayName) }
            do {
                try await download(try self.file(for: item), item: item, to: destination, progress: progress)
            } catch let retry where !(retry is CancellationError) {
                if DeviceCopyRecovery.retryFailedMeansGone(sessionOpen: device.hasOpenSession) {
                    throw ImportSourceError.notAvailable(displayName)
                }
                throw retry
            }
        }
    }

    private func download(_ file: ICCameraFile, item: ImportItem, to destination: URL,
                          progress: @escaping (Int64) -> Void) async throws {
        let fileManager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // Its own name for each attempt: a stalled download that ImageCaptureCore goes on writing after it was given
        // up (cancelling its Progress may not stop the camera's transfer) never writes into the retry's copy.
        let partName = "." + destination.lastPathComponent + "." + String(UUID().uuidString.prefix(8)) + ".part"
        let partURL = directory.appendingPathComponent(partName)
        try? fileManager.removeItem(at: partURL)
        let box = DownloadBox()
        let size = item.size
        do {
            try await withTaskCancellationHandler {
                // No progress for a minute: the camera stopped answering. The download is cancelled
                // and reported as a stall (audit finding 9), never waited for without end.
                // The copy growing on this device counts as progress too: some cameras report progress
                // rarely or not at all, and a long video must not be cut off as a stall.
                let growth: () -> Int64? = {
                    (try? fileManager.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.int64Value
                }
                let _: Void = try await StallGuard.run(limit: StallGuard.downloadLimit, growth: growth,
                                                       onStall: { box.cancel() }) { progressed, finish in
                    let options: [ICDownloadOption: Any] = [
                        .downloadsDirectoryURL: directory,
                        .saveAsFilename: partName,
                        .overwrite: true
                    ]
                    let downloadProgress = file.requestDownload(options: options) { savedName, error in
                        // Read under the box's lock: cancel() sets it from the stall watchdog or the task's
                        // cancellation, on another thread than this completion.
                        let wasCancelled = box.finish()
                        if let error {
                            finish(.failure(error))
                        } else if wasCancelled {
                            finish(.failure(CancellationError()))
                        } else {
                            if let savedName, savedName != partName {
                                let saved = directory.appendingPathComponent(savedName)
                                try? fileManager.removeItem(at: partURL)
                                try? fileManager.moveItem(at: saved, to: partURL)
                            }
                            finish(.success(()))
                        }
                    }
                    if downloadProgress == nil {
                        ImportLog.shared.append("\(item.filename): the camera reports no progress; the copy's size is watched instead")
                    }
                    box.attach(downloadProgress) { fraction in
                        progressed()
                        // A download's fraction can be NaN or out of range; Int64(_:) of that would crash.
                        let safe = fraction.isFinite ? min(1, max(0, fraction)) : 0
                        progress(Int64(Double(size) * safe))
                    }
                }
            } onCancel: {
                // ICCameraDevice.cancelDownload() is unavailable on iOS: cancel the download's Progress.
                box.cancel()
            }
            let actual = (try fileManager.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.int64Value ?? -1
            if size > 0 && actual != size {
                throw ImportSourceError.sizeMismatch(expected: size, actual: actual)
            }
            if size <= 0 && actual <= 0 {
                throw ImportSourceError.sizeMismatch(expected: size, actual: max(0, actual))
            }
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: partURL, to: destination)
            progress(size)
        } catch {
            try? fileManager.removeItem(at: partURL)
            throw error
        }
    }

    func delete(_ items: [ImportItem]) async -> ImportDeleteReport {
        var report = ImportDeleteReport()
        if device.isLocked {
            report.failed = items.map { ($0.filename, "The card is locked (write-protected).") }
            return report
        }
        var files: [ICCameraItem] = []
        var itemByFile: [ObjectIdentifier: ImportItem] = [:]
        for item in items {
            guard let file = try? self.file(for: item) else {
                report.failed.append((item.filename, "No longer on the card."))
                continue
            }
            if file.isLocked {
                report.failed.append((item.filename, "The file is protected on the card."))
                continue
            }
            // The camera's file right now is the one listed (finding 4).
            if Int64(file.fileSize) != item.size {
                report.failed.append((item.filename, ImportDeleteIdentity.notSameFileReason))
                continue
            }
            files.append(file)
            itemByFile[ObjectIdentifier(file)] = item
        }
        guard !files.isEmpty else { return report }
        let state = DeleteState()
        // A camera that never answers is given up on (the screen said "Deleting" for ever): what the
        // camera still lists afterwards is reported as not confirmed, below.
        let device = self.device
        let failure: Error? = await DeviceRequestTimeout.delete(name: displayName, count: files.count) { answer in
            _ = device.requestDeleteFiles(files, deleteFailed: { failures in
                for (reason, cameraItem) in failures {
                    if let item = itemByFile[ObjectIdentifier(cameraItem)] {
                        state.fail(item, reason: reason.rawValue)
                    }
                }
            }, completion: { _, error in
                answer(error)
            })
        }
        let failedIDs = state.failedIDs
        report.failed.append(contentsOf: state.failures)
        // After an error the camera's own list says what is really gone (finding 19): files that are
        // no longer listed were deleted; the others are reported as not confirmed.
        // No list at all (the camera went away) proves nothing.
        let remaining = device.mediaFiles.map { Set($0.map { ObjectIdentifier($0) }) }
        for file in files {
            guard let item = itemByFile[ObjectIdentifier(file)], !failedIDs.contains(item.id) else { continue }
            switch DeviceDeleteOutcome.classify(error: failure != nil, stillListed: remaining?.contains(ObjectIdentifier(file))) {
            case .deleted:
                report.deleted.append(item.id)
            case .notConfirmed:
                report.failed.append((item.filename, "Not confirmed: the camera reported a problem (\(failure?.localizedDescription ?? "unknown")). Read the card again to see whether it is still there."))
            }
        }
        return report
    }

    // MARK: ICDeviceDelegate

    func didRemove(_ device: ICDevice) {
        ImportLog.shared.append("\(device.name ?? "Device") was disconnected")
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {}
    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        resetCatalog()
        ImportLog.shared.append("\(device.name ?? "Device") session closed")
    }
    func deviceDidBecomeReady(_ device: ICDevice) {}
    func device(_ device: ICDevice, didReceiveStatusInformation status: [ICDeviceStatus: Any]) {}
    func device(_ device: ICDevice, didEncounterError error: Error?) {
        if let error { ImportLog.shared.append("\(device.name ?? "Device") error: \(error.localizedDescription)") }
    }
    func device(_ device: ICDevice, didEjectWithError error: Error?) {}

    // MARK: ICCameraDeviceDelegate

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        signalReady()
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}

#endif

/// Item ids of a camera's files (audit finding 7). The id keeps the folders above DCIM (the card slot
/// of a camera with two), so the same path on both slots gives two stable ids whatever order the
/// camera lists them in. Older versions used the path from DCIM alone ("#<handle>" for the second
/// file seen): such an id still resolves when exactly one file has that path. Pure.
struct DeviceItemIDs: Equatable, Sendable {
    private var used: Set<String> = []
    private var byPath: [String: [String]] = [:]

    /// Splits a file's folders into the part above DCIM and the path from DCIM on. With no DCIM the
    /// whole path is the path (as before).
    static func split(_ components: [String]) -> (storage: String, path: String) {
        guard let dcim = components.firstIndex(where: { $0.uppercased() == "DCIM" }) else {
            return ("", components.joined(separator: "/"))
        }
        return (components[..<dcim].joined(separator: "/"), components[dcim...].joined(separator: "/"))
    }

    mutating func assign(path: String, storage: String, handle: String) -> String {
        var id = storage.isEmpty ? path : storage + "/" + path
        // The same full path twice (never expected): the camera's handle tells them apart.
        if used.contains(id) { id += "#\(handle)" }
        used.insert(id)
        byPath[path, default: []].append(id)
        return id
    }

    /// The id now used for `id`: itself when listed, else the one file an older id form names.
    func resolve(_ id: String) -> String? {
        if used.contains(id) { return id }
        let legacyPath = id.split(separator: "#", maxSplits: 1).first.map(String.init) ?? id
        guard legacyPath == id, let matches = byPath[legacyPath], matches.count == 1 else { return nil }
        return matches[0]
    }
}

/// What a failed download from a camera or card reader leads to (audit findings 6 and 9). Pure.
enum DeviceCopyRecovery: Equatable {
    /// The device is gone or does not answer: the item stays to do and the run pauses (Resume).
    case notAvailable
    /// A real read error of this file.
    case fail
    /// The device is there but its session closed, it came back as a new object, or the download
    /// stalled: list it again and try once more.
    case listAgainAndRetry

    static func afterFailure(connected: Bool, changed: Bool, sessionOpen: Bool, stalled: Bool) -> DeviceCopyRecovery {
        guard connected else { return .notAvailable }
        return changed || stalled || !sessionOpen ? .listAgainAndRetry : .fail
    }

    /// The one retry failed too. With the session closed again the device is treated as not available
    /// (pause and resume). With the session still open (another stall, a read error) only this file
    /// fails and the rest of the card goes on: a pause would start with the same file on every Resume,
    /// and nothing after it could ever be imported.
    static func retryFailedMeansGone(sessionOpen: Bool) -> Bool {
        !sessionOpen
    }
}

/// Whether a camera's listing finished. Pure.
enum DeviceListing {
    /// nil when the catalogue is complete; else how far it got (0...99).
    static func cutShortPercent(catalogComplete: Bool, percent: Int) -> Int? {
        if catalogComplete || percent >= 100 { return nil }
        return max(0, min(99, percent))
    }
}

/// How long a camera's catalogue is waited for: while it shows progress (its percent or its files grow),
/// up to `total`; after `quiet` seconds without any, it is cut short. Monotonic time only. Pure.
struct DeviceListingWait {
    static let quiet: TimeInterval = 60
    static let total: TimeInterval = 15 * 60

    private let started: TimeInterval
    private var lastProgress: TimeInterval
    private var lastSign: Int64 = -1
    private(set) var reason = ""

    init(now: TimeInterval) {
        started = now
        lastProgress = now
    }

    mutating func shouldStop(now: TimeInterval, signOfLife: Int64,
                             quiet: TimeInterval = DeviceListingWait.quiet, total: TimeInterval = DeviceListingWait.total) -> Bool {
        if signOfLife > lastSign {
            lastSign = signOfLife
            lastProgress = now
        }
        // A clock that went back (never on a monotonic clock) restarts the quiet time instead of stretching it.
        if now < lastProgress { lastProgress = now }
        if now - lastProgress >= quiet {
            reason = "no progress for \(Int(quiet)) s"
            return true
        }
        if now - started >= total {
            reason = "still not done after \(Int(total / 60)) min"
            return true
        }
        return false
    }
}

/// A camera that stopped answering during a download (no progress for `StallGuard.downloadLimit`).
struct DeviceDownloadStall: LocalizedError {
    var errorDescription: String? { "The camera stopped answering during the copy." }
}

/// A camera or card that did not answer a request at all (opening it, deleting files): the wait ends
/// with a plain reason instead of lasting for ever. A late answer is ignored.
struct DeviceRequestTimeout: LocalizedError, Equatable {
    enum Request: Equatable { case openSession, delete }

    var request: Request
    var name: String
    var seconds: TimeInterval

    /// Opening a camera's session takes seconds. A slow camera with a big card can take longer, but it
    /// shows signs of life meanwhile (its catalogue fills in): the wait ends after a minute with no sign
    /// of life at all, and in any case after `openSessionTotal`.
    static let openSessionLimit: TimeInterval = 60
    static let openSessionTotal: TimeInterval = 10 * 60

    /// Deleting has no progress to watch: a minute, plus a second per file.
    static func deleteLimit(count: Int) -> TimeInterval { 60 + Double(max(0, count)) }

    var errorDescription: String? {
        let wait = ImportDurationText.short(seconds)
        switch request {
        case .openSession:
            return "\(name) did not answer when the app tried to open it (no answer for \(wait))."
        case .delete:
            return "\(name) did not answer while deleting (waited \(wait))."
        }
    }

    /// Runs `request` (it calls `answer` once with the device's error, or nil) and throws
    /// `DeviceRequestTimeout` when there is no answer and no sign of life for `limit` seconds, or no
    /// answer in `total`. `signsOfLife` is a count that grows while the device is working (catalogue
    /// percent and files found); a growth counts as progress.
    static func openSession(name: String, limit: TimeInterval = openSessionLimit, total: TimeInterval = openSessionTotal,
                            signsOfLife: (() -> Int64?)? = nil,
                            clock: @escaping @Sendable () -> TimeInterval = StallGuard.monotonic,
                            _ request: (_ answer: @escaping (Error?) -> Void) -> Void) async throws {
        do {
            let _: Void = try await StallGuard.run(limit: limit, poll: min(1, limit), total: total, growth: signsOfLife,
                                                   clock: clock, onStall: {}) { _, finish in
                request { error in
                    if let error { finish(.failure(error)) } else { finish(.success(())) }
                }
            }
        } catch is DeviceDownloadStall {
            throw DeviceRequestTimeout(request: .openSession, name: name, seconds: limit)
        }
    }

    /// Runs a delete request; its answer (the device's error, or nil), or `DeviceRequestTimeout` as the
    /// error when there is none in time.
    static func delete(name: String, count: Int, limit: TimeInterval? = nil,
                       _ request: (_ answer: @escaping (Error?) -> Void) -> Void) async -> Error? {
        let limit = limit ?? deleteLimit(count: count)
        do {
            let answer: Error? = try await StallGuard.run(limit: limit, poll: min(1, limit), onStall: {}) { _, finish in
                request { error in finish(.success(error)) }
            }
            return answer
        } catch {
            return DeviceRequestTimeout(request: .delete, name: name, seconds: limit)
        }
    }
}

/// ImageCaptureCore's metadata dictionary, carried across the guard.
struct MetadataBox: @unchecked Sendable {
    let value: [AnyHashable: Any]?
}

/// Runs a request that answers through a callback, and gives up when it shows no progress for
/// `limit` seconds (or, with `total`, when it has run that long in all): the waiter gets
/// `DeviceDownloadStall` and `onStall` runs (to cancel the request).
/// The callback is taken once: a late answer after a stall, or a second answer, is ignored.
///
/// Time is measured on a monotonic clock (`clock`), never the wall clock: setting the phone's clock
/// forward cannot cut a download short, and setting it back cannot stretch a stall wait. Each watchdog
/// tick also counts at most a few polls' worth, so even a clock that jumps counts only that much.
enum StallGuard {
    static let downloadLimit: TimeInterval = 60
    static let requestLimit: TimeInterval = 30

    /// Seconds since boot, not counting sleep; unaffected by changes to the date and time.
    static let monotonic: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// The most one watchdog tick counts: a few polls, and never as much as half the limit.
    static func maxStep(poll: TimeInterval, limit: TimeInterval) -> TimeInterval {
        max(min(poll * 3, limit / 2), poll)
    }

    /// `growth`: a size that, when it grows between two polls, counts as progress (the copy on disk).
    static func run<T>(limit: TimeInterval, poll: TimeInterval = 1, total: TimeInterval? = nil,
                       growth: (() -> Int64?)? = nil,
                       clock: @escaping @Sendable () -> TimeInterval = StallGuard.monotonic,
                       onStall: @escaping () -> Void,
                       _ start: (_ progressed: @escaping () -> Void, _ finish: @escaping (Result<T, Error>) -> Void) -> Void) async throws -> T {
        let gate = StallGate<T>()
        let step = maxStep(poll: poll, limit: limit)
        let watchdog = Task {
            var lastSize = growth?() ?? 0
            var previous = clock()
            var running: TimeInterval = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(0.01, min(poll, limit)) * 1_000_000_000))
                if Task.isCancelled { return }
                let now = clock()
                let elapsed = min(max(0, now - previous), step)
                previous = now
                running += elapsed
                var grew = false
                if let size = growth?(), size > lastSize {
                    lastSize = size
                    grew = true
                    gate.progressed()
                }
                let quiet = grew ? 0 : gate.addIdle(elapsed)
                let over = total.map { running >= $0 } ?? false
                if quiet >= limit || over, gate.finish(.failure(DeviceDownloadStall())) {
                    onStall()
                    return
                }
            }
        }
        defer { watchdog.cancel() }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            gate.attach(continuation)
            start({ gate.progressed() }, { result in _ = gate.finish(result) })
        }
    }
}

private final class StallGate<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var pending: Result<T, Error>?
    private var done = false
    /// Seconds without progress, counted by the watchdog's ticks (never read from a clock here).
    private var idle: TimeInterval = 0

    /// Adds a tick's seconds and returns the time without progress so far.
    func addIdle(_ seconds: TimeInterval) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        idle += seconds
        return idle
    }

    func attach(_ continuation: CheckedContinuation<T, Error>) {
        lock.lock()
        if let pending {
            lock.unlock()
            continuation.resume(with: pending)
            return
        }
        self.continuation = continuation
        idle = 0
        lock.unlock()
    }

    func progressed() {
        lock.lock()
        idle = 0
        lock.unlock()
    }

    /// True when this call ended the wait (the first answer wins).
    @discardableResult
    func finish(_ result: Result<T, Error>) -> Bool {
        lock.lock()
        guard !done else {
            lock.unlock()
            return false
        }
        done = true
        let continuation = self.continuation
        self.continuation = nil
        if continuation == nil { pending = result }
        lock.unlock()
        continuation?.resume(with: result)
        return true
    }
}

/// A camera's file still is the listed item: the same size. The capture time is not compared: the
/// camera framework can fill in or change a file's date after the listing (once it has read the file's
/// metadata or thumbnail), and a file refused for that could never be copied. The card slot is already
/// part of the id, so the other slot's file is never taken for this one.
enum DeviceFileMatch {
    static func matches(_ item: ImportItem, size: Int64) -> Bool {
        !(item.size > 0 && size != item.size)
    }
}

#if canImport(ImageCaptureCore)

/// Tracks a download's Progress (KVO) and cancellation across threads.
final class DownloadBox: @unchecked Sendable {
    private let lock = NSLock()
    private var progress: Progress?
    private var observation: NSKeyValueObservation?
    private var isCancelled = false
    private var done = false

    /// Calls into Progress only after unlocking: a cancel the download answers on this thread calls `finish()`,
    /// which takes the same lock (with it held, the card import hung).
    func attach(_ progress: Progress?, onFraction: @escaping (Double) -> Void) {
        lock.lock()
        self.progress = progress
        let cancelNow = isCancelled
        let observeNow = !done
        lock.unlock()
        if cancelNow { progress?.cancel() }
        guard observeNow, let progress else { return }
        let made = progress.observe(\.fractionCompleted, options: [.new]) { progress, _ in
            onFraction(progress.fractionCompleted)
        }
        lock.lock()
        if done {
            lock.unlock()
            made.invalidate()
            return
        }
        observation = made
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let progress = self.progress
        lock.unlock()
        progress?.cancel()
    }

    /// Ends the observation; returns whether the download was cancelled.
    @discardableResult
    func finish() -> Bool {
        lock.lock()
        done = true
        observation?.invalidate()
        observation = nil
        let cancelled = isCancelled
        lock.unlock()
        return cancelled
    }
}

private final class DeleteState: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [(String, String)] = []
    private var ids: Set<String> = []

    func fail(_ item: ImportItem, reason: String) {
        lock.lock()
        storage.append((item.filename, reason))
        ids.insert(item.id)
        lock.unlock()
    }

    var failures: [(String, String)] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    var failedIDs: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return ids
    }
}

#endif
