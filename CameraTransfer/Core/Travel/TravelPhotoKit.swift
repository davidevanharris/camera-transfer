import Foundation
import Photos
import CoreLocation
import ImageIO

// Photos side of Fix Times and Add Locations: reads the library in bounded batches off the main thread,
// never downloads from iCloud (every resource request has network access off; a photo that is not on
// this device is skipped), and writes only Photos metadata (date, location, album membership) after a
// preview. Original image files are never changed.

/// Which photos a run looks at.
enum TravelScope: Equatable, Sendable {
    /// Photos of one import.
    case assets([String])
    /// Photos taken between two dates (by the date Photos holds, widened by a day each side).
    case dates(Date, Date)
    /// One calendar year of the library (the whole-library pass, year by year).
    case year(Int)
}

struct TravelYear: Equatable, Sendable, Identifiable {
    var year: Int
    /// Photos and videos without a location.
    var withoutLocation: Int
    var id: Int { year }
}

/// What the screens need from the library (a synthetic version drives the sample screens and tests).
protocol TravelLibraryProviding: Sendable {
    func timeline(from start: Date, to end: Date, progress: @escaping @Sendable (String) -> Void) async -> TravelTimeline
    func items(_ scope: TravelScope) async -> [TravelItem]
    func years() async -> [TravelYear]
    func suggestion(cameraKey: String) async -> CameraClockSuggestion?
    func apply(_ plan: TravelPlan, scopeTitle: String, sessionID: String?, useAlbum: Bool,
               progress: @escaping @Sendable (Int) -> Void) async throws -> TravelRun
    func undo(_ run: TravelRun) async -> String
    func redo(_ run: TravelRun) async -> String
}

// MARK: - Reading a photo's time metadata (local only)

enum TravelEXIFReader {
    struct Fields: Equatable, Sendable {
        var make: String?
        var offsetText: String?
        var dateTimeOriginal: Date?
    }

    /// Most phone photos keep their metadata near the start of the file: read up to this much…
    static let firstChunk = 512 * 1024
    /// …and never more than this (files larger than it are skipped when the start did not have it).
    static let maximum = 12 * 1024 * 1024

    /// Reads the photo's EXIF from its original resource on this device. Never downloads: network access
    /// is off, so a photo only in iCloud returns nil. Call off the main thread (it waits, at most 4 s).
    static func read(_ asset: PHAsset) -> Fields? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .photo }) ?? resources.first(where: { $0.type == .fullSizePhoto }) else {
            return nil
        }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let state = ReadState()
        let manager = PHAssetResourceManager.default()
        let done = DispatchSemaphore(value: 0)
        let requestID = manager.requestData(for: resource, options: options, dataReceivedHandler: { chunk in
            state.append(chunk)
        }, completionHandler: { error in
            // The whole (small) file arrived without an earlier parse succeeding: one last try.
            if error == nil { state.finish() }
            done.signal()
        })
        state.setOnEnough { manager.cancelDataRequest(requestID) }
        if done.wait(timeout: .now() + 4) == .timedOut {
            manager.cancelDataRequest(requestID)
            _ = done.wait(timeout: .now() + 1)
        }
        // A handler that still runs after this is ignored, and the fields are read under the lock.
        return state.close()
    }

    /// Pure: EXIF fields from a (possibly truncated) image file's bytes.
    static func parse(_ data: Data, final: Bool) -> Fields? {
        let source = CGImageSourceCreateIncremental(nil)
        CGImageSourceUpdateData(source, data as CFData, final)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        guard exif != nil || tiff != nil else { return nil }
        let original = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(CaptureTimeReader.parseEXIF)
        return Fields(make: tiff?[kCGImagePropertyTIFFMake] as? String,
                      offsetText: exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String,
                      dateTimeOriginal: original)
    }

    /// The bytes of one read. Every property is used under the lock: the data handler runs on Photos' queue
    /// while the reader waits, and may still run after the reader timed out.
    final class ReadState: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var nextTry = TravelEXIFReader.firstChunk / 4
        private var finished = false
        private var onEnough: (() -> Void)?
        private var fields: TravelEXIFReader.Fields?

        /// What stops the request once enough was read. Called at once when that already happened.
        func setOnEnough(_ cancel: @escaping () -> Void) {
            lock.lock()
            let already = finished
            if !already { onEnough = cancel }
            lock.unlock()
            if already { cancel() }
        }

        /// Ends the read (later data is ignored) and returns what was found.
        func close() -> TravelEXIFReader.Fields? {
            lock.lock()
            defer { lock.unlock() }
            finished = true
            data = Data()
            onEnough = nil
            return fields
        }

        func finish() {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return }
            finished = true
            fields = TravelEXIFReader.parse(data, final: true)
            data = Data()
        }

        func append(_ chunk: Data) {
            lock.lock()
            guard !finished else { lock.unlock(); return }
            data.append(chunk)
            var stop = false
            if data.count >= nextTry {
                if let parsed = TravelEXIFReader.parse(data, final: false), parsed.dateTimeOriginal != nil || parsed.offsetText != nil {
                    fields = parsed
                    stop = true
                } else if data.count >= TravelEXIFReader.maximum {
                    stop = true
                } else {
                    nextTry = data.count < TravelEXIFReader.firstChunk ? TravelEXIFReader.firstChunk : data.count * 2
                }
            }
            if stop {
                finished = true
                data = Data()
            }
            let cancel = stop ? onEnough : nil
            lock.unlock()
            cancel?()
        }
    }
}

