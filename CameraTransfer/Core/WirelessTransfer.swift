import Foundation
import ImageIO

// Wi-Fi camera downloads (camera page and auto-transfer), one photo, JPEG+RAW pair or video at a time:
// download -> check the bytes -> (destination Photos) add and read back -> only then mark the camera
// file downloaded. A download meant for Photos is recorded as pending before the Photos add, so an
// app that is suspended or ended in between finishes it on the next launch or connection. A file
// that did not reach Photos stays in this app (never deleted) and is reported.

// MARK: - Checking a downloaded file

enum DownloadValidator {
    /// Why a downloaded file cannot be the camera's original, or nil when it looks right: not empty,
    /// the size the camera listed, the container its name says (magic bytes), and for JPEG and DNG a
    /// file ImageIO can open.
    static func problem(at url: URL, expected: RemotePhoto) -> String? {
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value
        guard let size else { return "the file was not saved." }
        var header: [UInt8] = []
        if let handle = try? FileHandle(forReadingFrom: url) {
            header = [UInt8]((try? handle.read(upToCount: 32)) ?? Data())
            try? handle.close()
        }
        if let problem = problem(header: header, size: size, expectedSize: expected.size, filename: expected.filename) {
            return problem
        }
        // A listed size of 0 or less is no size either (nothing was compared above).
        if (expected.size ?? 0) <= 0, let problem = jpegEndProblem(url, size: size, filename: expected.filename) {
            // No listed size to compare with: a JPEG cut off mid-file still opens in ImageIO (its
            // header is whole), so its end marker is what shows it is complete.
            return problem
        }
        return imageIOProblem(url, filename: expected.filename)
    }

    static let jpegCutOffMessage = "the file looks cut off (no JPEG end marker)."

    /// A JPEG must end with its end-of-image marker (FF D9); cameras may pad a little after it, so
    /// the last 64 KB are searched.
    static func jpegEndProblem(_ url: URL, size: Int64, filename: String) -> String? {
        guard ["jpg", "jpeg"].contains((filename as NSString).pathExtension.lowercased()), size > 0 else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let window = min(size, 65_536)
        guard (try? handle.seek(toOffset: UInt64(size - window))) != nil,
              let tail = try? handle.read(upToCount: Int(window)) else { return nil }
        return jpegEndProblem(tail: [UInt8](tail))
    }

    /// Pure, for tests.
    static func jpegEndProblem(tail: [UInt8]) -> String? {
        guard tail.count >= 2 else { return jpegCutOffMessage }
        for index in stride(from: tail.count - 2, through: 0, by: -1) where tail[index] == 0xFF && tail[index + 1] == 0xD9 {
            return nil
        }
        return jpegCutOffMessage
    }

    /// Pure, for tests.
    static func problem(header: [UInt8], size: Int64, expectedSize: Int64?, filename: String) -> String? {
        if size == 0 { return "the camera sent 0 bytes." }
        if let expectedSize, expectedSize > 0, size != expectedSize {
            return "the camera sent \(size) bytes, but listed the file as \(expectedSize) bytes."
        }
        let text = String(decoding: header.prefix(16), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("<!doctype") || text.hasPrefix("<html") || text.hasPrefix("<?xml") || text.hasPrefix("{\"") {
            return "the camera sent an error page instead of the file."
        }
        let ext = (filename as NSString).pathExtension.lowercased()
        func starts(_ bytes: [UInt8]) -> Bool { header.count >= bytes.count && Array(header.prefix(bytes.count)) == bytes }
        func box(at offset: Int) -> String? {
            guard header.count >= offset + 4 else { return nil }
            return String(decoding: header[offset..<(offset + 4)], as: UTF8.self)
        }
        switch ext {
        case "jpg", "jpeg":
            return starts([0xFF, 0xD8, 0xFF]) ? nil : "the file is not a JPEG image (wrong first bytes)."
        case "dng", "arw", "nef", "tif", "tiff":
            return starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) ? nil
                : "the file is not a RAW (TIFF/DNG) image (wrong first bytes)."
        case "orf":
            return starts([0x49, 0x49, 0x52, 0x4F]) || starts([0x49, 0x49, 0x52, 0x53]) || starts([0x49, 0x49, 0x2A, 0x00]) ? nil
                : "the file is not an ORF image (wrong first bytes)."
        case "mp4", "mov", "cr3", "heic", "heif", "hif":
            let atoms: Set<String> = ["ftyp", "moov", "mdat", "wide", "free", "skip", "pnot"]
            return box(at: 4).map { atoms.contains($0) } == true ? nil : "the file is not a video/ISO media file (wrong first bytes)."
        default:
            return nil
        }
    }

    /// JPEG and DNG must open in ImageIO (one image with pixel dimensions).
    static func imageIOProblem(_ url: URL, filename: String) -> String? {
        let ext = (filename as NSString).pathExtension.lowercased()
        guard ["jpg", "jpeg", "dng"].contains(ext) else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              ((properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0) > 0 else {
            return "the file could not be opened as an image."
        }
        return nil
    }
}

// MARK: - Units

/// One thing that goes to Photos as one item: a photo, a JPEG with its RAW, or a video.
struct WirelessUnit: Equatable, Sendable {
    var primary: RemotePhoto
    var raw: RemotePhoto?

    var files: [RemotePhoto] { [primary] + (raw.map { [$0] } ?? []) }
    var isVideo: Bool { primary.kind == .video }

    static let photoLikeOther: Set<String> = ["heic", "heif", "hif", "png", "tif", "tiff"]

    /// Photos takes it (photos, RAWs and videos; not sidecars or unknown files).
    var photosCanTake: Bool {
        switch primary.kind {
        case .jpeg, .raw, .video: return true
        case .other: return WirelessUnit.photoLikeOther.contains((primary.filename as NSString).pathExtension.lowercased())
        }
    }

