import Foundation
import Photos
import CoreLocation

enum PhotoExportError: LocalizedError {
    case accessDenied
    case albumUnavailable

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "This app isn't allowed to add to Photos. To allow it, open \(AppIdentity.settingsPath("Photos")) › \(AppIdentity.displayName) and choose \"Add Photos Only\" or \"Full Access\"."
        case .albumUnavailable:
            return "The album is not available (it may have been deleted, or the app no longer has Full Access to Photos)."
        }
    }
}

/// What adding files to Photos did, read back from Photos (see `PhotosVerifier`).
struct PhotoExportResult: Sendable {
    /// Read back from Photos with every resource that was added.
    var confirmed = 0
    /// Sent with add-only access: cannot be read back.
    var unconfirmed = 0
    /// "<name>: <reason>" for each item Photos did not take or did not keep.
    var failures: [String] = []
    /// Per file (primary and RAW): the verdict and the asset.
    var checks: [URL: PhotosCheck] = [:]
    var assets: [URL: String] = [:]
    /// The album the items actually went into (nil: none).
    var albumTitle: String?
    var albumID: String?
    /// Why some or all items are not in the album the settings name.
    var albumProblem: String?
    /// Assets that are in Photos but not in that album (for "Add them to the album").
    var notInAlbum: [String] = []
    /// RAW+JPEG pairs found in Photos whose RAW is still to be checked (`deferResourceCheck`):
    /// primary file -> asset. Not counted, not recorded as in Photos, until their check passes.
    var resourcesPending: [URL: String] = [:]
    /// Counts by kind of what reached Photos (confirmed or sent).
    var photos = 0
    var videos = 0
    var pairs = 0

    /// Reached Photos as far as the app can know (confirmed or sent with add-only access).
    var added: Int { confirmed + unconfirmed }

    /// The sentence for banners and logs.
    var line: String {
        PhotosWording.result(confirmed: confirmed, unconfirmed: unconfirmed, failed: failures.count,
                             album: albumTitle, albumProblem: albumProblem)
    }
}

/// What one Photos change did, after the read-back.
struct PhotosBatchOutcome: Sendable {
    /// Entry id -> new asset identifier (placeholders handed out by Photos).
    var identifiers: [String: String] = [:]
    /// Entry id -> verdict. Every entry has one.
    var checks: [String: PhotosCheck] = [:]
    var albumTitle: String?
    var albumID: String?
    /// Entry ids that reached Photos but are not in the wanted album.
    var notInAlbum: Set<String> = []
    var albumProblem: String?
    /// Seconds spent reading the block back from Photos (items and album), for the timing line.
    var verifySeconds: Double = 0
    /// Entry ids of RAW+JPEG pairs found in Photos whose RAW is still to be checked
    /// (`addBatch(deferResourceCheck: true)`): not "in Photos" until `confirmResources` says so.
    var resourcesPending: Set<String> = []
}

/// Carries the placeholder identifier out of a `performChanges` block.
final class CreatedAssetBox: @unchecked Sendable {
    var localIdentifier: String?
}

/// Carries the placeholder identifiers of a batch out of a `performChanges` block.
final class BatchIdentifierBox: @unchecked Sendable {
    var identifiers: [String: String] = [:]
    var albumRequestFailed = false
}

/// Adds files to the Photos library using *add-only* access (or the read-write access the user granted,
/// so that the new items stay visible to the app; with Full library access into the chosen album). No library contents are read here.
/// Every photo added is recorded in `PhotoLinkStore` so RAWs can be paired with it later.
enum PhotoExporter {

    struct ExportItem: Sendable, Equatable {
        enum Kind: Sendable, Equatable { case photo, video }
        let primary: URL
        let kind: Kind
        /// A RAW file paired with a JPEG of the same name, added as the alternate resource.
        let alternateRAW: URL?

        /// The item's files, primary first.
        var files: [URL] { [primary] + (alternateRAW.map { [$0] } ?? []) }
    }

