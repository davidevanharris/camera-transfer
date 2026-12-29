import Foundation
import Photos
import UIKit
import Vision
import ImageIO
import UniformTypeIdentifiers

// The PhotoKit side of Library Tools. Everything runs on a background thread in small chunks that check
// for Cancel, slow down in Low Power Mode or when the device is warm, and pause when it is hot. Nothing
// here uses the network: Photos is never asked to download from iCloud (items only in iCloud are skipped
// and counted).

enum LTError: LocalizedError {
    case noAccess
    case albumUnavailable

    var errorDescription: String? {
        switch self {
        case .noAccess:
            return "Library Tools need \u{201C}Full access to Photos\u{201D}."
        case .albumUnavailable:
            return "The album could not be found or created."
        }
    }
}

// MARK: - Run control (cancel, progress, pacing)

/// Shared between a running tool and its screen. Thread-safe.
final class LTRunControl: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var estimator = LTETAEstimator()
    private var lastReport = Date.distantPast
    private let report: @Sendable (LTProgress) -> Void
    /// Device state (injectable for tests).
    var thermal: () -> LTPacer.Thermal = LTRunControl.deviceThermal
    var lowPower: () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled }

    init(report: @escaping @Sendable (LTProgress) -> Void) {
        self.report = report
    }

    static func deviceThermal() -> LTPacer.Thermal {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .fair
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func check() throws {
        if isCancelled { throw CancellationError() }
    }

    private var purpose: String?

    /// A new step: the time-remaining estimate starts over. `purpose` is shown under the count.
    func begin(_ title: String, purpose: String? = nil, total: Int) {
        lock.lock()
        estimator.reset()
        lastReport = .distantPast
        self.purpose = purpose
        lock.unlock()
        progress(title, done: 0, total: total, force: true)
    }

    private var currentPurpose: String? {
        lock.lock()
        defer { lock.unlock() }
        return purpose
    }

    /// Reports progress (at most four times a second unless `force`).
    func progress(_ title: String, done: Int, total: Int, force: Bool = false) {
        let now = Date()
        lock.lock()
        let seconds = estimator.update(done: done, total: total, now: now)
        let due = force || now.timeIntervalSince(lastReport) >= 0.25 || done >= total
        if due { lastReport = now }
        lock.unlock()
        guard due else { return }
        var detail = LTETAEstimator.text(seconds)
        if let note = LTPacer.note(thermal: thermal(), lowPower: lowPower()) {
            detail = detail.map { "\($0) \u{00B7} \(note)" } ?? note
        }
        report(LTProgress(title: title, done: done, total: total, purpose: currentPurpose, detail: detail))
    }

    /// Between chunks: waits while the device is hot, pauses briefly when it is warm or in Low Power Mode,
    /// and returns how many items the next chunk may hold. Throws when cancelled.
    func pace(base: Int, title: String, done: Int, total: Int) throws -> Int {
        while true {
            try check()
            let heat = thermal()
            let saving = lowPower()
            switch LTPacer.decide(thermal: heat, lowPower: saving) {
            case .wait(let reason):
                report(LTProgress(title: title, done: done, total: total, purpose: currentPurpose, detail: reason))
                try sleep(3)
            case .proceed(let pause):
                if pause > 0 { try sleep(pause) }
                return LTPacer.chunkSize(base: base, thermal: heat, lowPower: saving)
            }
        }
    }

    private func sleep(_ seconds: TimeInterval) throws {
        var left = seconds
        while left > 0 {
            try check()
            let step = min(0.25, left)
            Thread.sleep(forTimeInterval: step)
            left -= step
        }
    }
}

// MARK: - Records