    /// Pairs a JPEG with the RAW of the same name in the same camera folder (both in `photos`), in
    /// the order of `photos`.
    static func group(_ photos: [RemotePhoto]) -> [WirelessUnit] {
        func key(_ photo: RemotePhoto) -> String {
            "\(photo.storage ?? "")|\(photo.folder)|\(RawPairing.stem(of: photo.filename))"
        }
        var rawByKey: [String: RemotePhoto] = [:]
        var jpegKeys: Set<String> = []
        for photo in photos {
            if photo.kind == .raw, rawByKey[key(photo)] == nil { rawByKey[key(photo)] = photo }
            if photo.kind == .jpeg { jpegKeys.insert(key(photo)) }
        }
        var used: Set<String> = []
        var units: [WirelessUnit] = []
        for photo in photos {
            switch photo.kind {
            case .jpeg:
                let k = key(photo)
                if !used.contains(k), let raw = rawByKey[k] {
                    used.insert(k)
                    units.append(WirelessUnit(primary: photo, raw: raw))
                } else {
                    units.append(WirelessUnit(primary: photo, raw: nil))
                }
            case .raw:
                if !jpegKeys.contains(key(photo)) { units.append(WirelessUnit(primary: photo, raw: nil)) }
            case .video, .other:
                units.append(WirelessUnit(primary: photo, raw: nil))
            }
        }
        return units
    }
}

/// Where a session's downloads go, per kind.
struct WirelessPlan: Equatable, Sendable {
    var destination: WirelessDestination
    /// Videos go to Photos too (DJI: the camera page setting; other cameras: always).
    var videosToPhotos: Bool

    func goesToPhotos(_ unit: WirelessUnit) -> Bool {
        destination == .photos && unit.photosCanTake && (!unit.isVideo || videosToPhotos)
    }

    func keptReason(_ unit: WirelessUnit) -> WirelessUnitResult.KeptReason {
        if destination == .appOnly { return .destinationIsApp }
        if !unit.photosCanTake { return .notAPhotosFile }
        return .videosStayInApp
    }
}

// MARK: - Results

struct WirelessUnitResult: Equatable, Sendable {
    enum KeptReason: Equatable, Sendable {
        case destinationIsApp
        case videosStayInApp
        case notAPhotosFile
    }

    enum Outcome: Equatable, Sendable {
        /// Read back from Photos (`.confirmed`) or sent with add-only access (`.unconfirmed`).
        case inPhotos(PhotosCheck)
        /// Downloaded and meant to stay in this app.
        case keptInApp(KeptReason)
        /// Downloaded and kept in this app, not in Photos yet (pending: retried).
        case waitingForPhotos(String)
        /// Not downloaded (stays new on the camera).
        case downloadFailed(String)
        /// Stopped before it was done.
        case cancelled
    }

    var name: String
    var isVideo: Bool
    var isPair: Bool
    var localFiles: [URL]
    var outcome: Outcome
    var album: String?
    var albumID: String?
    var albumProblem: String?
    var notInAlbumAsset: String?
    /// A second problem (the RAW of a pair failed to download; the JPEG went on alone).
    var note: String?
    var captureDate: Date?

    var fileCount: Int { isPair ? 2 : 1 }

    /// In Photos, and only the check of its RAW is still to come (not a problem while it waits).
    var isRAWCheckPending: Bool { outcome == .waitingForPhotos(WirelessTransfer.rawCheckWaiting) }
}

/// The rows of the Wi-Fi download's problem list: each says one true thing. A pair whose RAW check
/// is still to come is in Photos, not a failure: it never gets a row there.
enum WirelessProblemWording {
    /// The row for a finished item, or nil when nothing went wrong with it.
    static func row(_ result: WirelessUnitResult) -> String? {
        switch result.outcome {
        case .downloadFailed(let reason):
            return "\(result.name): \(reason)"
        case .waitingForPhotos(let reason):
            if result.isRAWCheckPending { return nil }
            return "\(result.name): not added to Photos. The download is kept in this app and added later. \(reason)"
        case .inPhotos, .keptInApp, .cancelled:
            return nil
        }
    }

    /// After the download, for pairs whose RAW check did not run: "2 pairs are in Photos. Their RAW
    /// files are checked later; the copies stay in this app until then."
    static func checkLater(pairs: Int) -> String? {
        guard pairs > 0 else { return nil }
        return pairs == 1
            ? "1 pair is in Photos. Its RAW file is checked later; the copy stays in this app until then."
            : "\(pairs.formatted()) pairs are in Photos. Their RAW files are checked later; the copies stay in this app until then."
    }
}

// MARK: - Sending to Photos

protocol WirelessPhotosSending {
    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel) async throws -> PhotoExportResult
    /// `willCommit` receives primary file path -> new asset identifier inside the Photos change,
    /// before Photos commits it.
    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel,
              willCommit: @escaping ([String: String]) -> Void) async throws -> PhotoExportResult
    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel,
              willCommit: @escaping ([String: String]) -> Void, deferResourceCheck: Bool) async throws -> PhotoExportResult
    func checkRAWs(_ pending: [(item: PhotoExporter.ExportItem, asset: String)], camera: CameraModel) async -> [URL: PhotosCheck]
}

extension WirelessPhotosSending {
    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel,
              willCommit: @escaping ([String: String]) -> Void) async throws -> PhotoExportResult {
        try await send(item, camera: camera)
    }

    /// With `deferResourceCheck`, a RAW+JPEG pair comes back in `resourcesPending` (found in Photos,
    /// its RAW checked later with `checkRAWs`). Senders that cannot defer check at once.
    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel,
              willCommit: @escaping ([String: String]) -> Void, deferResourceCheck: Bool) async throws -> PhotoExportResult {
        try await send(item, camera: camera, willCommit: willCommit)
    }

    /// The deferred RAW checks: one read for all, primary file -> verdict.
    func checkRAWs(_ pending: [(item: PhotoExporter.ExportItem, asset: String)], camera: CameraModel) async -> [URL: PhotosCheck] {
        Dictionary(pending.map { ($0.item.primary, PhotosCheck.confirmed) }, uniquingKeysWith: { first, _ in first })
    }
}

struct LivePhotosSender: WirelessPhotosSending {
    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel) async throws -> PhotoExportResult {
        try await PhotoExporter.export(items: [item], camera: camera)
    }

    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel,
              willCommit: @escaping ([String: String]) -> Void) async throws -> PhotoExportResult {
        try await PhotoExporter.export(items: [item], camera: camera, willCommit: willCommit)
    }

    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel,
              willCommit: @escaping ([String: String]) -> Void, deferResourceCheck: Bool) async throws -> PhotoExportResult {
        try await PhotoExporter.export(items: [item], camera: camera, willCommit: willCommit, deferResourceCheck: deferResourceCheck)
    }

    func checkRAWs(_ pending: [(item: PhotoExporter.ExportItem, asset: String)], camera: CameraModel) async -> [URL: PhotosCheck] {
        let entries = pending.map { (entry: PhotoExporter.entry(for: $0.item, camera: camera), asset: $0.asset) }
        let (checks, _) = await PhotoExporter.confirmResources(entries)
        var result: [URL: PhotosCheck] = [:]
        for (item, _) in pending { result[item.primary] = checks[item.primary.path] ?? .notKept(PhotosVerifier.notKeptReason) }
        return result
    }
}