// MARK: - Phone sample cache

/// iPhone photos already looked at (Application Support/TravelTimes/phone-samples.json), so later runs read
/// only new photos. Times and coordinates stay on this device.
final class TravelPhoneCache: @unchecked Sendable {
    struct Contents: Codable {
        var samples: [String: PhoneSample] = [:]
        /// Located photos that are not iPhone photos.
        var rejected: Set<String> = []
    }

    static let shared: TravelPhoneCache = TravelPhoneCache(
        fileURL: TravelChangeStore.shared.directory.appendingPathComponent("phone-samples.json"))

    let fileURL: URL
    private let lock = NSLock()
    private var contents: Contents?

    init(fileURL: URL) { self.fileURL = fileURL }

    func read<T>(_ body: (inout Contents) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        if contents == nil {
            contents = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(Contents.self, from: $0) } ?? Contents()
        }
        return body(&contents!)
    }

    func flush() {
        lock.lock()
        defer { lock.unlock() }
        guard let contents, let data = try? JSONEncoder().encode(contents) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

// MARK: - The owner's own iPhone

/// Whether a located photo stands for where the owner was. PhotoKit says nothing about who took a photo,
/// so this uses the best evidence it gives on this device, without the network:
/// - it is in the owner's own library (not a Shared Album item, not synced from a computer);
/// - it was added to the library within minutes of being taken. The Camera adds a photo as it is taken
///   (and iCloud Photos keeps that date on the owner's other devices); a photo received later by AirDrop
///   or Messages, or saved from a friend, is added when it arrives.
/// A photo a travel companion shares within those minutes, or one in an iCloud Shared Library that its
/// contributor took, cannot be told apart. Before iOS 26 (no added date) only the library check applies.
enum TravelOwnPhone {
    /// Taken-to-added gap allowed for the owner's own photo.
    static let addedWithin: TimeInterval = 15 * 60

    static func isOwn(sourceType: PHAssetSourceType, created: Date, added: Date?) -> Bool {
        guard sourceType.contains(.typeUserLibrary) else { return false }
        guard let added else { return true }
        // A little before is clock rounding; much later is a photo that came from somewhere else.
        return added.timeIntervalSince(created) >= -60 && added.timeIntervalSince(created) <= addedWithin
    }

    static func addedDate(_ asset: PHAsset) -> Date? {
        if #available(iOS 26, *) { return asset.addedDate }
        return nil
    }
}

// MARK: - The library

enum TravelWriteError: LocalizedError {
    case cannotRecordUndo
    var errorDescription: String? {
        "This app could not save what it would change, so it could not be undone. Nothing was changed"
    }
}

struct TravelPhotoLibrary: TravelLibraryProviding {
    static let batchSize = 100

    /// iPhone maker as written in EXIF Make.
    static let phoneMaker = "Apple"

    private enum Kind { case phone, maybePhone, other }

    /// Cheap check without reading the file: Live Photos and HEIC/IMG_ names are iPhone photos; JPEG,
    /// PNG or MOV named IMG_ may be (some cameras use that name too), so they are confirmed by EXIF.
    private static func kind(of asset: PHAsset) -> Kind {
        if asset.mediaSubtypes.contains(.photoScreenshot) { return .other }
        if asset.mediaSubtypes.contains(.photoLive) || asset.mediaSubtypes.contains(.photoDepthEffect) { return .phone }
        guard let resource = PHAssetResource.assetResources(for: asset).first else { return .other }
        let name = resource.originalFilename.uppercased()
        guard name.hasPrefix("IMG_") else { return .other }
        let ext = (name as NSString).pathExtension
        return (ext == "HEIC" || ext == "HEIF") ? .phone : .maybePhone
    }

    /// Whether a photo may be one the iPhone took (the cheap check, without reading its file).
    static func mayBePhonePhoto(_ asset: PHAsset) -> Bool { kind(of: asset) != .other }

    private static func linksByAsset() -> [String: PhotoLink] {
        Dictionary(PhotoLinkStore.shared.allLinks().map { ($0.localIdentifier, $0) }, uniquingKeysWith: { _, last in last })
    }

    private static func fetch(from start: Date, to end: Date, images: Bool) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        if images {
            options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate < %@",
                                            PHAssetMediaType.image.rawValue, start as NSDate, end as NSDate)
        } else {
            options.predicate = NSPredicate(format: "(mediaType == %d OR mediaType == %d) AND creationDate >= %@ AND creationDate < %@",
                                            PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue,
                                            start as NSDate, end as NSDate)
        }
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        return PHAsset.fetchAssets(with: options)
    }

    /// Month-long windows, so no fetch holds the whole library.
    private static func months(from start: Date, to end: Date) -> [(Date, Date)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        var result: [(Date, Date)] = []
        var cursor = start
        while cursor < end {
            let next = min(end, calendar.date(byAdding: .month, value: 1, to: cursor) ?? end)
            result.append((cursor, next))
            cursor = next
        }
        return result
    }

    // MARK: Timeline

    /// Cancelling the caller (leaving the screen) stops the reading between photos.
    func timeline(from start: Date, to end: Date, progress: @escaping @Sendable (String) -> Void) async -> TravelTimeline {
        let task = Task.detached(priority: .utility) {
            Self.buildTimeline(from: start.addingTimeInterval(-86_400), to: end.addingTimeInterval(86_400), progress: progress)
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// Photos that never stand for where the iPhone was: ones this app imported (linked) and ones whose
    /// location an earlier run only estimated (else each run would stretch estimates from estimates).
    static func notTimelineSamples(linked: Set<String>, store: TravelChangeStore) -> Set<String> {
        linked.union(store.approximateLocationIDs())
    }

    /// `notTimelineSamples`, plus photos whose location Match Locations added (also estimated) and that are
    /// not undone. Match Locations and Adjust Capture Time compare with what is left. Pure.
    static func notPhoneSamples(linked: Set<String>, approximate: Set<String>, records: [MetadataChangeRecord]) -> Set<String> {
        let matched = records.filter { $0.kind == .location && $0.undoneAt == nil }.flatMap { $0.locationChanges.map(\.assetID) }
        return linked.union(approximate).union(matched)
    }

    /// The same, from the stores.
    static func notPhoneSamples() -> Set<String> {
        notPhoneSamples(linked: Set(linksByAsset().keys), approximate: TravelChangeStore.shared.approximateLocationIDs(),
                        records: MetadataChangeStore.shared.records())
    }

    private static func buildTimeline(from start: Date, to end: Date, progress: (String) -> Void) -> TravelTimeline {
        let cache = TravelPhoneCache.shared
        let linked = notTimelineSamples(linked: Set(linksByAsset().keys), store: TravelChangeStore.shared)
        var samples: [PhoneSample] = []
        var toConfirm: [(PHAsset, PhoneSample)] = []
        var seen = 0
        for (from, to) in months(from: start, to: end) {
            if Task.isCancelled { break }
            autoreleasepool {
                let result = fetch(from: from, to: to, images: true)
                result.enumerateObjects { asset, _, stop in
                    if Task.isCancelled { stop.pointee = true; return }
                    seen += 1
                    guard let location = asset.location, let date = asset.creationDate,
                          !linked.contains(asset.localIdentifier),
                          // Checked before the cache too: samples cached by earlier versions were not.
                          TravelOwnPhone.isOwn(sourceType: asset.sourceType, created: date, added: TravelOwnPhone.addedDate(asset)) else { return }
                    let id = asset.localIdentifier
                    let known: PhoneSample?? = cache.read { contents in
                        if contents.rejected.contains(id) { return .some(nil) }
                        return contents.samples[id].map { .some($0) }
                    }
                    if let known {
                        if let sample = known { samples.append(sample) }
                        return
                    }
                    let sample = PhoneSample(id: id, instant: date, latitude: location.coordinate.latitude,
                                             longitude: location.coordinate.longitude)
                    switch kind(of: asset) {
                    case .phone: samples.append(sample)
                    case .maybePhone: toConfirm.append((asset, sample))
                    case .other: _ = cache.read { $0.rejected.insert(id) }
                    }
                }
            }
            progress("Reading iPhone photos\u{2026} \(seen.formatted())")
        }
        // Photos that may be from the iPhone: confirmed by their EXIF make (read from this device only).
        for (asset, sample) in toConfirm {
            // Each read can wait seconds: a cancelled preview stops here.
            if Task.isCancelled { break }
            autoreleasepool {
                if let fields = TravelEXIFReader.read(asset), fields.make?.hasPrefix(phoneMaker) == true {
                    var confirmed = sample
                    if let found = TravelZoneSampling.offset(offsetText: fields.offsetText, dateTimeOriginal: fields.dateTimeOriginal,
                                                             instant: sample.instant) {
                        confirmed.offsetSeconds = found.offset
                        confirmed.source = found.source
                    }
                    samples.append(confirmed)
                } else {
                    _ = cache.read { $0.rejected.insert(sample.id) }
                }
            }
        }
        progress("Reading time zones\u{2026}")
        TravelZoneSampling.resolve(&samples) { sample in
            if Task.isCancelled { return nil }
            return autoreleasepool {
                let asset = PHAsset.fetchAssets(withLocalIdentifiers: [sample.id], options: nil).firstObject
                guard let asset, let fields = TravelEXIFReader.read(asset) else { return nil }
                return TravelZoneSampling.offset(offsetText: fields.offsetText, dateTimeOriginal: fields.dateTimeOriginal,
                                                 instant: sample.instant)
            }
        }
        cache.read { contents in for sample in samples { contents.samples[sample.id] = sample } }
        cache.flush()
        return TravelTimeline(samples: samples)
    }

    // MARK: Items

    func items(_ scope: TravelScope) async -> [TravelItem] {
        await Task.detached(priority: .utility) { Self.collectItems(scope) }.value
    }

    private static func collectItems(_ scope: TravelScope) -> [TravelItem] {
        let links = linksByAsset()
        var items: [TravelItem] = []
        func add(_ asset: PHAsset) {
            let id = asset.localIdentifier
            if let link = links[id] {
                let clock = link.captureTime.flatMap { $0.isApproximate ? nil : $0.date }
                items.append(TravelItem(id: id, cameraKey: link.camera?.rawValue, cameraClock: clock, isPhone: false,
                                        currentDate: asset.creationDate, hasLocation: asset.location != nil,
                                        isVideo: asset.mediaType == .video))
                return
            }
            // Not from the app's cameras: only a missing location can be added.
            guard asset.location == nil, !asset.mediaSubtypes.contains(.photoScreenshot) else { return }
            items.append(TravelItem(id: id, isPhone: kind(of: asset) == .phone, currentDate: asset.creationDate,
                                    hasLocation: false, isVideo: asset.mediaType == .video))
        }
        switch scope {
        case .assets(let ids):
            for chunk in stride(from: 0, to: ids.count, by: 500).map({ Array(ids[$0..<min(ids.count, $0 + 500)]) }) {
                autoreleasepool {
                    PHAsset.fetchAssets(withLocalIdentifiers: chunk, options: nil).enumerateObjects { asset, _, _ in add(asset) }
                }
            }
        case .dates(let start, let end):
            for (from, to) in months(from: start, to: end) {
                autoreleasepool { fetch(from: from, to: to, images: false).enumerateObjects { asset, _, _ in add(asset) } }
            }
        case .year(let year):
            let (start, end) = yearRange(year)
            for (from, to) in months(from: start, to: end) {
                autoreleasepool { fetch(from: from, to: to, images: false).enumerateObjects { asset, _, _ in add(asset) } }
            }
        }
        return items
    }

    static func yearRange(_ year: Int) -> (Date, Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? Date()
        let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) ?? Date()
        return (start, end)
    }

    func years() async -> [TravelYear] {
        await Task.detached(priority: .utility) {
            var counts: [Int: Int] = [:]
            let calendar = Calendar.current
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                            PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
            let result = PHAsset.fetchAssets(with: options)
            let total = result.count
            var index = 0
            while index < total {
                autoreleasepool {
                    let end = min(total, index + 2000)
                    result.enumerateObjects(at: IndexSet(integersIn: index..<end), options: []) { asset, _, _ in
                        guard let date = asset.creationDate else { return }
                        let year = calendar.component(.year, from: date)
                        let missing = asset.location == nil && !asset.mediaSubtypes.contains(.photoScreenshot)
                        counts[year, default: 0] += missing ? 1 : 0
                    }
                    index = end
                }
            }
            return counts.map { TravelYear(year: $0.key, withoutLocation: $0.value) }.sorted { $0.year > $1.year }
        }.value
    }

    func suggestion(cameraKey: String) async -> CameraClockSuggestion? {
        let clocks = PhotoLinkStore.shared.allLinks()
            .filter { $0.camera?.rawValue == cameraKey }
            .compactMap { $0.captureTime.flatMap { $0.isApproximate ? nil : $0.date } }
            .sorted().suffix(300)
        guard let first = clocks.first, let last = clocks.last else { return nil }
        let timeline = await timeline(from: first.addingTimeInterval(-2 * 86_400), to: last.addingTimeInterval(2 * 86_400),
                                      progress: { _ in })
        return CameraClockSuggester.suggest(cameraClocks: Array(clocks), phoneInstants: timeline.samples.map(\.instant))
    }

    // MARK: Writing

    private final class Box: @unchecked Sendable { var identifier: String? }

    private static func approximateAlbum(create: Bool) async throws -> PHAssetCollection? {
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var found: PHAssetCollection?
        albums.enumerateObjects { album, _, stop in
            if album.localizedTitle == TravelSettings.albumTitle { found = album; stop.pointee = true }
        }
        if let found { return found }
        guard create else { return nil }
        let box = Box()
        try await PHPhotoLibrary.shared().performChanges {
            box.identifier = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: TravelSettings.albumTitle)
                .placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let id = box.identifier else { return nil }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private static func album(if wanted: Bool, create: Bool) async -> PHAssetCollection? {
        guard wanted else { return nil }
        return try? await approximateAlbum(create: create)
    }

    private static func members(of album: PHAssetCollection?) -> Set<String> {
        guard let album else { return [] }
        var ids = Set<String>()
        PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { asset, _, _ in ids.insert(asset.localIdentifier) }
        return ids
    }

    static func clLocation(_ location: TravelApproxLocation, at instant: Date?) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude), altitude: 0,
                   horizontalAccuracy: location.radiusMetres, verticalAccuracy: -1, timestamp: instant ?? Date())
    }

    func apply(_ plan: TravelPlan, scopeTitle: String, sessionID: String?, useAlbum: Bool,
               progress: @escaping @Sendable (Int) -> Void) async throws -> TravelRun {
        let wantsAlbum = useAlbum && plan.locationsAdded > 0
        let album = await Self.album(if: wantsAlbum, create: true)
        let already = Self.members(of: album)
        let records = plan.changes.map { change in
            TravelItemRecord(assetID: change.id, previousDate: change.newDate == nil ? nil : change.previousDate,
                             appliedDate: change.newDate, latitude: change.location?.latitude, longitude: change.location?.longitude,
                             radiusMetres: change.location?.radiusMetres,
                             addedToAlbum: album != nil && change.location != nil && !already.contains(change.id))
        }
        var run = TravelRun(scopeTitle: scopeTitle, sessionID: sessionID, items: records)
        // Recorded first: if the app stops mid-way, what was written can still be undone. No record, no change.
        guard TravelChangeStore.shared.save(run) else { throw TravelWriteError.cannotRecordUndo }
        let byID = Dictionary(plan.changes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let albumIDs = Set(records.filter(\.addedToAlbum).map(\.assetID))
        func write(_ assets: [PHAsset]) async throws {
            let addToAlbum = assets.filter { albumIDs.contains($0.localIdentifier) }
            try await PHPhotoLibrary.shared().performChanges {
                for asset in assets {
                    guard let change = byID[asset.localIdentifier] else { continue }
                    let request = PHAssetChangeRequest(for: asset)
                    if let date = change.newDate { request.creationDate = date }
                    // Never over a location the photo already has.
                    if let location = change.location, asset.location == nil {
                        request.location = Self.clLocation(location, at: change.newDate ?? change.previousDate)
                    }
                }
                if let album, !addToAlbum.isEmpty {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets(addToAlbum as NSArray)
                }
            }
        }
        var done = 0
        var written = Set<String>()
        var firstError: Error?
        for start in stride(from: 0, to: plan.changes.count, by: Self.batchSize) {
            let ids = plan.changes[start..<min(plan.changes.count, start + Self.batchSize)].map(\.id)
            // A photo gone since, or one Photos does not let this app change, is left out (it would fail the batch).
            let assets = ImportPhotosMetadata.assets(ids).filter { $0.canPerform(.properties) }
            do {
                try await write(assets)
                written.formUnion(assets.map(\.localIdentifier))
            } catch {
                // One photo Photos refused fails its whole batch: the rest are written one at a time.
                for asset in assets {
                    do {
                        try await write([asset])
                        written.insert(asset.localIdentifier)
                    } catch {
                        if firstError == nil { firstError = error }
                    }
                }
            }
            done += ids.count
            progress(done)
        }
        // The run keeps only what was written, so Undo, later previews and the approximate locations agree
        // with Photos.
        let notWritten = records.count - records.filter { written.contains($0.assetID) }.count
        if notWritten > 0 {
            run.items = run.items.filter { written.contains($0.assetID) }
            if run.items.isEmpty { run.state = .undone }
            TravelChangeStore.shared.save(run)
            ImportLog.shared.append("Photos did not accept the change for \(notWritten) photos (gone, or not changeable)")
            if written.isEmpty, let firstError { throw firstError }
        }
        // Does Photos keep the radius as the location's accuracy? Checked on one photo, recorded honestly.
        if let sample = plan.changes.first(where: { $0.location != nil }), let location = sample.location,
           let asset = ImportPhotosMetadata.assets([sample.id]).first, let kept = asset.location {
            run.accuracyKept = abs(kept.horizontalAccuracy - location.radiusMetres) < 1
        }
        TravelChangeStore.shared.save(run)
        Self.recordForHistory(run, plan: plan)
        ImportLog.shared.append("Fixed times of \(run.dateCount) photos and added approximate locations to \(run.locationCount) (Photos metadata)")
        return run
    }

    /// Changes to one import's photos also show in that import's History entry (with its own Undo).
    private static func recordForHistory(_ run: TravelRun, plan: TravelPlan) {
        guard let sessionID = run.sessionID, !SampleMode.isActive else { return }
        for record in historyRecords(run, plan: plan, sessionID: sessionID) {
            MetadataChangeStore.shared.record(record)
        }
    }

    /// The History records of a run: its capture times (titled by the shift only when every photo moved by
    /// it) and its locations. Pure.
    static func historyRecords(_ run: TravelRun, plan: TravelPlan, sessionID: String) -> [MetadataChangeRecord] {
        var records: [MetadataChangeRecord] = []
        let dates = run.items.compactMap { item -> MetadataChangeRecord.DateChange? in
            guard let previous = item.previousDate, let applied = item.appliedDate else { return nil }
            return MetadataChangeRecord.DateChange(assetID: item.assetID, previous: previous, applied: applied)
        }
        if !dates.isEmpty {
            let minutes = plan.mainShift.flatMap { $0.count == dates.count ? Int($0.seconds / 60) : nil }
            records.append(MetadataChangeRecord(sessionID: sessionID, kind: .captureTime, shiftMinutes: minutes, dateChanges: dates))
        }
        let locations = run.items.compactMap { item -> MetadataChangeRecord.LocationChange? in
            guard let lat = item.latitude, let lon = item.longitude else { return nil }
            return MetadataChangeRecord.LocationChange(assetID: item.assetID, latitude: lat, longitude: lon)
        }
        if !locations.isEmpty {
            records.append(MetadataChangeRecord(sessionID: sessionID, kind: .location, locationChanges: locations))
        }
        for index in records.indices { records[index].travelRunID = run.id }
        return records
    }

    func undo(_ run: TravelRun) async -> String { await Self.revert(run, undo: true) }
    func redo(_ run: TravelRun) async -> String { await Self.revert(run, undo: false) }

    private static func revert(_ run: TravelRun, undo: Bool) async -> String {
        let ids = run.items.map(\.assetID)
        var current: [String: MetadataAssetState] = [:]
        for start in stride(from: 0, to: ids.count, by: 500) {
            current.merge(ImportPhotosMetadata.states(Array(ids[start..<min(ids.count, start + 500)])), uniquingKeysWith: { a, _ in a })
        }
        let plan = undo ? TravelUndoPlanner.undoPlan(run, current: current) : TravelUndoPlanner.redoPlan(run, current: current)
        let album = await Self.album(if: !plan.albumAssets.isEmpty, create: !undo)
        let albumSet = Set(plan.albumAssets)
        let touched = Array(Set(plan.setDates.keys).union(plan.setLocations.keys).union(albumSet))
        var restored = 0
        var failed = 0
        for start in stride(from: 0, to: touched.count, by: batchSize) {
            let assets = ImportPhotosMetadata.assets(Array(touched[start..<min(touched.count, start + batchSize)]))
            let albumAssets = assets.filter { albumSet.contains($0.localIdentifier) }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for asset in assets {
                        let id = asset.localIdentifier
                        guard plan.setDates[id] != nil || plan.setLocations[id] != nil else { continue }
                        let request = PHAssetChangeRequest(for: asset)
                        if let date = plan.setDates[id] { request.creationDate = date }
                        if let location = plan.setLocations[id] {
                            request.location = location.map { clLocation($0, at: plan.setDates[id] ?? asset.creationDate) }
                        }
                    }
                    if let album, !albumAssets.isEmpty, let change = PHAssetCollectionChangeRequest(for: album) {
                        if undo { change.removeAssets(albumAssets as NSArray) } else { change.addAssets(albumAssets as NSArray) }
                    }
                }
                restored += assets.filter { plan.setDates[$0.localIdentifier] != nil || plan.setLocations[$0.localIdentifier] != nil }.count
            } catch {
                failed += assets.filter { plan.setDates[$0.localIdentifier] != nil || plan.setLocations[$0.localIdentifier] != nil }.count
                ImportLog.shared.append("Photos did not accept part of the \(undo ? "undo" : "redo"): \(error.localizedDescription)")
            }
        }
        let state = TravelUndoPlanner.finalState(undo: undo, failed: failed, previous: run.state)
        if state != run.state { TravelChangeStore.shared.setState(run.id, state) }
        ImportLog.shared.append("\(undo ? "Undid" : "Redid") a time and location change on \(restored) photos (\(failed) not accepted)")
        return TravelUndoPlanner.outcome(undo: undo, restored: restored, failed: failed, plan: plan)
    }
}
