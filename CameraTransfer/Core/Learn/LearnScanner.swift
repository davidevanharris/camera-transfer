import Foundation
import ImageIO
import Photos

/// Where a scan is.
struct LearnScanProgress: Equatable, Sendable {
    var done: Int
    var total: Int
}

struct LearnScanResult: Equatable, Sendable {
    var photosRead = 0
    var skippedInCloud = 0
    var skippedNoDetails = 0
    /// Photos items not read yet (more batches to go).
    var remaining = 0
    var filesRead = 0
    var photosAllowed = false
}

/// Reads photo details for the profile: the files kept in this app (all of them, each time) and the
/// Photos library (with full access only), a bounded batch of not-yet-read items per run, newest first.
/// Only the first part of each file is read (where the details are); nothing is downloaded from iCloud
/// (`isNetworkAccessAllowed = false`): items only in iCloud are skipped and counted. Cull's saved
/// analysis and Keep / Reject decisions are looked up for each photo; nothing is analysed here.
enum LearnScanner {
    /// Photos items read per run.
    static let batchLimit = 1500
    /// Items added to the stored profile at a time (a run stopped early keeps what it read).
    static let chunkSize = 150
    /// Files kept in this app read per run, at most.
    static let maxAppFiles = 6000
    /// The first bytes of a Photos resource that are read for its details.
    static let headerBytes = 512 * 1024
    /// Formats whose details may sit later in the file are read whole, up to this size.
    static let wholeFileLimit = 80 * 1024 * 1024

    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "avi", "lrv"]
    static let photoExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "hif", "png"]

    /// `shouldStop` is asked before the Photos part and between chunks (the overnight run's conditions).
    static func run(store: LearnStore = .shared, limit: Int = batchLimit,
                    shouldStop: @escaping @Sendable () -> Bool = { false },
                    progress: @escaping @Sendable (LearnScanProgress) -> Void = { _ in }) async -> LearnScanResult {
        // Off the main thread at low priority; cancelling the caller stops it after the current chunk.
        let work = Task.detached(priority: .utility) {
            var result = LearnScanResult()
            let files = readAppFiles(root: LibraryStore.shared.documentsURL)
            result.filesRead = files.photosRead
            store.update {
                $0.files = files
                $0.lastScan = Date()
            }
            guard PhotoAccess.hasFullLibrary() else { return result }
            result.photosAllowed = true
            guard !shouldStop() else { return result }
            await readPhotos(store: store, limit: limit, shouldStop: shouldStop, result: &result, progress: progress)
            return result
        }
        return await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }

    // MARK: Files kept in this app

    /// Every photo and video below `root` (the app's Documents folder). RAW and JPEG of one shot count once.
    static func readAppFiles(root: URL, maxFiles: Int = maxAppFiles, analyses: CullAnalysisCache = .shared,
                             decisions: CullDecisionStore = .shared) -> LearnProfile {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return LearnProfile()
        }
        struct Entry {
            var url: URL
            var relative: String
            var size: Int64
            var modified: Date
        }
        var groups: [String: [Entry]] = [:]
        var order: [String] = []
        var videosByTopFolder: [String: Int] = [:]
        var seenFiles = 0
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        for case let url as URL in enumerator {
            guard seenFiles < maxFiles else { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let ext = url.pathExtension.lowercased()
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            let relative = path.hasPrefix(rootPath) ? String(path.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : url.lastPathComponent
            let top = relative.split(separator: "/").first.map(String.init) ?? ""
            if videoExtensions.contains(ext) {
                videosByTopFolder[top, default: 0] += 1
                seenFiles += 1
                continue
            }
            guard photoExtensions.contains(ext) || LearnFileFormat.rawExtensions.contains(ext) else { continue }
            seenFiles += 1
            let key = (relative as NSString).deletingLastPathComponent.uppercased() + "|" + RawPairing.stem(of: url.lastPathComponent)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(Entry(url: url, relative: relative, size: Int64(values.fileSize ?? 0),
                                                  modified: values.contentModificationDate ?? .distantPast))
        }
        var builder = LearnProfileBuilder()
        var habits = LearnHabitCounter()
        var cameraByTopFolder: [String: LearnCamera] = [:]
        for key in order {
            guard let group = groups[key] else { continue }
            let extensions = group.map { $0.url.pathExtension }
            let format = LearnFileFormat.from(extensions: extensions)
            let jpegs = group.filter { !LearnFileFormat.rawExtensions.contains($0.url.pathExtension.lowercased()) }
                .sorted { RawPairing.siblingPriority($0.url.lastPathComponent) < RawPairing.siblingPriority($1.url.lastPathComponent) }
            let raws = group.filter { LearnFileFormat.rawExtensions.contains($0.url.pathExtension.lowercased()) }
            guard let primary = jpegs.first ?? raws.first else { continue }
            guard var shot = autoreleasepool(invoking: {
                LearnExifReader.shot(fileAt: primary.url, ref: .file(primary.relative), format: format)
            }) else {
                builder.skipNoDetails()
                continue
            }
            // Cull's saved analysis and decision, by the same key Cull uses for a file (its capture date is
            // read by Cull's own reader, as in `CullItemBuilder`).
            let id = CullContentID.file(filename: primary.url.lastPathComponent, captureDate: shot.date, size: primary.size,
                                        modified: primary.modified)
            if let analysis = analyses.analysis(forKey: id.rawValue) {
                shot.cull = LearnCullSignals.from(analysis)
            }
            shot.decision = decisions.decision(for: id)
            let top = primary.relative.split(separator: "/").first.map(String.init) ?? ""
            if cameraByTopFolder[top] == nil { cameraByTopFolder[top] = shot.camera }
            builder.add(shot, inApp: true)
            habits.add(shot)
        }
        // Videos count for the camera whose photos share their top folder (one folder per camera).
        for (top, count) in videosByTopFolder {
            guard let camera = cameraByTopFolder[top] else { continue }
            for _ in 0..<count { builder.addVideo(camera: camera) }
        }
        var profile = builder.finish()
        LearnHabitCounter.merge(habits.finish(), into: &profile)
        return profile
    }

    // MARK: Photos

    private static func readPhotos(store: LearnStore, limit: Int, shouldStop: @Sendable () -> Bool, result: inout LearnScanResult,
                                   progress: @escaping @Sendable (LearnScanProgress) -> Void) async {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeHiddenAssets = false
        let fetch = PHAsset.fetchAssets(with: .image, options: options)
        var pending: [PHAsset] = []
        var unread = 0
        for index in 0..<fetch.count {
            if index % 2000 == 0, Task.isCancelled { return }
            autoreleasepool {
                let asset = fetch.object(at: index)
                guard !store.hasRead(asset.localIdentifier) else { return }
                unread += 1
                if pending.count < limit { pending.append(asset) }
            }
        }
        store.update { $0.libraryPhotoCount = fetch.count }
        result.remaining = unread
        // A RAW and a JPEG of one shot added as two Photos items count once (Cull's own pairing: same base
        // name, capture times within a second). The JPEG is read; both are marked read.
        let infos: [CullPhotosAssetInfo] = pending.map { asset in
            let resources = PHAssetResource.assetResources(for: asset)
            let main = resources.first { $0.type == .photo } ?? resources.first
            return CullPhotosAssetInfo(identifier: asset.localIdentifier, filename: main?.originalFilename ?? asset.localIdentifier,
                                       creationDate: asset.creationDate,
                                       hasAlternateRAW: resources.contains { $0.type == .alternatePhoto })
        }
        // The other half of a shot counted in an earlier batch (its RAW or JPEG added to Photos apart, or
        // on the far side of a batch's end): marked read, not counted again.
        let (units, otherHalves) = unitsToRead(infos, store: store)
        store.markRead(otherHalves)
        result.remaining = max(0, result.remaining - otherHalves.count)
        progress(LearnScanProgress(done: otherHalves.count, total: pending.count))
        var done = otherHalves.count
        var start = 0
        while start < units.count {
            if Task.isCancelled || shouldStop() { break }
            let chunk = Array(units[start..<min(start + chunkSize, units.count)])
            start += chunkSize
            var builder = LearnProfileBuilder()
            var habits = LearnHabitCounter()
            var identifiers: [String] = []
            var countedShots: [UInt64] = []
            let shots = await readShots(chunk.map { PhotosAssetBox(pending[$0.primary]) })
            for (unit, outcome) in zip(chunk, shots) {
                let asset = pending[unit.primary]
                identifiers += unit.members.map { pending[$0].localIdentifier }
                switch outcome {
                case .shot(var shot):
                    if unit.members.count > 1 { shot.format = .rawPlusJPEG }
                    let key = CullAnalysisKey.photos(identifier: asset.localIdentifier, modified: asset.modificationDate,
                                                     hasAdjustments: asset.hasAdjustments)
                    let legacy = CullAnalysisKey.photosLegacy(identifier: asset.localIdentifier, modified: asset.modificationDate)
                    if let analysis = CullAnalysisCache.shared.analysis(forKey: key) ?? CullAnalysisCache.shared.analysis(forKey: legacy) {
                        shot.cull = LearnCullSignals.from(analysis)
                    }
                    shot.decision = CullDecisionStore.shared.decision(for: .photosAsset(asset.localIdentifier))
                    builder.add(shot)
                    habits.add(shot)
                    result.photosRead += 1
                    countedShots += unit.members.compactMap { shotKey(infos[$0]) }
                case .inCloud:
                    builder.skipInCloud()
                    result.skippedInCloud += 1
                case .noDetails:
                    builder.skipNoDetails()
                    result.skippedNoDetails += 1
                }
            }
            var partial = builder.finish()
            LearnHabitCounter.merge(habits.finish(), into: &partial)
            store.update { $0.photos.merge(partial) }
            store.markRead(identifiers)
            store.markCountedShots(countedShots)
            done += identifiers.count
            result.remaining = max(0, result.remaining - identifiers.count)
            progress(LearnScanProgress(done: done, total: pending.count))
        }
    }

    /// Shots to read: one per photo, a RAW and its JPEG (two Photos items) as one, with the JPEG to read.
    /// Indices into `infos`, in their order. Pure.
    static func pairUnits(_ infos: [CullPhotosAssetInfo]) -> [(primary: Int, members: [Int])] {
        CullPhotosPairing.groups(infos).map { group in (primary: group[0], members: group) }
    }

    /// `pairUnits`, less the single items that are the other half of a shot counted in an earlier batch
    /// (returned by identifier, to be marked read without counting).
    static func unitsToRead(_ infos: [CullPhotosAssetInfo], store: LearnStore)
        -> (units: [(primary: Int, members: [Int])], otherHalves: [String]) {
        var units: [(primary: Int, members: [Int])] = []
        var otherHalves: [String] = []
        for unit in pairUnits(infos) {
            if unit.members.count == 1, isOtherHalfOfCountedShot(infos[unit.primary], store: store) {
                otherHalves.append(infos[unit.primary].identifier)
            } else {
                units.append(unit)
            }
        }
        return (units, otherHalves)
    }

    /// A fingerprint of a shot's file stem and capture second (no name or date is kept), so a RAW and its
    /// JPEG read in different batches count once. Nil without a capture date, or for an item that holds
    /// both halves already. Pure.
    static func shotKey(_ info: CullPhotosAssetInfo, secondOffset: Int = 0) -> UInt64? {
        guard !info.hasAlternateRAW, let date = info.creationDate else { return nil }
        let second = Int(date.timeIntervalSince1970.rounded(.down)) + secondOffset
        return LearnStore.fingerprint(RawPairing.stem(of: info.filename) + "|" + String(second))
    }

    /// The item has the stem of a shot already counted, taken within about a second (Cull's pairing
    /// tolerance): it is that shot's other half.
    static func isOtherHalfOfCountedShot(_ info: CullPhotosAssetInfo, store: LearnStore) -> Bool {
        (-1...1).contains { offset in shotKey(info, secondOffset: offset).map(store.hasCountedShot) ?? false }
    }

    enum Outcome: Sendable {
        case shot(LearnShot)
        case inCloud
        case noDetails
    }

    /// Four at a time, in the order given.
    private static func readShots(_ assets: [PhotosAssetBox]) async -> [Outcome] {
        await withTaskGroup(of: (Int, Outcome).self) { group in
            var results = Array(repeating: Outcome.noDetails, count: assets.count)
            var next = 0
            while next < min(4, assets.count) {
                let index = next
                let box = assets[index]
                group.addTask { (index, await readShot(box.asset)) }
                next += 1
            }
            while let (index, outcome) = await group.next() {
                results[index] = outcome
                if next < assets.count, !Task.isCancelled {
                    let nextIndex = next
                    let box = assets[nextIndex]
                    group.addTask { (nextIndex, await readShot(box.asset)) }
                    next += 1
                }
            }
            return results
        }
    }

    static func readShot(_ asset: PHAsset) async -> Outcome {
        if asset.mediaSubtypes.contains(.photoScreenshot) { return .noDetails }
        let resources = PHAssetResource.assetResources(for: asset)
        let photoResources = resources.filter { $0.type == .photo || $0.type == .alternatePhoto }
        let format = LearnFileFormat.from(extensions: photoResources.map { ($0.originalFilename as NSString).pathExtension })
        let preferred: [PHAssetResourceType] = [.photo, .alternatePhoto, .fullSizePhoto]
        let ordered = preferred.flatMap { type in resources.filter { $0.type == type } }
        let nonRAW = ordered.filter { !LearnFileFormat.rawExtensions.contains(($0.originalFilename as NSString).pathExtension.lowercased()) }
        guard let resource = nonRAW.first ?? ordered.first else { return .noDetails }
        let ref = LearnPhotoRef.photos(asset.localIdentifier)
        switch await readBytes(resource, limit: headerBytes) {
        case .notLocal:
            return .inCloud
        case .failed:
            return .noDetails
        case .data(let data, let complete):
            if let shot = LearnExifReader.shot(fromData: data, ref: ref, format: format) { return .shot(shot) }
            guard !complete else { return .noDetails }
            // HEIF and some RAW files keep their details further in: read the whole file once.
            switch await readBytes(resource, limit: wholeFileLimit) {
            case .data(let whole, _):
                return LearnExifReader.shot(fromData: whole, ref: ref, format: format).map { .shot($0) } ?? .noDetails
            case .notLocal:
                return .inCloud
            case .failed:
                return .noDetails
            }
        }
    }

    private enum ReadOutcome {
        case data(Data, complete: Bool)
        case notLocal
        case failed
    }

    private final class ReadBox: @unchecked Sendable {
        let lock = NSLock()
        var data = Data()
        var finished = false
        var requestID: PHAssetResourceDataRequestID = PHInvalidAssetResourceDataRequestID
        var stoppedEarly = false
    }

    /// Up to `limit` bytes of a resource from this device only.
    private static func readBytes(_ resource: PHAssetResource, limit: Int) async -> ReadOutcome {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let box = ReadBox()
        return await withCheckedContinuation { (continuation: CheckedContinuation<ReadOutcome, Never>) in
            func finish(_ outcome: ReadOutcome) {
                box.lock.lock()
                let already = box.finished
                box.finished = true
                box.lock.unlock()
                if !already { continuation.resume(returning: outcome) }
            }
            let id = PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { chunk in
                box.lock.lock()
                box.data.append(chunk)
                let enough = box.data.count >= limit && !box.stoppedEarly
                if enough { box.stoppedEarly = true }
                let data = box.data
                let requestID = box.requestID
                box.lock.unlock()
                if enough {
                    finish(.data(data, complete: false))
                    if requestID != PHInvalidAssetResourceDataRequestID {
                        PHAssetResourceManager.default().cancelDataRequest(requestID)
                    }
                }
            }, completionHandler: { error in
                box.lock.lock()
                let data = box.data
                box.lock.unlock()
                if let error = error as NSError? {
                    if error.domain == PHPhotosErrorDomain, error.code == PHPhotosError.Code.networkAccessRequired.rawValue {
                        finish(.notLocal)
                    } else {
                        finish(data.isEmpty ? .failed : .data(data, complete: false))
                    }
                } else {
                    finish(data.isEmpty ? .failed : .data(data, complete: true))
                }
            })
            box.lock.lock()
            box.requestID = id
            let stopped = box.stoppedEarly
            box.lock.unlock()
            if stopped { PHAssetResourceManager.default().cancelDataRequest(id) }
        }
    }
}