// MARK: - The transfer

final class WirelessTransfer: @unchecked Sendable {
    typealias Downloader = (RemotePhoto, URL) async throws -> Void

    let camera: CameraModel
    let store: LibraryStore
    let deliveries: AppFileDeliveries
    let sender: WirelessPhotosSending
    /// Reads back an item an earlier attempt handed to Photos (before adding it again).
    let reader: PhotosAssetReading
    let validate: (URL, RemotePhoto) -> String?
    /// Called at each step boundary (tests cut a run there; nil in the app).
    var onStep: ((String) -> Void)?
    /// A RAW check Photos has not answered in this long is left for later.
    var rawCheckTimeout: TimeInterval = 20

    init(camera: CameraModel, store: LibraryStore = .shared, deliveries: AppFileDeliveries = .shared,
         sender: WirelessPhotosSending = LivePhotosSender(), reader: PhotosAssetReading = LivePhotosReader(),
         validate: @escaping (URL, RemotePhoto) -> String? = { DownloadValidator.problem(at: $0, expected: $1) }) {
        self.camera = camera
        self.store = store
        self.deliveries = deliveries
        self.sender = sender
        self.reader = reader
        self.validate = validate
    }

    private func step(_ text: String) {
        onStep?(text)
    }

    // One delivery per pending item at a time, across every caller (launch, connection, button,
    // auto-transfer): never two Photos adds of the same file.
    private static let claimLock = NSLock()
    nonisolated(unsafe) private static var claimed: Set<String> = []

    static func claim(_ id: String) -> Bool {
        claimLock.lock()
        defer { claimLock.unlock() }
        return claimed.insert(id).inserted
    }

    static func release(_ id: String) {
        claimLock.lock()
        claimed.remove(id)
        claimLock.unlock()
    }

    static func isClaimed(_ id: String) -> Bool {
        claimLock.lock()
        defer { claimLock.unlock() }
        return claimed.contains(id)
    }

    static func keys(_ photos: [RemotePhoto]) -> [String] {
        photos.flatMap { [$0.id, AutoTransferKeys.key($0)] }
    }

    /// Before why one file failed: it is still on the camera, and the other files are not affected.
    static let downloadFailedPrefix = "Didn\u{2019}t download (still on the camera; other files are safe): "

    static func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// The camera or its Wi-Fi went away (asleep, out of range, the link dropped): worth trying the
    /// whole item again later, unlike a file the camera cannot send.
    static func isConnectionLoss(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        let lost: [URLError.Code] = [.networkConnectionLost, .timedOut, .notConnectedToInternet,
                                        .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                                        .resourceUnavailable, .internationalRoamingOff, .dataNotAllowed]
        return lost.contains(code)
    }

    /// A listing with only a name (Ricoh) cannot tell two shots at one path apart: after the camera's numbering
    /// restarts (card formatted, Reset numbering), a new R0000001.JPG has the old one's path. Such a copy is used
    /// again only when this run of the app wrote it within this time (the camera slept before the RAW came).
    static let namelessReuseWindow: TimeInterval = 30 * 60

    /// Partial copies this run of the app wrote (`partialID` -> when), and those being written right now.
    nonisolated(unsafe) private static var writtenThisRun: [String: Date] = [:]
    nonisolated(unsafe) private static var writing: Set<String> = []

    /// A partial's path within its deliveries record (one record per app; tests make their own).
    private func partialID(_ relative: String) -> String { deliveries.fileURL.path + "|" + relative }

    private static func startWriting(_ path: String, at date: Date = Date()) {
        claimLock.lock()
        writing.insert(path)
        if writtenThisRun.count > 256 {
            writtenThisRun = writtenThisRun.filter { date.timeIntervalSince($0.value) <= namelessReuseWindow }
        }
        writtenThisRun[path] = date
        claimLock.unlock()
    }

    private static func stopWriting(_ path: String) {
        claimLock.lock()
        writing.remove(path)
        claimLock.unlock()
    }

    private static func partialState(_ path: String) -> (writing: Bool, writtenAt: Date?) {
        claimLock.lock()
        defer { claimLock.unlock() }
        return (writing.contains(path), writtenThisRun[path])
    }

    /// A partial copy's identity is certain when the listing dates the file (the key then holds that date), or
    /// when this run of the app wrote it a short while ago.
    static func partialIdentityIsCertain(listedDate: Date?, writtenAt: Date?, now: Date = Date()) -> Bool {
        if listedDate != nil { return true }
        guard let writtenAt else { return false }
        let age = now.timeIntervalSince(writtenAt)
        return age >= 0 && age <= namelessReuseWindow
    }

    /// A file an earlier, unfinished attempt downloaded and checked (kept in this app), when it is
    /// the same camera file: same path, size and date as listed, and it still checks out (with no
    /// listed size, only a JPEG: its end marker shows it is whole). A copy that no longer checks out is removed
    /// with its record (never delivered; the original is on the camera), so the new download takes its place.
    /// A listing without a date: only a copy this run wrote recently (`partialIdentityIsCertain`).
    private func reusablePartial(_ file: RemotePhoto) -> URL? {
        guard let path = deliveries.partialPath(forKey: AutoTransferKeys.key(file)) else { return nil }
        let url = deliveries.url(forRelativePath: path)
        let state = WirelessTransfer.partialState(partialID(path))
        // Another transfer is writing this file now: neither use it nor remove it (the new download goes
        // beside it).
        if state.writing { return nil }
        guard WirelessTransfer.partialIdentityIsCertain(listedDate: file.date, writtenAt: state.writtenAt) else {
            // Maybe another shot that once had this name: never delivered in place of the camera's file, and
            // not removed either (its own original may be gone from the camera). Without its record it is
            // offered under "not added to Photos" (DeliveryRepair); the camera's file is downloaded again.
            deliveries.removePartial(paths: [path])
            step("transfer: not reused \(file.filename) (no date in the listing)")
            return nil
        }
        let checkable = file.size != nil || ["jpg", "jpeg"].contains((file.filename as NSString).pathExtension.lowercased())
        if checkable, FileManager.default.fileExists(atPath: url.path), validate(url, file) == nil { return url }
        try? FileManager.default.removeItem(at: url)
        deliveries.removePartial(paths: [path])
        return nil
    }