enum LTPhotoKit {
    /// The user's own library and synced items; shared-album items are recorded (and marked shared) so
    /// they are never suggested. Hidden items are left out: Photos keeps them behind Face ID, and these
    /// tools would otherwise show them and file them into albums.
    static func fetchOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        options.wantsIncrementalChangeDetails = false
        return options
    }

    static func isRAW(_ resource: PHAssetResource) -> Bool {
        if let type = UTType(resource.uniformTypeIdentifier), type.conforms(to: .rawImage) { return true }
        return LTFileNames.isRAW(resource.originalFilename)
    }

    /// File size of a resource when Photos reports it (0 otherwise).
    static func size(_ resource: PHAssetResource) -> Int64 {
        guard resource.responds(to: NSSelectorFromString("fileSize")) else { return 0 }
        return (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
    }

    static func record(for asset: PHAsset) -> LTAsset {
        let resources = PHAssetResource.assetResources(for: asset)
        var name: String?
        var rawName: String?
        var mainIsRAW = false
        var hasNonRAWPhoto = false
        var bytes: Int64 = 0
        for resource in resources {
            bytes += size(resource)
            let filename = resource.originalFilename.uppercased()
            switch resource.type {
            case .photo:
                if name == nil { name = filename }
                if isRAW(resource) {
                    mainIsRAW = true
                    if rawName == nil { rawName = filename }
                } else {
                    hasNonRAWPhoto = true
                }
            case .alternatePhoto:
                if isRAW(resource) {
                    if rawName == nil { rawName = filename }
                } else {
                    hasNonRAWPhoto = true
                }
            case .video:
                if name == nil { name = filename }
            default:
                break
            }
        }
        let kind: LTAsset.Kind
        switch asset.mediaType {
        case .image: kind = .photo
        case .video: kind = .video
        default: kind = .other
        }
        return LTAsset(id: asset.localIdentifier, kind: kind,
                       created: asset.creationDate.map { Int64($0.timeIntervalSince1970.rounded(.down)) },
                       width: asset.pixelWidth, height: asset.pixelHeight,
                       duration: kind == .video ? asset.duration : 0,
                       favorite: asset.isFavorite, hidden: asset.isHidden, edited: asset.hasAdjustments,
                       shared: asset.sourceType.contains(.typeCloudShared),
                       hasLocation: asset.location != nil,
                       name: name, rawName: rawName, mainIsRAW: mainIsRAW && !hasNonRAWPhoto, bytes: bytes)
    }

    static func archive(_ token: PHPersistentChangeToken) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }

    static func unarchive(_ data: Data) -> PHPersistentChangeToken? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: PHPersistentChangeToken.self, from: data)
    }

    /// Fetches assets by identifier in one call, in the given order where found.
    static func assets(_ identifiers: [String]) -> [PHAsset] {
        guard !identifiers.isEmpty else { return [] }
        var found: [PHAsset] = []
        PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: fetchOptions()).enumerateObjects { asset, _, _ in
            found.append(asset)
        }
        return found
    }

    static func orientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    /// A small image of the asset that is already on the device (never downloaded), or nil.
    static func localImage(_ asset: PHAsset, side: CGFloat) -> (image: CGImage, orientation: CGImagePropertyOrientation)? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.version = .current
        final class Box: @unchecked Sendable {
            var image: CGImage?
            var orientation: CGImagePropertyOrientation = .up
        }
        let box = Box()
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                              contentMode: .aspectFit, options: options) { image, _ in
            if let image, let cgImage = image.cgImage {
                box.image = cgImage
                box.orientation = LTPhotoKit.orientation(image.imageOrientation)
            }
        }
        guard let image = box.image else { return nil }
        return (image: image, orientation: box.orientation)
    }
}

// MARK: - Index updates

enum LTIndexer {
    static let readTitle = "Reading"
    static let updateTitle = "Updating"

    /// Brings the index up to date: incremental when the saved change token still works, else a full pass
    /// in month order that resumes where an interrupted pass stopped. Runs on the calling (background)
    /// thread.
    @discardableResult
    static func update(store: LTIndexStore = .shared, control: LTRunControl) throws -> LTIndexStore.Manifest {
        guard PhotoAccess.hasFullLibrary() else { throw LTError.noAccess }
        var manifest = store.manifest()
        if manifest.complete, let data = manifest.token, let token = LTPhotoKit.unarchive(data) {
            do {
                return try incremental(since: token, store: store, manifest: manifest, control: control)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Photos no longer accepts the saved token (it expired): the records are made again, and
                // prints and subjects of unchanged pictures are kept (they took hours on a large library).
                ImportLog.shared.append("Library tools: rebuilding the index (\(error.localizedDescription))")
                store.rebuildKeepingAnalysis()
                manifest = LTIndexStore.Manifest()
            }
        }
        return try fullPass(store: store, manifest: manifest, control: control)
    }