    static func requestAddOnlyAccess() async -> Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            return status == .authorized || status == .limited
        @unknown default:
            return false
        }
    }

    /// Groups JPEG + RAW files with the same base name into one asset.
    static func makeItems(from urls: [URL]) -> [ExportItem] {
        var items: [ExportItem] = []
        var consumed: Set<URL> = []
        let photoLikeOther: Set<String> = ["heic", "heif", "hif", "png", "tif", "tiff"]

        func key(_ url: URL) -> String {
            url.deletingPathExtension().path.lowercased()
        }

        let rawByKey: [String: URL] = Dictionary(
            urls.filter { FileKind.classify(filename: $0.lastPathComponent) == .raw }.map { (key($0), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for url in urls where !consumed.contains(url) {
            let kind = FileKind.classify(filename: url.lastPathComponent)
            switch kind {
            case .jpeg:
                let raw = rawByKey[key(url)]
                if let raw { consumed.insert(raw) }
                consumed.insert(url)
                items.append(ExportItem(primary: url, kind: .photo, alternateRAW: raw))
            case .raw:
                // Added on its own only if no JPEG twin exists in the selection.
                let hasJPEGTwin = urls.contains {
                    FileKind.classify(filename: $0.lastPathComponent) == .jpeg && key($0) == key(url)
                }
                if !hasJPEGTwin {
                    consumed.insert(url)
                    items.append(ExportItem(primary: url, kind: .photo, alternateRAW: nil))
                }
            case .video:
                consumed.insert(url)
                items.append(ExportItem(primary: url, kind: .video, alternateRAW: nil))
            case .other:
                if photoLikeOther.contains(url.pathExtension.lowercased()) {
                    consumed.insert(url)
                    items.append(ExportItem(primary: url, kind: .photo, alternateRAW: nil))
                }
            }
        }
        return items
    }

    /// Adds `urls` to Photos (JPEG+RAW of the same name as one item) and reads every new item back.
    /// `camera` is recorded with each photo (inferred from the file's folder if nil).
    /// `favorite`: each new item is created as a Favorite (in the same change that adds it).
    /// `creationDate` and `place`, when given, are set on every new item (an edited copy keeps the date and
    /// place its original has in Photos, which may have been corrected there).
    static func export(_ urls: [URL], camera: CameraModel? = nil, linkStore: PhotoLinkStore = .shared,
                       records: AppFileDeliveries = .shared, favorite: Bool = false,
                       creationDate: Date? = nil, place: PhotosPlace? = nil) async throws -> PhotoExportResult {
        try await export(items: makeItems(from: urls), camera: camera, linkStore: linkStore, records: records, favorite: favorite,
                         creationDate: creationDate, place: place)
    }

    /// Adds prepared items (the wireless path pairs JPEG and RAW itself) in blocks of up to 20 per
    /// Photos change, one read-back per block. A block that fails is retried one item at a time so
    /// each failure is attributed to its own item. `willCommit` receives primary file path -> new
    /// asset identifier inside each change, before Photos commits it.
    static func export(items: [ExportItem], camera: CameraModel? = nil, linkStore: PhotoLinkStore = .shared,
                       records: AppFileDeliveries = .shared,
                       reader: PhotosAssetReading = LivePhotosReader(),
                       willCommit: @escaping ([String: String]) -> Void = { _ in },
                       deferResourceCheck: Bool = false,
                       favorite: Bool = false,
                       creationDate: Date? = nil, place: PhotosPlace? = nil) async throws -> PhotoExportResult {
        if !PhotoAccess.canReadOwnAssets {
            guard await requestAddOnlyAccess() else {
                throw PhotoExportError.accessDenied
            }
        }
        var result = PhotoExportResult()
        guard !items.isEmpty else { return result }
        let target = await PhotoAlbums.resolveForImport()
        var start = 0
        while start < items.count {
            let chunk = Array(items[start..<min(start + 20, items.count)])
            start += 20
            do {
                let outcome = try await addBatch(chunk.map { entry(for: $0, camera: camera, favorite: favorite, creationDate: creationDate, place: place) }, album: target,
                                                 willCommit: willCommit, linkStore: linkStore, reader: reader,
                                                 deferResourceCheck: deferResourceCheck)
                merge(outcome, items: chunk, into: &result, records: records)
            } catch {
                if chunk.count == 1 {
                    result.failures.append("\(chunk[0].primary.lastPathComponent): \(error.localizedDescription)")
                    for url in chunk[0].files { result.checks[url] = .notKept(error.localizedDescription) }
                    continue
                }
                for item in chunk {
                    do {
                        let outcome = try await addBatch([entry(for: item, camera: camera, favorite: favorite, creationDate: creationDate, place: place)], album: target,
                                                         willCommit: willCommit, linkStore: linkStore, reader: reader,
                                                         deferResourceCheck: deferResourceCheck)
                        merge(outcome, items: [item], into: &result, records: records)
                    } catch {
                        result.failures.append("\(item.primary.lastPathComponent): \(error.localizedDescription)")
                        for url in item.files { result.checks[url] = .notKept(error.localizedDescription) }
                    }
                }
            }
        }
        if result.albumTitle == nil, let wanted = target.wantedTitle, result.added > 0, result.albumProblem == nil {
            result.albumProblem = PhotosWording.albumProblem(album: wanted, count: result.added, reason: target.problem ?? "the album was not used.")
        }
        return result
    }

    static func entry(for item: ExportItem, camera: CameraModel?, favorite: Bool = false,
                      creationDate: Date? = nil, place: PhotosPlace? = nil) -> BatchEntry {
        var entry = BatchEntry(id: item.primary.path, primary: item.primary, alternateRAW: item.alternateRAW,
                               isVideo: item.kind == .video,
                               camera: camera ?? CameraModel.inferred(from: item.primary), captureDate: nil)
        entry.favorite = favorite
        entry.creationDate = creationDate
        entry.place = place
        return entry
    }

    private static func merge(_ outcome: PhotosBatchOutcome, items: [ExportItem], into result: inout PhotoExportResult,
                              records: AppFileDeliveries) {
        if let title = outcome.albumTitle { result.albumTitle = title }
        if let id = outcome.albumID { result.albumID = id }
        if let problem = outcome.albumProblem {
            let missed = outcome.notInAlbum.count
            result.albumProblem = missed > 0 ? problem : (result.albumProblem ?? problem)
        }
        for item in items {
            let id = item.primary.path
            if outcome.resourcesPending.contains(id), let asset = outcome.identifiers[id] {
                // In Photos, its RAW not checked yet: nothing is counted or recorded before that.
                result.resourcesPending[item.primary] = asset
                continue
            }
            let check = outcome.checks[id] ?? .notKept(PhotosVerifier.notKeptReason)
            let asset = outcome.identifiers[id]
            for url in item.files {
                result.checks[url] = check
                if let asset, check.reachedPhotos { result.assets[url] = asset }
            }
            switch check {
            case .confirmed: result.confirmed += 1
            case .unconfirmed: result.unconfirmed += 1
            case .notKept(let reason): result.failures.append("\(item.primary.lastPathComponent): \(reason)")
            }
            if check.reachedPhotos {
                if item.kind == .video { result.videos += 1 } else { result.photos += 1 }
                if item.alternateRAW != nil { result.pairs += 1 }
                if let asset, outcome.notInAlbum.contains(id) { result.notInAlbum.append(asset) }
            }
            records.recordPhotos(files: item.files, asset: check.reachedPhotos ? asset : nil, check: check,
                                 album: outcome.notInAlbum.contains(id) ? nil : outcome.albumTitle)
        }
    }

    /// One item of `addBatch`.
    struct BatchEntry: Sendable {
        /// The caller's id for the item (the import unit id).
        let id: String
        let primary: URL
        let alternateRAW: URL?
        let isVideo: Bool
        let camera: CameraModel?
        let captureDate: Date?
        /// Set on the new asset (clips made from a video keep the original's date and place).
        var creationDate: Date? = nil
        var place: PhotosPlace? = nil
        /// Created as a Favorite (Save as New Photo with "Favorite the New Photo" on).
        var favorite = false
    }

    /// A place for a new asset (plain numbers, so entries stay Sendable).
    struct PhotosPlace: Sendable, Equatable {
        var latitude: Double
        var longitude: Double
        var altitude: Double = 0
        var horizontalAccuracy: Double = 0
        var verticalAccuracy: Double = -1

        init(latitude: Double, longitude: Double, altitude: Double = 0, horizontalAccuracy: Double = 0, verticalAccuracy: Double = -1) {
            self.latitude = latitude
            self.longitude = longitude
            self.altitude = altitude
            self.horizontalAccuracy = horizontalAccuracy
            self.verticalAccuracy = verticalAccuracy
        }

        init(_ location: CLLocation) {
            self.init(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                      altitude: location.altitude, horizontalAccuracy: max(0, location.horizontalAccuracy),
                      verticalAccuracy: location.verticalAccuracy)
        }

        var location: CLLocation {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), altitude: altitude,
                       horizontalAccuracy: horizontalAccuracy, verticalAccuracy: verticalAccuracy, timestamp: Date())
        }
    }

    /// Adds several items in ONE Photos change (atomic: all or none) and records them in
    /// `PhotoLinkStore` with a single write. Each item gets its own creation request and placeholder,
    /// so the result says which asset belongs to which entry. `willCommit` receives entry id -> asset
    /// identifier inside the change block, before Photos commits it. Returns the same mapping.
    /// After the change, every item is read back (`PhotosVerifier.check`, one fetch for the block),
    /// and so is album membership: only items Photos kept are recorded in `PhotoLinkStore`.
    static func addBatch(_ entries: [BatchEntry], album target: PhotoAlbums.Target,
                         willCommit: @escaping ([String: String]) -> Void,
                         linkStore: PhotoLinkStore = .shared,
                         reader: PhotosAssetReading = LivePhotosReader(),
                         recheckDelays: [TimeInterval] = PhotosVerifier.recheckDelays,
                         deferResourceCheck: Bool = false) async throws -> PhotosBatchOutcome {
        guard !entries.isEmpty else { return PhotosBatchOutcome() }
        let album = target.album
        let box = BatchIdentifierBox()
        let changeWatch = PhotosWatch.start("a Photos change of \(entries.count) items")
        defer { changeWatch.cancel() }
        try await PHPhotoLibrary.shared().performChanges {
            var placeholders: [PHObjectPlaceholder] = []
            var identifiers: [String: String] = [:]
            for entry in entries {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                options.originalFilename = entry.primary.lastPathComponent
                if entry.isVideo {
                    request.addResource(with: .video, fileURL: entry.primary, options: options)
                } else {
                    request.addResource(with: .photo, fileURL: entry.primary, options: options)
                    if let raw = entry.alternateRAW {
                        let rawOptions = PHAssetResourceCreationOptions()
                        rawOptions.shouldMoveFile = false
                        rawOptions.originalFilename = raw.lastPathComponent
                        request.addResource(with: .alternatePhoto, fileURL: raw, options: rawOptions)
                    }
                }
                if let date = entry.creationDate { request.creationDate = date }
                if let place = entry.place { request.location = place.location }
                if entry.favorite { request.isFavorite = true }
                if let placeholder = request.placeholderForCreatedAsset {
                    placeholders.append(placeholder)
                    identifiers[entry.id] = placeholder.localIdentifier
                }
            }
            if let album, !placeholders.isEmpty {
                if let albumRequest = PHAssetCollectionChangeRequest(for: album) {
                    albumRequest.addAssets(placeholders as NSArray)
                } else {
                    box.albumRequestFailed = true
                }
            }
            box.identifiers = identifiers
            willCommit(identifiers)
        }
        let identifiers = box.identifiers
        var outcome = PhotosBatchOutcome(identifiers: identifiers)
        var expectations: [String: (asset: String?, expect: PhotosExpectation)] = [:]
        for entry in entries {
            expectations[entry.id] = (asset: identifiers[entry.id],
                                      expect: PhotosExpectation(kind: entry.isVideo ? .video : .photo,
                                                        hasAlternateRAW: !entry.isVideo && entry.alternateRAW != nil,
                                                        rawName: entry.alternateRAW?.lastPathComponent))
        }
        // The read-back: one fetch for the block (plus, only for items not visible yet, one fetch per
        // bounded re-check), and one for album membership. Never on the main actor.
        changeWatch.cancel()
        let verifyStart = Date()
        let readWatch = PhotosWatch.start("reading back a Photos block of \(entries.count) items")
        defer { readWatch.cancel() }
        let timed = TimedPhotosReader(reader)
        let reader: PhotosAssetReading = timed
        // Listing a just-added asset's resources can stall while Photos is still taking its files in
        // (seen for minutes in the simulator with large RAWs and videos). Deferred: existence and
        // media type now, a pair's RAW checked later by `confirmResources`.
        let deferring = deferResourceCheck && reader.canRead
        outcome.checks = await PhotosVerifier.confirm(expectations, reader: reader, delays: recheckDelays,
                                                      listResources: !deferring)
        if deferring {
            outcome.resourcesPending = Set(entries.filter { entry in
                !entry.isVideo && entry.alternateRAW != nil && outcome.checks[entry.id] == .confirmed
            }.map(\.id))
        }
        let kept = entries.filter { outcome.checks[$0.id]?.reachedPhotos == true }
        let keptAssets = kept.compactMap { identifiers[$0.id] }
        if let album {
            let title = album.localizedTitle ?? target.wantedTitle ?? "Album"
            if box.albumRequestFailed {
                outcome.notInAlbum = Set(kept.map(\.id))
                outcome.albumProblem = PhotosWording.albumProblem(album: title, count: kept.count,
                                                                  reason: "Photos did not allow adding to the album.")
            } else if reader.canRead, !keptAssets.isEmpty {
                let members = reader.members(ofAlbum: album.localIdentifier, among: keptAssets)
                let missing = kept.filter { identifiers[$0.id].map { !members.contains($0) } ?? true }
                outcome.notInAlbum = Set(missing.map(\.id))
                if !missing.isEmpty {
                    outcome.albumProblem = PhotosWording.albumProblem(album: title, count: missing.count,
                                                                      reason: "they were not in the album when the app checked.")
                }
            }
            if outcome.notInAlbum.count < kept.count {
                outcome.albumTitle = title
                outcome.albumID = album.localIdentifier
            }
            if !outcome.notInAlbum.isEmpty { outcome.albumID = album.localIdentifier }
        } else if let wanted = target.wantedTitle, !kept.isEmpty {
            outcome.notInAlbum = Set(kept.map(\.id))
            outcome.albumProblem = PhotosWording.albumProblem(album: wanted, count: kept.count,
                                                              reason: target.problem ?? "the album could not be used.")
        }
        outcome.verifySeconds = Date().timeIntervalSince(verifyStart)
        if outcome.verifySeconds >= 0.5 {
            ImportLog.shared.append("Reading back a Photos block of \(entries.count) items took "
                                    + String(format: "%.2f s: ", outcome.verifySeconds) + timed.summary)
        }
        if let problem = outcome.albumProblem { ImportLog.shared.append(problem) }
        for (id, check) in outcome.checks {
            if case .notKept(let reason) = check {
                let name = entries.first { $0.id == id }?.primary.lastPathComponent ?? id
                ImportLog.shared.append("\(name): \(reason)")
            }
        }
        recordLinks(kept.filter { !outcome.resourcesPending.contains($0.id) }, identifiers: identifiers, linkStore: linkStore)
        return outcome
    }

    /// The RAW check of pairs `addBatch(deferResourceCheck: true)` left pending: one read listing
    /// their resources (photo and RAW alternate must be there), then the kept ones are recorded in
    /// `PhotoLinkStore`. entry id -> verdict.
    static func confirmResources(_ pending: [(entry: BatchEntry, asset: String)],
                                 linkStore: PhotoLinkStore = .shared,
                                 reader: PhotosAssetReading = LivePhotosReader()) async -> (checks: [String: PhotosCheck], seconds: Double) {
        guard !pending.isEmpty else { return ([:], 0) }
        let start = Date()
        let watch = PhotosWatch.start("checking the RAW files of \(pending.count) items")
        defer { watch.cancel() }
        let timed = TimedPhotosReader(reader)
        var expectations: [String: (asset: String?, expect: PhotosExpectation)] = [:]
        for (entry, asset) in pending {
            expectations[entry.id] = (asset: asset, expect: PhotosExpectation(kind: .photo, hasAlternateRAW: true,
                                                                             rawName: entry.alternateRAW?.lastPathComponent))
        }
        // They were found already: no waiting, one read, on its own queue (a read Photos does not
        // answer then holds that queue, never a Swift concurrency thread the import needs).
        let frozen = expectations
        let checks: [String: PhotosCheck] = await withCheckedContinuation { continuation in
            rawCheckBusy.set(true)
            PhotoExporter.rawCheckQueue.async {
                let result = PhotosVerifier.check(frozen, reader: timed)
                rawCheckBusy.set(false)
                continuation.resume(returning: result)
            }
        }
        let seconds = Date().timeIntervalSince(start)
        ImportLog.shared.append("Checked the RAW files of \(pending.count) items added earlier: "
                                + String(format: "%.2f s: ", seconds) + timed.summary)
        for (entry, _) in pending {
            if case .notKept(let reason)? = checks[entry.id] {
                ImportLog.shared.append("\(entry.primary.lastPathComponent): \(reason)")
            }
        }
        let kept = pending.filter { checks[$0.entry.id] == .confirmed }
        recordLinks(kept.map(\.entry), identifiers: Dictionary(kept.map { ($0.entry.id, $0.asset) }, uniquingKeysWith: { first, _ in first }),
                    linkStore: linkStore)
        return (checks, seconds)
    }

    /// Where RAW checks read Photos (one at a time).
    static let rawCheckQueue = DispatchQueue(label: "photos-raw-check", qos: .utility)
    /// A RAW check is inside Photos (still, when a watchdog gave up on it: Photos is stuck in it,
    /// and a new check would only wait behind it).
    static let rawCheckBusy = ImportCancelFlag()

    /// Records kept photos in `PhotoLinkStore` with one write.
    private static func recordLinks(_ kept: [BatchEntry], identifiers: [String: String], linkStore: PhotoLinkStore) {
        let readWrite = PhotoAccess.canReadOwnAssets
        for entry in kept where !entry.isVideo {
            guard let identifier = identifiers[entry.id] else { continue }
            let primaryIsRAW = FileKind.classify(filename: entry.primary.lastPathComponent) == .raw
            let captureTime = entry.captureDate.map { CaptureTime(date: $0, isApproximate: false) } ?? CaptureTimeReader.read(entry.primary)
            let body = CameraBody.read(entry.primary)
            linkStore.add(PhotoLink(localIdentifier: identifier,
                                    camera: entry.camera ?? body.camera,
                                    originalFilename: entry.primary.lastPathComponent,
                                    captureTime: captureTime,
                                    state: (primaryIsRAW || entry.alternateRAW != nil) ? .paired : .jpegOnly,
                                    createdWithReadWrite: readWrite,
                                    rawFilename: primaryIsRAW ? entry.primary.lastPathComponent : entry.alternateRAW?.lastPathComponent,
                                    cameraSerial: body.serial),
                          save: false)
        }
        // One write for the whole block (saving the whole link file per item grew with the library).
        linkStore.flush()
    }

    /// Whether an asset exists; nil when this app cannot read its own assets (add-only access).
    static func assetExists(_ identifier: String) -> Bool? {
        guard PhotoAccess.canReadOwnAssets else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).count > 0
    }
}