    /// Downloads a unit, checks it, and delivers it to its destination. The camera files are marked
    /// downloaded only when the destination has them (Photos: read back, or sent with add-only access).
    /// A unit stopped part-way (cancelled, or the camera's Wi-Fi went away before its RAW came) sends
    /// nothing: the files it has stay in this app and the next attempt uses them, so a RAW+JPEG pair is
    /// never split by an interruption.
    func transfer(_ unit: WirelessUnit, plan: WirelessPlan, download: Downloader) async -> WirelessUnitResult {
        var saved: [(RemotePhoto, URL)] = []
        var note: String?
        var stoppedPartWay = false
        var lostConnection: String?
        for file in unit.files {
            if Task.isCancelled {
                stoppedPartWay = true
                break
            }
            if let reused = reusablePartial(file) {
                saved.append((file, reused))
                step("transfer: reused \(file.filename)")
                continue
            }
            let destination = AutoTransferKeys.freeDestination(store.destination(for: file, camera: camera))
            let relative = deliveries.relativePath(destination)
            if let relative {
                deliveries.addPartial(path: relative, key: AutoTransferKeys.key(file))
                WirelessTransfer.startWriting(partialID(relative))
            }
            do {
                defer { if let relative { WirelessTransfer.stopWriting(partialID(relative)) } }
                try await download(file, destination)
            } catch {
                if WirelessTransfer.isCancellation(error) {
                    stoppedPartWay = true
                    break
                }
                let message = WirelessTransfer.downloadFailedPrefix + CameraError.userMessage(for: error, baseURL: nil)
                if saved.isEmpty {
                    if let relative { deliveries.removePartial(paths: [relative]) }
                    return result(unit, files: [], outcome: .downloadFailed(message))
                }
                if WirelessTransfer.isConnectionLoss(error) {
                    lostConnection = message
                    break
                }
                if let relative { deliveries.removePartial(paths: [relative]) }
                note = "\(file.filename): \(message). The JPEG went on alone; the RAW stays new on the camera."
                continue
            }
            if let problem = validate(destination, file) {
                // Only the bytes this download just wrote are removed; the original is on the camera.
                try? FileManager.default.removeItem(at: destination)
                if let relative { deliveries.removePartial(paths: [relative]) }
                let message = WirelessTransfer.downloadFailedPrefix + problem
                if saved.isEmpty {
                    return result(unit, files: [], outcome: .downloadFailed(message))
                }
                note = "\(file.filename): \(message) The JPEG went on alone; the RAW stays new on the camera."
                continue
            }
            saved.append((file, destination))
            step("transfer: saved \(file.filename)")
        }
        if let lostConnection {
            // Nothing is sent or marked: the item stays new on the camera and its JPEG, kept in this
            // app, is used again next time.
            return result(unit, files: [], outcome: .downloadFailed(
                lostConnection + " The camera stopped answering before the RAW came; the pair stays new on the camera and is downloaded together next time."))
        }
        if stoppedPartWay || saved.isEmpty { return result(unit, files: [], outcome: .cancelled) }
        // The primary must be there (a RAW alone is kept only with its JPEG).
        guard saved[0].0 == unit.primary else { return result(unit, files: [], outcome: .cancelled) }
        let remoteKeys = WirelessTransfer.keys(saved.map(\.0))
        let urls = saved.map(\.1)
        if !plan.goesToPhotos(unit) {
            for key in remoteKeys { store.markDownloaded(key, camera: camera) }
            deliveries.markDelivered(remoteKeys, camera: camera, as: .keptInApp)
            deliveries.removePartial(paths: urls.compactMap(deliveries.relativePath))
            step("transfer: kept \(unit.primary.filename)")
            var kept = result(unit, files: urls, outcome: .keptInApp(plan.keptReason(unit)))
            kept.note = note
            return kept
        }
        let pending = AppFileDeliveries.Pending(files: urls.compactMap(deliveries.relativePath), camera: camera.rawValue,
                                                remoteKeys: remoteKeys, kind: unit.isVideo ? .video : .photo,
                                                downloadedAt: Date())
        guard pending.files.count == urls.count else {
            return result(unit, files: urls, outcome: .waitingForPhotos("The file was saved outside this app's folder."))
        }
        // Recorded before the Photos add: if the app ends now, the next launch finishes it. When the
        // record cannot be written (the device is full), Photos is not asked at all: an add the app
        // could not write down would be added again after a relaunch. The copies go; the files stay
        // new on the camera.
        if let error = deliveries.addPending(pending) {
            for url in urls { try? FileManager.default.removeItem(at: url) }
            deliveries.removePending(id: pending.id)
            deliveries.removePartial(paths: pending.files)
            step("transfer: pending not recorded \(unit.primary.filename)")
            return result(unit, files: [], outcome: .downloadFailed(
                WirelessTransfer.downloadFailedPrefix + CameraError.userMessage(for: error, baseURL: nil)))
        }
        step("transfer: pending recorded \(unit.primary.filename)")
        if Task.isCancelled {
            return result(unit, files: urls, outcome: .cancelled)
        }
        var delivered = await deliver(pending)
        delivered.note = note ?? delivered.note
        delivered.captureDate = unit.primary.date
        return delivered
    }

    /// Marks a pending item delivered: camera files downloaded, the pending record removed.
    private func finishDelivered(_ pending: AppFileDeliveries.Pending, check: PhotosCheck) {
        let model = pending.cameraModel ?? camera
        for key in pending.remoteKeys { store.markDownloaded(key, camera: model) }
        deliveries.markDelivered(pending.remoteKeys, camera: model,
                                 as: check == .confirmed ? .photosConfirmed : .photosUnconfirmed)
        step("deliver: marked delivered \(pending.id)")
        deliveries.removePending(id: pending.id)
        step("deliver: pending removed \(pending.id)")
    }

    /// Adds a pending download to Photos and reads it back. On success the camera files are marked
    /// downloaded and the pending record goes; otherwise the file stays in this app, still pending.
    /// An item an earlier attempt already handed to Photos is read back first and never added twice.
    /// `addAgainIfRAWMissing`: the person asked to add it again although Photos kept its JPEG
    /// without the RAW (that makes a second item).
    func deliver(_ pending: AppFileDeliveries.Pending, addAgainIfRAWMissing: Bool = false) async -> WirelessUnitResult {
        // A record write that failed meanwhile (a full device) is said, never silent: the item is in
        // Photos, but a later launch might not know it.
        let failedWritesBefore = deliveries.writeFailures
        var delivered = await deliverToPhotos(pending, addAgainIfRAWMissing: addAgainIfRAWMissing)
        if case .inPhotos = delivered.outcome, deliveries.writeFailures > failedWritesBefore {
            delivered.note = WirelessTransfer.unrecordedNote(delivered.name)
        }
        return delivered
    }