    private static func fullPass(store: LTIndexStore, manifest start: LTIndexStore.Manifest,
                                 control: LTRunControl) throws -> LTIndexStore.Manifest {
        var manifest = start
        let library = PHPhotoLibrary.shared()
        if manifest.token == nil {
            manifest.token = LTPhotoKit.archive(library.currentChangeToken)
            store.saveManifest(manifest)
        }
        let total = PHAsset.fetchAssets(with: LTPhotoKit.fetchOptions()).count
        var done = manifest.total
        control.begin(readTitle, purpose: "your library", total: total)

        var writer = LTMonthWriter(store: store, manifest: manifest)
        let options = LTPhotoKit.fetchOptions()
        if let from = writer.resumeFrom {
            options.predicate = NSPredicate(format: "creationDate >= %@", Date(timeIntervalSince1970: TimeInterval(from)) as NSDate)
        }
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let dated = PHAsset.fetchAssets(with: options)
        var index = 0
        while index < dated.count {
            let size = try control.pace(base: 200, title: readTitle, done: done, total: total)
            let end = min(index + size, dated.count)
            var chunk: [LTAsset] = []
            chunk.reserveCapacity(end - index)
            autoreleasepool {
                for position in index..<end { chunk.append(LTPhotoKit.record(for: dated.object(at: position))) }
            }
            // Months complete as the next one starts; inside a month a checkpoint is saved every 500
            // items or 5 seconds, so an interrupted pass resumes from the cursor.
            for record in chunk { writer.add(record) }
            done += end - index
            index = end
            control.progress(readTitle, done: min(done, total), total: total)
        }
        writer.finish()
        manifest = writer.manifest
        // Items without a date (no date predicate is used: PhotoKit's support for nil tests is not
        // documented): one quick sweep over the creation dates only.
        var undated: [PHAsset] = []
        PHAsset.fetchAssets(with: LTPhotoKit.fetchOptions()).enumerateObjects { asset, _, _ in
            if asset.creationDate == nil { undated.append(asset) }
        }
        var undatedRecords: [LTAsset] = []
        autoreleasepool {
            for asset in undated { undatedRecords.append(LTPhotoKit.record(for: asset)) }
        }
        store.saveAssets(undatedRecords, month: LTShardKey.undated)
        manifest.counts[LTShardKey.undated] = undatedRecords.isEmpty ? nil : undatedRecords.count
        manifest.undatedDone = true
        manifest.complete = true
        manifest.lastMonthDone = nil
        manifest.cursor = nil
        manifest.updated = Date()
        store.saveManifest(manifest)
        store.finishRebuild(months: manifest.months)
        // Catch up with changes made while the pass ran.
        if let data = manifest.token, let token = LTPhotoKit.unarchive(data) {
            return try incremental(since: token, store: store, manifest: manifest, control: control)
        }
        return manifest
    }

    /// The photos whose prints and subject must go after an update, and the months that hold them. A changed
    /// picture (edited, resized, re-dated) needs new ones. A touched photo with no old record to compare with
    /// is dropped too: the app may have ended after an earlier run of these same changes removed the record
    /// (a new photo has nothing to drop).
    static func staleAnalysis(touched: Set<String>, fresh: [LTAsset], old: [String: LTAsset]) -> (Set<String>, [String]) {
        var stale = touched.subtracting(Set(fresh.map(\.id)))
        var months = Set(old.values.map { LTShardKey.key(for: $0.created) })
        for record in fresh {
            if let previous = old[record.id] {
                if !previous.samePicture(as: record) { stale.insert(record.id) }
            } else {
                stale.insert(record.id)
                months.insert(LTShardKey.key(for: record.created))
            }
        }
        return (stale, months.sorted())
    }