/// Times each read of a read-back (for the import log when a block's read-back is slow).
final class TimedPhotosReader: PhotosAssetReading, @unchecked Sendable {
    private let base: PhotosAssetReading
    private let lock = NSLock()
    private var reads: [(what: String, count: Int, found: Int, seconds: Double)] = []

    init(_ base: PhotosAssetReading) { self.base = base }

    var canRead: Bool { base.canRead }

    func read(_ identifiers: [String], listResourcesOf: Set<String>) -> [String: PhotosAssetSnapshot] {
        let start = Date()
        let result = base.read(identifiers, listResourcesOf: listResourcesOf)
        note(listResourcesOf.isEmpty ? "read" : "read+resources(\(listResourcesOf.count))", identifiers.count, result.count, start)
        return result
    }

    func members(ofAlbum albumID: String, among identifiers: [String]) -> Set<String> {
        let start = Date()
        let result = base.members(ofAlbum: albumID, among: identifiers)
        note("album", identifiers.count, result.count, start)
        return result
    }

    private func note(_ what: String, _ count: Int, _ found: Int, _ start: Date) {
        lock.lock()
        reads.append((what, count, found, Date().timeIntervalSince(start)))
        lock.unlock()
    }

    /// "read+resources(18) 20 ids, 20 found 0.31 s; read 2 ids, 2 found 0.01 s; album ..."
    var summary: String {
        lock.lock()
        defer { lock.unlock() }
        return reads.map { "\($0.what) \($0.count) ids, \($0.found) found " + String(format: "%.2f s", $0.seconds) }
            .joined(separator: "; ")
    }
}

/// Logs when Photos has not answered for a long time (10 s, 30 s, then every minute), so a stall
/// shows in the import log with what the app was waiting for. Changes nothing else.
final class PhotosWatch: @unchecked Sendable {
    private let task: Task<Void, Never>

    private init(_ task: Task<Void, Never>) { self.task = task }

    static func start(_ what: String) -> PhotosWatch {
        let started = Date()
        return PhotosWatch(Task.detached(priority: .utility) {
            var marks: [UInt64] = [10, 20]
            while !Task.isCancelled {
                let wait = marks.isEmpty ? 60 : marks.removeFirst()
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
                if Task.isCancelled { return }
                ImportLog.shared.append("Still waiting for Photos after \(Int(Date().timeIntervalSince(started))) s: \(what)")
            }
        })
    }

    func cancel() { task.cancel() }
}