    private func deliverToPhotos(_ pending: AppFileDeliveries.Pending, addAgainIfRAWMissing: Bool) async -> WirelessUnitResult {
        let urls = pending.files.map(deliveries.url(forRelativePath:))
        let name = urls.first?.lastPathComponent ?? pending.id
        var base = WirelessUnitResult(name: name, isVideo: pending.kind == .video, isPair: urls.count > 1,
                                      localFiles: urls, outcome: .cancelled)
        guard WirelessTransfer.claim(pending.id) else {
            base.outcome = .waitingForPhotos("It is being added to Photos already.")
            return base
        }
        defer { WirelessTransfer.release(pending.id) }
        guard !urls.isEmpty, urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            // The file was removed from this app (Files app or Delete): nothing to add. The camera
            // file is not marked downloaded, so it is offered again.
            deliveries.removePending(id: pending.id)
            base.outcome = .downloadFailed("The downloaded file is no longer in this app; download it again from the camera.")
            return base
        }
        if let earlier = pending.asset {
            // An earlier attempt was cut off after Photos was handed this item: if Photos kept it,
            // it is done (adding it again would make a second copy).
            let expectation = PhotosExpectation(kind: pending.kind, hasAlternateRAW: pending.kind == .photo && urls.count > 1,
                                                rawName: urls.count > 1 ? urls[1].lastPathComponent : nil)
            let checks = await PhotosVerifier.confirm([pending.id: (asset: earlier, expect: expectation)], reader: reader, delays: [])
            if checks[pending.id] == .confirmed {
                deliveries.recordPhotos(files: urls, asset: earlier, check: .confirmed, album: nil)
                finishDelivered(pending, check: .confirmed)
                base.outcome = .inPhotos(.confirmed)
                return base
            }
            // Photos still has the JPEG but not its RAW: adding it again makes a second item, so
            // that happens only when the person asks (the reason says so), never on its own.
            let rawMissing = PhotosCheck.notKept(PhotosVerifier.rawMissingReason(expectation.rawName))
            if checks[pending.id] == rawMissing, !addAgainIfRAWMissing {
                deliveries.updatePending(id: pending.id) { $0.attempts += 1; $0.lastError = rawMissing.failureReason }
                base.outcome = .waitingForPhotos(rawMissing.failureReason ?? PhotosVerifier.notKeptReason)
                return base
            }
        }
        let item = PhotoExporter.ExportItem(primary: urls[0], kind: pending.kind == .video ? .video : .photo,
                                            alternateRAW: urls.count > 1 ? urls[1] : nil)
        let journal = self.deliveries
        let pendingID = pending.id
        let primaryPath = urls[0].path
        let result: PhotoExportResult
        do {
            result = try await sender.send(item, camera: pending.cameraModel ?? camera, willCommit: { identifiers in
                if let asset = identifiers[primaryPath] {
                    journal.updatePending(id: pendingID) { $0.asset = asset }
                }
            }, deferResourceCheck: true)
        } catch {
            if WirelessTransfer.isCancellation(error) {
                // Suspended or stopped: still pending, finished later (not a failed attempt).
                return base
            }
            let reason = CameraError.userMessage(for: error, baseURL: nil)
            deliveries.updatePending(id: pending.id) { $0.attempts += 1; $0.lastError = reason }
            base.outcome = .waitingForPhotos(reason)
            return base
        }
        step("deliver: Photos answered \(pending.id)")
        if let asset = result.resourcesPending[urls[0]] {
            // In Photos; its RAW is checked at the end of this download (or at the next launch),
            // never right after the add (that read stalled for minutes in tests). Until then it is
            // not delivered: the camera files stay new to this app's records and its copies stay.
            deliveries.updatePending(id: pending.id) { $0.asset = asset; $0.rawCheckPending = true }
            step("deliver: RAW check deferred \(pending.id)")
            base.outcome = .waitingForPhotos(WirelessTransfer.rawCheckWaiting)
            base.album = result.albumTitle
            base.albumID = result.albumID
            return base
        }
        let check = result.checks[urls[0]] ?? .notKept(PhotosVerifier.notKeptReason)
        switch check {
        case .confirmed, .unconfirmed:
            finishDelivered(pending, check: check)
            base.outcome = .inPhotos(check)
            base.album = result.albumTitle
            base.albumID = result.albumID
            base.albumProblem = result.albumProblem
            base.notInAlbumAsset = result.notInAlbum.first
        case .notKept(let reason):
            if Task.isCancelled {
                // The read-back was cut short: the next attempt reads the item back before adding.
                return base
            }
            deliveries.updatePending(id: pending.id) { $0.attempts += 1; $0.lastError = reason }
            base.outcome = .waitingForPhotos(reason)
        }
        return base
    }

    static let rawCheckWaiting = "In Photos; RAW check pending (checked when the download ends, or later)."

    /// Added to Photos, but this device was too full to write that down.
    static func unrecordedNote(_ name: String) -> String {
        "\(name) is in Photos, but this \(DeviceWords.word) is full and the app could not note it. Free up space before the next download, or it may be added to Photos again."
    }

    /// The deferred RAW checks of pairs already found in Photos (this camera's, or every camera's):
    /// one read for all; a pair whose RAW is there is delivered (camera files marked downloaded, its
    /// copy in this app can go), one whose RAW is missing stays pending with the reason.
    func checkDeferredRAWs(allCameras: Bool = false) async -> [WirelessUnitResult] {
        let waiting = deliveries.pending(camera: allCameras ? nil : camera)
            .filter { $0.rawCheckPending == true && $0.asset != nil && WirelessTransfer.claim($0.id) }
        guard !waiting.isEmpty else { return [] }
        defer { for pending in waiting { WirelessTransfer.release(pending.id) } }
        var results: [WirelessUnitResult] = []
        var byCamera: [CameraModel: [(pending: AppFileDeliveries.Pending, item: PhotoExporter.ExportItem, asset: String)]] = [:]
        for pending in waiting {
            let urls = pending.files.map(deliveries.url(forRelativePath:))
            guard urls.count > 1, let asset = pending.asset else { continue }
            let item = PhotoExporter.ExportItem(primary: urls[0], kind: .photo, alternateRAW: urls[1])
            byCamera[pending.cameraModel ?? camera, default: []].append((pending, item, asset))
        }
        for (model, group) in byCamera {
            step("deliver: checking \(group.count) RAW files")
            let sender = self.sender
            let items = group.map { (item: $0.item, asset: $0.asset) }
            guard let checks = await PhotosWatchdog.run(seconds: rawCheckTimeout, {
                await sender.checkRAWs(items, camera: model)
            }) else {
                // Photos did not answer: they stay pending (in Photos, not delivered, copies kept)
                // and are checked again at the next connection or launch.
                ImportLog.shared.append("Photos did not answer the RAW check of \(group.count) Wi-Fi items in \(Int(rawCheckTimeout)) s; checked again later")
                for (_, item, _) in group {
                    results.append(WirelessUnitResult(name: item.primary.lastPathComponent, isVideo: false, isPair: true,
                                                      localFiles: item.files, outcome: .waitingForPhotos(WirelessTransfer.rawCheckWaiting)))
                }
                continue
            }
            for (pending, item, asset) in group {
                var result = WirelessUnitResult(name: item.primary.lastPathComponent, isVideo: false, isPair: true,
                                                localFiles: item.files, outcome: .cancelled)
                let check = checks[item.primary] ?? .notKept(PhotosVerifier.notKeptReason)
                switch check {
                case .confirmed, .unconfirmed:
                    deliveries.recordPhotos(files: item.files, asset: asset, check: check, album: nil)
                    finishDelivered(pending, check: check)
                    result.outcome = .inPhotos(check)
                case .notKept(let reason):
                    deliveries.updatePending(id: pending.id) { $0.rawCheckPending = nil; $0.attempts += 1; $0.lastError = reason }
                    result.outcome = .waitingForPhotos(reason)
                }
                results.append(result)
            }
        }
        return results
    }

    /// Finishes this camera's pending downloads (or every camera's when `allCameras`): first the
    /// deferred RAW checks, then the rest.
    func finishPending(allCameras: Bool = false, maxAttempts: Int = 3, addAgainIfRAWMissing: Bool = false) async -> [WirelessUnitResult] {
        var results = await checkDeferredRAWs(allCameras: allCameras)
        let checked = Set(results.compactMap { $0.localFiles.first.flatMap(deliveries.relativePath) })
        for pending in deliveries.pending(camera: allCameras ? nil : camera)
        where pending.attempts < maxAttempts && !WirelessTransfer.isClaimed(pending.id) && !checked.contains(pending.id) {
            if Task.isCancelled { break }
            results.append(await deliver(pending, addAgainIfRAWMissing: addAgainIfRAWMissing))
        }
        return results
    }

    private func result(_ unit: WirelessUnit, files: [URL], outcome: WirelessUnitResult.Outcome) -> WirelessUnitResult {
        WirelessUnitResult(name: unit.primary.filename, isVideo: unit.isVideo, isPair: unit.raw != nil && files.count > 1,
                           localFiles: files, outcome: outcome, captureDate: unit.primary.date)
    }
}