    private static func incremental(since token: PHPersistentChangeToken, store: LTIndexStore,
                                    manifest start: LTIndexStore.Manifest, control: LTRunControl) throws -> LTIndexStore.Manifest {
        var manifest = start
        let library = PHPhotoLibrary.shared()
        let newToken = library.currentChangeToken
        let changes = try library.fetchPersistentChanges(since: token)
        var deleted: Set<String> = []
        var touched: Set<String> = []
        for change in changes {
            try control.check()
            let details = try change.changeDetails(for: .asset)
            deleted.formUnion(details.deletedLocalIdentifiers)
            touched.formUnion(details.insertedLocalIdentifiers)
            touched.formUnion(details.updatedLocalIdentifiers)
        }
        touched.subtract(deleted)
        if !deleted.isEmpty || !touched.isEmpty {
            control.begin(updateTitle, purpose: "what changed in your library", total: touched.count)
            // Everything is read before the index changes: a Stop while reading leaves it as it was, so the
            // next update still compares with the old records (removed first, a changed picture was missed).
            let ids = Array(touched)
            var fresh: [LTAsset] = []
            var index = 0
            while index < ids.count {
                let size = try control.pace(base: 300, title: updateTitle, done: index, total: ids.count)
                let chunk = Array(ids[index..<min(index + size, ids.count)])
                autoreleasepool {
                    for asset in LTPhotoKit.assets(chunk) { fresh.append(LTPhotoKit.record(for: asset)) }
                }
                index += chunk.count
                control.progress(updateTitle, done: index, total: ids.count)
            }
            try control.check()
            let old = store.remove(deleted.union(touched), dropAnalysisOf: deleted, manifest: &manifest)
            let (stale, months) = staleAnalysis(touched: touched, fresh: fresh, old: old)
            store.dropAnalysis(of: stale, in: months)
            store.insert(fresh, manifest: &manifest)
        }
        manifest.token = LTPhotoKit.archive(newToken)
        manifest.updated = Date()
        store.saveManifest(manifest)
        return manifest
    }
}

// MARK: - Bounded parallel work (pure helpers)

/// What one photo's analysis produced.
enum LTAnalysisOutcome: Sendable {
    case print(Data)
    case subject(LTSubjectResult)
}

/// Results written by several workers, each into its own slot.
final class LTSlots<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value?]

    init(count: Int) { values = Array(repeating: nil, count: count) }

    func set(_ position: Int, _ value: Value) {
        lock.lock()
        values[position] = value
        lock.unlock()
    }

    func value(_ position: Int) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return values[position]
    }
}

final class LTCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    /// 0, 1, 2 ... one number per call, whichever thread asks.
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        defer { value += 1 }
        return value
    }
}

enum LTParallel {
    /// Photos analysed at the same time: 2 to 3 when the device is cool, 2 when it is warm or in Low Power
    /// Mode, 1 when it is hot; never more than the photos at hand or the cores available.
    static func workers(items: Int, thermal: LTPacer.Thermal, lowPower: Bool,
                        cores: Int = ProcessInfo.processInfo.activeProcessorCount) -> Int {
        let wanted: Int
        switch thermal {
        case .serious, .critical: wanted = 1
        case .fair: wanted = 2
        case .nominal: wanted = lowPower ? 2 : 3
        }
        return max(1, min(wanted, items, max(1, cores)))
    }

    /// Runs `body` for every position in 0..<count on up to `width` threads and returns when all are done.
    /// Each position runs exactly once; once `isCancelled` is true no new position is started.
    static func forEach(count: Int, width: Int, isCancelled: () -> Bool, _ body: (Int) -> Void) {
        guard count > 0 else { return }
        let width = max(1, min(width, count))
        if width == 1 {
            for position in 0..<count {
                if isCancelled() { return }
                body(position)
            }
            return
        }
        let counter = LTCounter()
        DispatchQueue.concurrentPerform(iterations: width) { _ in
            while true {
                let position = counter.next()
                if position >= count || isCancelled() { return }
                body(position)
            }
        }
    }
}

// MARK: - On-device analysis (feature prints, subjects)

enum LTAnalysisKind: Sendable {
    case prints
    case subjects

    var title: String {
        switch self {
        case .prints: return "Checking"
        case .subjects: return "Looking at"
        }
    }

    var purpose: String {
        switch self {
        case .prints: return "for similar photos"
        case .subjects: return "photos for subjects"
        }
    }
}

enum LTAnalyzer {
    /// Image size for Vision (long edge, pixels).
    static let side: CGFloat = 384

