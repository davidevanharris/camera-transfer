import Foundation

/// `CameraClient` for the DJI Osmo Action 6 over its own Wi-Fi (EXPERIMENTAL, community protocol):
/// the media list comes over the UDP datalink (`DJIDatalinkSession`, which also holds playback
/// mode), files and thumbnails over HTTP `GET /v2?storage=N&path=...` with Range resume.
/// The datalink must already be open (see `CameraBrowserViewModel`).
final class DJIClient: CameraClient, @unchecked Sendable {
    static let modelName = "DJI Osmo Action 6"
    /// Pages per store on the first listing (45 files each); later listings re-read the newest page.
    static let maxPages = 40

    let baseURL: URL
    let session: DJIDatalinkSession
    private let http: CameraHTTP
    private let probeHTTP: CameraHTTP
    private let log: @Sendable (String) -> Void

    private let lock = NSLock()
    /// RemotePhoto.id -> where it lives on the camera.
    private var entries: [String: Entry] = [:]
    private var listed: [RemotePhoto] = []
    private var listedOnce = false
    /// media path of a JPEG -> whether a DNG exists beside it (probed once per session).
    private var dngProbes: [String: Bool] = [:]
    private var dngProbingDisabled = false

    private func locked<R>(_ body: () throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private struct Entry {
        let store: DJIStore
        let mediaPath: String
        let thumbPath: String?
    }

    init(baseURL: URL, session: DJIDatalinkSession, log: @escaping @Sendable (String) -> Void) {
        self.baseURL = baseURL
        self.session = session
        self.log = log
        self.http = CameraHTTP(baseURL: baseURL, requestTimeout: 20)
        self.probeHTTP = CameraHTTP(baseURL: baseURL, requestTimeout: 3)
    }

    func ping() async throws -> String {
        DJIClient.modelName
    }

    func waitUntilReachable(timeout: TimeInterval) async throws {
        // The datalink handshake already proved the camera is there.
    }

    func deviceInfo() async throws -> CameraDeviceInfo {
        let status = await session.status
        var storages: [CameraStorage] = []
        for store in status.stores {
            let name = store.storeID == 0 ? DJIStore.sd.storageName : DJIStore.internalStorage.storageName
            storages.append(CameraStorage(name: name, equipped: store.totalMiB > 0, numberOfPhotos: nil, numberOfMovies: nil))
        }
        return CameraDeviceInfo(model: DJIClient.modelName, firmware: nil, batteryPercent: status.batteryPercent, storages: storages)
    }

    func listPhotos() async throws -> [RemotePhoto] {
        let firstTime: Bool = locked { !listedOnce }
        let listings = try await session.list(maxPages: firstTime ? DJIClient.maxPages : 1)
        var fresh: [RemotePhoto] = []
        var newEntries: [String: Entry] = [:]
        var jpegs: [(photo: RemotePhoto, store: DJIStore, mediaPath: String, thumb: String?)] = []
        var skipped = 0
        for listing in listings {
            for record in listing.records {
                guard DJIManifest.isListable(record) else {
                    skipped += 1
                    continue
                }
                let photo = DJIManifest.remotePhoto(record, store: listing.store)
                fresh.append(photo)
                newEntries[photo.id] = Entry(store: listing.store, mediaPath: record.mediaPath, thumbPath: record.thumbPath)
                if photo.kind == .jpeg {
                    jpegs.append((photo, listing.store, record.mediaPath, record.thumbPath))
                }
            }
            if listing.incomplete {
                log("The \(listing.store.label) list may be incomplete")
            }
        }
        if skipped > 0 {
            log("Skipped \(skipped) listed files that are not photos, DNGs or videos")
        }

        // JPEG+RAW leaves an unlisted .DNG beside the JPEG (Osmosis section 1a): probe with HEAD.
        for jpeg in jpegs {
            if let dng = await dngPhoto(for: jpeg.photo, store: jpeg.store, mediaPath: jpeg.mediaPath) {
                fresh.append(dng)
                newEntries[dng.id] = Entry(store: jpeg.store, mediaPath: DJIPaths.dngPath(forMediaPath: jpeg.mediaPath), thumbPath: jpeg.thumb)
            }
        }

        return locked {
            for (id, entry) in newEntries { entries[id] = entry }
            if listedOnce {
                // Later listings read only the newest page of each store: keep the older files.
                let freshIDs = Set(fresh.map(\.id))
                listed = fresh + listed.filter { !freshIDs.contains($0.id) }
            } else {
                listed = fresh
                listedOnce = true
            }
            return listed
        }
    }

    private func dngPhoto(for jpeg: RemotePhoto, store: DJIStore, mediaPath: String) async -> RemotePhoto? {
        let state: (disabled: Bool, known: Bool?) = locked { (dngProbingDisabled, dngProbes[mediaPath]) }
        if state.disabled { return nil }
        let exists: Bool
        var length: Int64?
        if let known = state.known {
            exists = known
        } else {
            let dngPath = DJIPaths.dngPath(forMediaPath: mediaPath)
            guard let url = DJIPaths.url(base: baseURL, storage: store.httpIndex, path: dngPath) else { return nil }
            do {
                let result = try await probeHTTP.head(url, timeout: 3)
                exists = (200..<300).contains(result.status)
                length = result.length
                if exists { log("HTTP \(result.status) for HEAD \(dngPath): RAW found\(result.length.map { ", \($0) bytes" } ?? "")") }
                locked { dngProbes[mediaPath] = exists }
            } catch {
                log("HEAD \(dngPath) failed (\(CameraError.userMessage(for: error, baseURL: nil))); not probing for DNG files again this session")
                locked { dngProbingDisabled = true }
                return nil
            }
        }
        guard exists else { return nil }
        let name = (jpeg.filename as NSString).deletingPathExtension + ".DNG"
        return RemotePhoto(folder: jpeg.folder, filename: name, size: length, date: jpeg.date, storage: jpeg.storage)
    }

    private func entry(for photo: RemotePhoto) throws -> Entry {
        if let entry = locked({ entries[photo.id] }) {
            return entry
        }
        guard let storage = photo.storage, let store = DJIStore(storageName: storage) else {
            throw CameraError.badResponse("unknown storage for \(photo.filename)")
        }
        return Entry(store: store, mediaPath: photo.cameraPath, thumbPath: nil)
    }

    func thumbnailData(for photo: RemotePhoto) async throws -> Data {
        let entry = try entry(for: photo)
        guard let thumb = entry.thumbPath else { throw CameraError.badResponse("no thumbnail listed") }
        var lastError: Error = CameraError.badResponse("no thumbnail")
        for candidate in DJIPaths.thumbnailCandidates(thumbPath: thumb) {
            guard let url = DJIPaths.url(base: baseURL, storage: entry.store.httpIndex, path: candidate) else { continue }
            do {
                let data = try await http.get(url)
                if !data.isEmpty { return data }
            } catch {
                if Task.isCancelled { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    func download(_ photo: RemotePhoto, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let entry = try entry(for: photo)
        guard let url = DJIPaths.url(base: baseURL, storage: entry.store.httpIndex, path: entry.mediaPath) else {
            throw CameraError.invalidBaseURL(baseURL.absoluteString)
        }
        log("Downloading \(entry.mediaPath) from the \(entry.store.label)\(photo.size.map { " (\($0) bytes)" } ?? "")")
        try await http.downloadResumable(from: url, to: destination, expectedSize: photo.size,
                                         identity: AutoTransferKeys.key(photo), log: log, progress: progress)
        log("Saved \(photo.filename)")
    }

    /// Leaves playback mode and closes the datalink.
    func finishSession() async {
        await session.close()
    }
}