// MARK: - A session (one tap of Download, one auto-transfer connection, or finishing pending items)

struct WirelessSession: Sendable {
    enum Origin: String, Sendable {
        case download
        case autoTransfer
        case finishing
    }

    let id: String
    let camera: CameraModel
    let origin: Origin
    let startedAt: Date
    var endedAt: Date?
    var results: [WirelessUnitResult] = []
    var requested = 0
    var cancelled = false
    /// Stopped because iOS ended the app's background time (it resumes when the app is back).
    var pausedForBackground = false
    /// The plan of the session (for the per-kind "went to" line).
    var plan: WirelessPlan?

    init(camera: CameraModel, origin: Origin, startedAt: Date = Date(), id: String = UUID().uuidString) {
        self.id = id
        self.camera = camera
        self.origin = origin
        self.startedAt = startedAt
    }

    private func count(_ match: (WirelessUnitResult) -> Bool) -> Int { results.filter(match).count }

    private func isIn(_ r: WirelessUnitResult, _ check: PhotosCheck) -> Bool { r.outcome == .inPhotos(check) }

    var photosConfirmed: Int { count { !$0.isVideo && isIn($0, .confirmed) } }
    var videosConfirmed: Int { count { $0.isVideo && isIn($0, .confirmed) } }
    var photosUnconfirmed: Int { count { !$0.isVideo && isIn($0, .unconfirmed) } }
    var videosUnconfirmed: Int { count { $0.isVideo && isIn($0, .unconfirmed) } }
    var inPhotos: Int { photosConfirmed + videosConfirmed + photosUnconfirmed + videosUnconfirmed }

    func kept(_ reason: WirelessUnitResult.KeptReason, videos: Bool) -> Int {
        count { $0.isVideo == videos && $0.outcome == .keptInApp(reason) }
    }

    var waiting: [WirelessUnitResult] {
        results.filter { if case .waitingForPhotos = $0.outcome { return true } else { return false } }
    }

    var downloadFailures: [WirelessUnitResult] {
        results.filter { if case .downloadFailed = $0.outcome { return true } else { return false } }
    }

    var stopped: Int { count { $0.outcome == .cancelled } + max(0, requested - results.count) }

    /// Videos kept in this app because videos stay out of Photos (for "Add the 4 videos to Photos").
    var videosKeptOut: [URL] {
        results.filter { $0.isVideo && $0.outcome == .keptInApp(.videosStayInApp) }.flatMap(\.localFiles)
    }

    var albumTitle: String? { results.compactMap(\.album).first }
    var albumID: String? { results.compactMap(\.albumID).first }
    var albumProblem: String? { results.compactMap(\.albumProblem).last }
    var notInAlbumAssets: [String] { results.compactMap(\.notInAlbumAsset) }

    /// "18 photos added to Photos (album “X”) · 4 videos kept in this app"
    var line: String { summaryLine(includingStop: true) }