    /// Months of the index the scope touches, with the photos in scope still lacking a result.
    static func pending(_ kind: LTAnalysisKind, scope: LTScope, store: LTIndexStore) -> [(month: String, ids: [String])] {
        var result: [(month: String, ids: [String])] = []
        for month in store.manifest().months {
            if month == LTShardKey.undated {
                // Look-alikes need a time; subjects take undated photos only for the whole library.
                guard kind == .subjects, scope.range == nil else { continue }
            } else if !LTShardKey.overlaps(month, range: scope.range) {
                continue
            }
            let photos = store.assets(month).filter { $0.kind == .photo && !$0.hidden && (month == LTShardKey.undated || scope.contains($0.created)) }
            guard !photos.isEmpty else { continue }
            let done: Set<String>
            switch kind {
            case .prints: done = Set(store.prints(month).keys)
            case .subjects: done = Set(store.subjects(month).filter { $0.value.version == LTSubjectResult.currentVersion }.keys)
            }
            let ids = photos.map(\.id).filter { !done.contains($0) }
            if !ids.isEmpty { result.append((month, ids)) }
        }
        return result
    }

    /// Analyses every photo in scope that has no result yet. Saves often, so Cancel (or the app being
    /// closed) loses at most a few photos of work; the next run continues from there.
    static func run(_ kind: LTAnalysisKind, scope: LTScope, store: LTIndexStore = .shared, control: LTRunControl) throws {
        let work = pending(kind, scope: scope, store: store)
        let total = work.reduce(0) { $0 + $1.ids.count }
        guard total > 0 else { return }
        control.begin(kind.title, purpose: kind.purpose, total: total)
        let config = CullConfig()
        var done = 0
        for (month, ids) in work {
            var prints = kind == .prints ? store.prints(month) : [:]
            var subjects = kind == .subjects ? store.subjects(month) : [:]
            var unsaved = 0
            func save() {
                switch kind {
                case .prints: store.savePrints(prints, month: month)
                case .subjects: store.saveSubjects(subjects, month: month)
                }
                unsaved = 0
            }
            var index = 0
            while index < ids.count {
                let size: Int
                do {
                    size = try control.pace(base: 48, title: kind.title, done: done, total: total)
                } catch {
                    if unsaved > 0 { save() }
                    throw error
                }
                let chunk = Array(ids[index..<min(index + size, ids.count)])
                // One fetch per chunk (not one per photo), then a few photos at a time.
                let assets = LTPhotoKit.assets(chunk)
                let found = Set(assets.map(\.localIdentifier))
                let slots = LTSlots<LTAnalysisOutcome>(count: assets.count)
                let workers = LTParallel.workers(items: assets.count, thermal: control.thermal(), lowPower: control.lowPower())
                LTParallel.forEach(count: assets.count, width: workers, isCancelled: { control.isCancelled }) { position in
                    autoreleasepool {
                        let image = LTPhotoKit.localImage(assets[position], side: side)
                        switch kind {
                        case .prints:
                            slots.set(position, .print(image.flatMap { featurePrint($0.image, orientation: $0.orientation) } ?? Data()))
                        case .subjects:
                            slots.set(position, .subject(image.map { subject($0.image, orientation: $0.orientation, config: config) }
                                                         ?? .unavailable))
                        }
                    }
                }
                // Cancelled part-way: what finished is kept and saved; the rest is done by the next run.
                var finished = 0
                for (position, asset) in assets.enumerated() {
                    guard let outcome = slots.value(position) else { continue }
                    finished += 1
                    switch outcome {
                    case .print(let data): prints[asset.localIdentifier] = data
                    case .subject(let result): subjects[asset.localIdentifier] = result
                    }
                }
                if control.isCancelled && finished < assets.count {
                    if unsaved + finished > 0 { save() }
                    throw CancellationError()
                }
                // Gone from Photos since the index was read: skipped (the next index update removes them).
                for id in chunk where !found.contains(id) {
                    switch kind {
                    case .prints: prints[id] = Data()
                    case .subjects: subjects[id] = .unavailable
                    }
                }
                index += chunk.count
                done += chunk.count
                unsaved += chunk.count
                if unsaved >= 64 { save() }
                control.progress(kind.title, done: done, total: total)
            }
            if unsaved > 0 { save() }
        }
    }

    static func featurePrint(_ image: CGImage, orientation: CGImagePropertyOrientation) -> Data? {
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        let request = VNGenerateImageFeaturePrintRequest()
        guard (try? handler.performBackgroundSafe([request])) != nil, let observation = request.results?.first else { return nil }
        return VisionFrameAnalyzer.quantizedPrint(observation)
    }