    /// `includingStop` false: without the "paused …" / "stopped …" part, for a screen that says the pause in its
    /// own sentence (it was said twice); "" when nothing else happened.
    func summaryLine(includingStop: Bool) -> String {
        var parts: [String] = []
        let album = albumTitle.map { " (album \u{201C}\($0)\u{201D})" } ?? ""
        if photosConfirmed > 0 { parts.append("\(PhotosWording.photos(photosConfirmed)) added to Photos\(album)") }
        if videosConfirmed > 0 { parts.append("\(PhotosWording.videos(videosConfirmed)) added to Photos\(photosConfirmed > 0 ? "" : album)") }
        if photosUnconfirmed > 0 { parts.append("\(PhotosWording.photos(photosUnconfirmed)) \(PhotosWording.addOnlyNote)") }
        if videosUnconfirmed > 0 { parts.append("\(PhotosWording.videos(videosUnconfirmed)) \(PhotosWording.addOnlyNote)") }
        let keptAppPhotos = kept(.destinationIsApp, videos: false)
        let keptAppVideos = kept(.destinationIsApp, videos: true)
        if keptAppPhotos > 0 { parts.append("\(PhotosWording.photos(keptAppPhotos)) kept in this app only (not in Photos)") }
        if keptAppVideos > 0 { parts.append("\(PhotosWording.videos(keptAppVideos)) kept in this app only (not in Photos)") }
        let keptVideos = kept(.videosStayInApp, videos: true)
        if keptVideos > 0 { parts.append("\(PhotosWording.videos(keptVideos)) kept in this app") }
        let other = kept(.notAPhotosFile, videos: false) + kept(.notAPhotosFile, videos: true)
        if other > 0 { parts.append("\(PhotosWording.files(other)) kept in this app (Photos does not take them)") }
        let checkPending = waiting.filter(\.isRAWCheckPending).count
        if waiting.count > checkPending {
            parts.append("\(PhotosWording.items(waiting.count - checkPending)) downloaded but not in Photos yet (kept in this app)")
        }
        if checkPending > 0 {
            parts.append("\(checkPending == 1 ? "1 pair" : "\(checkPending.formatted()) pairs") in Photos: RAW check pending")
        }
        if !downloadFailures.isEmpty {
            parts.append("\(PhotosWording.items(downloadFailures.count)) not downloaded (still on the camera)")
        }
        if includingStop, cancelled || stopped > 0 {
            parts.append(pausedForBackground
                ? "paused while the app was in the background: \(PhotosWording.items(stopped)) not done yet"
                : "stopped: \(PhotosWording.items(stopped)) not done")
        }
        if parts.isEmpty {
            if !includingStop { return "" }
            return origin == .finishing ? "Nothing was waiting for Photos." : "Nothing was downloaded."
        }
        // A line that starts with the pause or stop starts with a capital ("Paused while the app was …").
        let joined = parts.joined(separator: " \u{00B7} ")
        var text = (joined.first?.uppercased() ?? "") + joined.dropFirst()
        if let problem = albumProblem { text += ". " + problem }
        return text
    }

    /// Item 8: "22 items (26 files: 4 RAW+JPEG pairs, 4 videos)"
    var countsLine: String {
        let done = results.filter { !$0.localFiles.isEmpty }
        let files = done.reduce(0) { $0 + $1.localFiles.count }
        let pairs = done.filter(\.isPair).count
        let videos = done.filter(\.isVideo).count
        return ImportCounts.line(items: done.count, files: files, pairs: pairs, videos: videos)
    }

    /// Per kind, where it went: "Photos → Photos library, album “X” · Videos → kept in this app".
    var placementLine: String {
        func place(videos: Bool) -> String? {
            let mine = results.filter { $0.isVideo == videos && !$0.localFiles.isEmpty }
            guard !mine.isEmpty else { return nil }
            var places: [String] = []
            if mine.contains(where: { if case .inPhotos = $0.outcome { return true } else { return $0.isRAWCheckPending } }) {
                places.append(PhotosWording.place(album: albumTitle))
            }
            if mine.contains(where: { if case .keptInApp = $0.outcome { return true } else { return false } }) {
                places.append("kept in this app")
            }
            if mine.contains(where: { if case .waitingForPhotos = $0.outcome { return !$0.isRAWCheckPending } else { return false } }) {
                places.append("kept in this app, not in Photos yet")
            }
            return (videos ? "Videos \u{2192} " : "Photos \u{2192} ") + places.joined(separator: "; ")
        }
        let lines = [place(videos: false), place(videos: true)].compactMap { $0 }
        return lines.isEmpty ? "Nothing" : lines.joined(separator: " \u{00B7} ")
    }

    var sourceName: String {
        switch origin {
        case .download: return "\(camera.displayName) (Wi-Fi)"
        case .autoTransfer: return "\(camera.displayName) (auto-transfer)"
        case .finishing: return "\(camera.displayName) (finishing downloads)"
        }
    }

    /// "Finishing 23 photos from DJI Osmo Action 6 that were downloaded but not yet added to Photos"
    static func finishingLine(_ pending: [AppFileDeliveries.Pending], camera: CameraModel?) -> String {
        let videos = pending.filter { $0.kind == .video }.count
        let photos = pending.count - videos
        var what: [String] = []
        if photos > 0 { what.append(PhotosWording.photos(photos)) }
        if videos > 0 { what.append(PhotosWording.videos(videos)) }
        let from = camera.map { " from \($0.displayName)" } ?? ""
        return "Finishing \(what.joined(separator: " and "))\(from) that were downloaded but not yet added to Photos"
    }

    var hasAnything: Bool { !results.isEmpty || cancelled }

    /// The Import History entry.
    func historyEntry(endedAt: Date = Date()) -> ImportHistoryEntry {
        var problems: [ImportHistoryEntry.Problem] = []
        for result in results {
            switch result.outcome {
            case .waitingForPhotos(let reason):
                problems.append(.init(name: result.name, reason: result.isRAWCheckPending
                    ? "In Photos. Its RAW file is checked later; the copy stays in this app until then."
                    : "Not in Photos yet (kept in this app): \(reason)"))
            case .downloadFailed(let reason):
                problems.append(.init(name: result.name, reason: reason + " It is still on the camera."))
            default:
                break
            }
            if let note = result.note { problems.append(.init(name: result.name, reason: note)) }
        }
        let notDone = waiting.count + downloadFailures.count
        // An item stopped part-way (also without a Stop tap: auto-transfer, background time ending)
        // means the session did not run through: never shown as finished.
        let outcome: ImportHistoryEntry.Outcome = (cancelled || stopped > 0) ? .stopped
            : (notDone > 0 ? .finishedWithProblems : .finished)
        let keptAll = results.filter { if case .keptInApp = $0.outcome { return true } else { return false } }.count
        var entry = ImportHistoryEntry(id: id, sourceName: sourceName, startedAt: startedAt, endedAt: endedAt,
                                       outcome: outcome, destination: placementLine,
                                       imported: inPhotos + keptAll, alreadyImported: 0, notImported: notDone,
                                       remaining: 0, cause: nil, problems: problems)
        entry.summaryLine = line
        entry.countsLine = countsLine
        entry.unconfirmed = photosUnconfirmed + videosUnconfirmed
        entry.albumProblem = albumProblem
        entry.origin = origin.rawValue
        if outcome == .stopped && pausedForBackground { entry.stopReason = .systemPaused }
        return entry
    }