    /// Faces, bodies, the cat / dog recogniser and the image classifier, decided by the culling code's
    /// `SubjectKindClassifier`, then sorted into an album.
    static func subject(_ image: CGImage, orientation: CGImagePropertyOrientation, config: CullConfig) -> LTSubjectResult {
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        let faces = VNDetectFaceRectanglesRequest()
        let faceObservations: [VNFaceObservation] = (try? handler.performBackgroundSafe([faces])) != nil ? (faces.results ?? []) : []
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        var bodies: [CullBody] = []
        if (try? handler.performBackgroundSafe([humans])) != nil, let found = humans.results {
            bodies = found.prefix(12).map { observation in
                let b = observation.boundingBox
                return CullBody(box: NormRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height)),
                                confidence: Double(observation.confidence))
            }
        }
        let pose = VisionFrameAnalyzer.animalPose(handler)
        let evidence = VisionFrameAnalyzer.subjectKind(handler: handler, faces: faceObservations, bodies: bodies, pose: pose, config: config)
        if evidence.source == .none && evidence.labels.isEmpty {
            // Vision did not run (for example in the Simulator): treat as unreadable so it is retried.
            return .unavailable
        }
        return LTSubjectClassifier.decide(evidence)
    }
}

// MARK: - Camera of a split pair

enum LTCameraReader {
    /// Reads only the start of the item's main file (where the camera model is stored), from the device
    /// only, and returns the camera model, or nil when it cannot be read.
    static func cameraModel(of asset: PHAsset, limit: Int = 512 * 1024, timeout: TimeInterval = 8) -> String? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .photo }) ?? resources.first else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var data = Data()
            var requestID: PHAssetResourceDataRequestID?
            var wantsCancel = false
        }
        let box = Box()
        let manager = PHAssetResourceManager.default()
        let done = DispatchSemaphore(value: 0)
        let id = manager.requestData(for: resource, options: options, dataReceivedHandler: { chunk in
            box.lock.lock()
            // Never more than `limit` bytes: chunks Photos still delivers after the cancel are dropped.
            guard !box.wantsCancel else { box.lock.unlock(); return }
            let room = limit - box.data.count
            box.data.append(chunk.prefix(max(0, room)))
            let full = box.data.count >= limit
            let requestID = box.requestID
            if full { box.wantsCancel = true }
            box.lock.unlock()
            if full, let requestID { manager.cancelDataRequest(requestID) }
        }, completionHandler: { _ in
            done.signal()
        })
        box.lock.lock()
        box.requestID = id
        let cancelNow = box.wantsCancel
        box.lock.unlock()
        if cancelNow { manager.cancelDataRequest(id) }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            manager.cancelDataRequest(id)
            return nil
        }
        box.lock.lock()
        let data = box.data
        box.lock.unlock()
        return model(in: data)
    }

    static func model(in data: Data) -> String? {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let indexed = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let container = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        for properties in [indexed, container].compactMap({ $0 }) {
            if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
               let model = tiff[kCGImagePropertyTIFFModel] as? String, !model.isEmpty {
                return model
            }
        }
        return nil
    }

    /// Camera models for the assets of split-pair candidates (at most `maxPairs` pairs are read).
    static func cameras(for pairs: [(raw: LTAsset, other: LTAsset)], maxPairs: Int = 300,
                        control: LTRunControl) throws -> [String: String] {
        let wanted = Array(pairs.prefix(maxPairs))
        guard !wanted.isEmpty else { return [:] }
        let title = "Checking"
        control.begin(title, purpose: "RAW and JPEG pairs", total: wanted.count)
        var result: [String: String] = [:]
        var index = 0
        while index < wanted.count {
            let size = try control.pace(base: 8, title: title, done: index, total: wanted.count)
            let chunk = Array(wanted[index..<min(index + size, wanted.count)])
            let assets = LTPhotoKit.assets(chunk.flatMap { [$0.raw.id, $0.other.id] })
            for asset in assets {
                try control.check()
                if let model = autoreleasepool(invoking: { cameraModel(of: asset) }) {
                    result[asset.localIdentifier] = model
                }
            }
            index += chunk.count
            control.progress(title, done: index, total: wanted.count)
        }
        return result
    }
}

// MARK: - Albums

/// PhotoKit album writer: finds albums by title (inside a folder when asked), creates what is missing,
/// adds, and for Undo takes back out what it added. It never deletes a photo; the only album it removes is
/// an empty one that the undone add created. Needs Full
/// library access.
struct LTLiveAlbumWriter: LTAlbumWriting {
    func findAlbum(title: String, inFolder folder: String?) async -> String? {
        guard PhotoAccess.hasFullLibrary() else { return nil }
        var found: String?
        if let folder {
            guard let list = existingFolder(folder) else { return nil }
            PHCollection.fetchCollections(in: list, options: nil).enumerateObjects { collection, _, stop in
                if let album = collection as? PHAssetCollection, album.localizedTitle == title, album.canPerform(.addContent) {
                    found = album.localIdentifier
                    stop.pointee = true
                }
            }
            return found
        }
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).enumerateObjects { album, _, stop in
            if album.localizedTitle == title && album.canPerform(.addContent) {
                found = album.localIdentifier
                stop.pointee = true
            }
        }
        return found
    }

    func createAlbum(title: String, inFolder folder: String?) async throws -> String {
        guard PhotoAccess.hasFullLibrary() else { throw LTError.noAccess }
        let list: PHCollectionList?
        if let folder {
            if let existing = existingFolder(folder) {
                list = existing
            } else {
                list = try await createFolder(folder)
            }
        } else {
            list = nil
        }
        let box = CreatedAssetBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            let placeholder = request.placeholderForCreatedAssetCollection
            box.localIdentifier = placeholder.localIdentifier
            if let list {
                PHCollectionListChangeRequest(for: list)?.addChildCollections([placeholder] as NSArray)
            }
        }
        guard let identifier = box.localIdentifier else { throw LTError.albumUnavailable }
        return identifier
    }

    private func existingFolder(_ title: String) -> PHCollectionList? {
        var found: PHCollectionList?
        PHCollectionList.fetchTopLevelUserCollections(with: nil).enumerateObjects { collection, _, stop in
            if let list = collection as? PHCollectionList, list.localizedTitle == title {
                found = list
                stop.pointee = true
            }
        }
        return found
    }

    private func createFolder(_ title: String) async throws -> PHCollectionList {
        let box = CreatedAssetBox()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: title)
            box.localIdentifier = request.placeholderForCreatedCollectionList.localIdentifier
        }
        guard let identifier = box.localIdentifier,
              let list = PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            throw LTError.albumUnavailable
        }
        return list
    }

    func members(ofAlbum albumID: String, among identifiers: [String]) async -> Set<String> {
        guard !identifiers.isEmpty,
              let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            return []
        }
        let options = LTPhotoKit.fetchOptions()
        options.predicate = NSPredicate(format: "localIdentifier IN %@", argumentArray: [identifiers])
        var found: Set<String> = []
        PHAsset.fetchAssets(in: album, options: options).enumerateObjects { asset, _, _ in
            found.insert(asset.localIdentifier)
        }
        return found
    }

    func add(_ identifiers: [String], toAlbum albumID: String) async throws -> [String] {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            throw LTError.albumUnavailable
        }
        // Only the user's own items can go into an album (not items of shared albums).
        let mine = LTPhotoKit.assets(identifiers).filter { $0.sourceType.contains(.typeUserLibrary) }
        // Returned for Undo: only what this add put in. A photo already in the album (put there by the
        // person in Photos meanwhile) is not, so Undo never takes it out.
        let already = await members(ofAlbum: albumID, among: mine.map(\.localIdentifier))
        let assets = mine.filter { !already.contains($0.localIdentifier) }
        guard !assets.isEmpty else { return [] }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.addAssets(assets as NSArray)
        }
        return assets.map(\.localIdentifier)
    }

    /// Undo of an add: the photos leave the album and stay in the library.
    func remove(_ identifiers: [String], fromAlbum albumID: String) async throws {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            throw LTError.albumUnavailable
        }
        let assets = LTPhotoKit.assets(identifiers)
        guard !assets.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.removeAssets(assets as NSArray)
        }
    }

    /// Undo of an add that created the album. Not switched on: this app does not delete albums in Photos,
    /// and the safety page says nothing about doing so. The empty album stays until the owner decides.
    func removeAlbumIfEmpty(_ albumID: String) async throws -> Bool {
        false
    }
}