    /// Lines for the import log.
    var logLines: [String] {
        var lines = ["\(sourceName): \(line) \u{2014} \(countsLine)"]
        for result in results {
            switch result.outcome {
            case .inPhotos(let check): lines.append("  \(result.name): \(check == .confirmed ? "in Photos (read back)" : PhotosWording.addOnlyNote)")
            case .keptInApp: lines.append("  \(result.name): kept in this app")
            case .waitingForPhotos(let reason):
                lines.append(result.isRAWCheckPending
                    ? "  \(result.name): in Photos; RAW check pending, copy kept in this app"
                    : "  \(result.name): not in Photos yet, kept in this app: \(reason)")
            case .downloadFailed(let reason): lines.append("  \(result.name): \(reason)")
            case .cancelled: lines.append("  \(result.name): stopped")
            }
        }
        return lines
    }

    /// Records the session in Import History and the import log.
    func record(history: ImportHistoryStore = .shared, log: ImportLog = .shared) {
        guard hasAnything else { return }
        history.record(historyEntry(endedAt: endedAt ?? Date()))
        for line in logLines.prefix(400) { log.append(line) }
        NotificationCenter.default.post(name: .importHistoryChanged, object: nil)
    }
}

// MARK: - One Download tap

@MainActor
enum WirelessRun {
    /// One Download tap: downloads finished earlier but not in Photos yet go first (from this app's
    /// copies), then each unit in order. Stops at the first unit that was stopped (cancelled).
    static func run(camera: CameraModel, units: [WirelessUnit], plan: WirelessPlan, transfer: WirelessTransfer,
                    finishPendingFirst: Bool, download: @escaping WirelessTransfer.Downloader,
                    pendingFinished: () -> Void = {},
                    willStart: (WirelessUnit) -> Void = { _ in },
                    didFinish: (WirelessUnit, WirelessUnitResult) -> Void = { _, _ in }) async -> WirelessSession {
        var session = WirelessSession(camera: camera, origin: .download)
        session.plan = plan
        session.requested = units.count
        if finishPendingFirst {
            let earlier = await transfer.finishPending()
            session.results.append(contentsOf: earlier)
            session.requested += earlier.count
            if earlier.contains(where: { $0.outcome == .cancelled }) { session.cancelled = true }
            pendingFinished()
        }
        for unit in units {
            if session.cancelled || Task.isCancelled {
                session.cancelled = true
                break
            }
            willStart(unit)
            let result = await transfer.transfer(unit, plan: plan, download: download)
            session.results.append(result)
            if result.outcome == .cancelled { session.cancelled = true }
            didFinish(unit, result)
            if session.cancelled { break }
        }
        // The pairs whose RAW check waited: checked now, in one read, and their results updated.
        if !Task.isCancelled {
            for checked in await transfer.checkDeferredRAWs() {
                if let index = session.results.lastIndex(where: { $0.localFiles.first == checked.localFiles.first }) {
                    var updated = session.results[index]
                    updated.outcome = checked.outcome
                    session.results[index] = updated
                } else {
                    session.results.append(checked)
                }
            }
        }
        return session
    }
}

/// What a paused download picks up again: the files it was asked for that the camera still lists
/// and that are still new (not downloaded, not waiting for Photos), in the listing's order.
enum WirelessResume {
    static func items(wanted: Set<String>, new: [RemotePhoto]) -> [RemotePhoto] {
        new.filter { wanted.contains($0.id) }
    }
}

extension Notification.Name {
    /// Import History or the app's files changed outside the importer (Wi-Fi downloads).
    static let importHistoryChanged = Notification.Name("importHistoryChanged")
}

/// Item counts people can reconcile with the files they see.
enum ImportCounts {
    /// "22 items (26 files: 4 RAW+JPEG pairs, 4 videos)"; "3 items" when items and files agree and
    /// nothing is a pair or a video.
    static func line(items: Int, files: Int, pairs: Int, videos: Int) -> String {
        let head = PhotosWording.items(items)
        var details: [String] = []
        if pairs > 0 { details.append(pairs == 1 ? "1 RAW+JPEG pair" : "\(pairs.formatted()) RAW+JPEG pairs") }
        if videos > 0 { details.append(PhotosWording.videos(videos)) }
        if files == items && details.isEmpty { return head }
        return "\(head) (\(PhotosWording.files(files))\(details.isEmpty ? "" : ": " + details.joined(separator: ", ")))"
    }
}

// MARK: - Camera clock

/// Capture dates that cannot be right for files just shot (years old, or in the future): Photos files
/// them at that date, so they seem missing from the top of the library. Dates are never changed.
enum CameraClockCheck {
    struct Warning: Equatable, Sendable {
        /// The day to look under in Photos.
        var day: Date
        var isFuture: Bool
        var message: String
    }

    static func check(dates: [Date], now: Date = Date(), calendar: Calendar = .current) -> Warning? {
        guard !dates.isEmpty else { return nil }
        let future = dates.filter { $0 > now.addingTimeInterval(36 * 3600) }
        let suspicious: [Date]
        let isFuture: Bool
        if !future.isEmpty {
            suspicious = future
            isFuture = true
        } else if let newest = dates.max(), newest < now.addingTimeInterval(-2 * 365 * 24 * 3600) {
            suspicious = dates
            isFuture = false
        } else {
            return nil
        }
        var byDay: [Date: Int] = [:]
        for date in suspicious { byDay[calendar.startOfDay(for: date), default: 0] += 1 }
        guard let day = byDay.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value })?.key else { return nil }
        return Warning(day: day, isFuture: isFuture, message: message(day: day, isFuture: isFuture, timeZone: calendar.timeZone))
    }

    static func message(day: Date, isFuture: Bool, timeZone: TimeZone = .current) -> String {
        let text = day.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: timeZone))
        let why = isFuture ? "dated in the future" : "dated years ago"
        return "This camera's clock looks wrong (photos \(why), \(text)): they will appear at that date in Photos. Look under \(text), or in Recents or Recently Saved, which show them by date added. If they really were taken then, ignore this."
    }
}
