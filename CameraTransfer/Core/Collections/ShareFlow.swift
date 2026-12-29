import Foundation
import Photos
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import Network
import Vision

// The one sharing flow (screens 50–52): choose items → where to → Review Before Sharing → share.
// Everything up to the last step happens on this device. Shared Albums are delivered by Apple's iCloud:
// PhotoKit documents no way for an app to add to a Shared Album, so the app prepares the copies (location
// removed unless the person keeps it) and hands them to the system share sheet, where "Add to Shared
// Album" sends them. A plain album in Photos is changed directly (and can be undone).

/// One thing to share.
enum ShareItem: Hashable, Sendable, Identifiable {
    /// A photo or video in Photos (local identifier).
    case asset(String, isVideo: Bool)
    /// A file (a saved video, a copy in this app).
    case file(URL, isVideo: Bool)
    /// Plain text (a cut list, a log).
    case text(String)

    var id: String {
        switch self {
        case .asset(let id, _): return "A|" + id
        case .file(let url, _): return "F|" + url.path
        case .text(let text): return "T|\(text.hashValue)"
        }
    }

    var isVideo: Bool {
        switch self {
        case .asset(_, let video), .file(_, let video): return video
        case .text: return false
        }
    }

    var isMedia: Bool { if case .text = self { return false } else { return true } }
}

/// Where the items go.
enum ShareDestination: Hashable, Sendable {
    /// An iCloud Shared Album the person already has (title for the wording; the share sheet sends).
    case sharedAlbum(id: String, title: String)
    /// "New Shared Album…" (created in the share sheet).
    case newSharedAlbum
    /// Messages, Mail, AirDrop, other apps.
    case otherApps
    /// A regular album in Photos: nothing is shared.
    case photosAlbum(id: String, title: String)
    /// A new regular album in Photos with a name typed in the app (an album with exactly that name is reused).
    case newPhotosAlbum(title: String)

    var isShared: Bool {
        switch self {
        case .sharedAlbum, .newSharedAlbum, .otherApps: return true
        case .photosAlbum, .newPhotosAlbum: return false
        }
    }
}

/// Pure wording and choices of the flow.
enum ShareFlowText {
    static func items(_ items: [ShareItem]) -> (title: String, detail: String) {
        let media = items.filter(\.isMedia)
        let videos = media.filter(\.isVideo).count
        let photos = media.count - videos
        let count = media.isEmpty ? items.count : media.count
        let title = count == 1 ? "1 item" : "\(count) items"
        let detail = [photos > 0 ? (photos == 1 ? "1 photo" : "\(photos) photos") : nil,
                      videos > 0 ? (videos == 1 ? "1 video" : "\(videos) videos") : nil,
                      media.isEmpty ? "text" : nil].compactMap { $0 }.joined(separator: ", ")
        return (title, detail)
    }

    static func sheetTitle(_ count: Int) -> String {
        count == 1 ? "Share 1 Item" : "Share \(count) Items"
    }

    /// The one button of Review Before Sharing, rebuilt from the choices.
    static func button(count: Int, destination: ShareDestination) -> String {
        let things = count == 1 ? "1 Item" : "\(count) Items"
        switch destination {
        case .sharedAlbum(_, let title): return "Share \(things) to \(title)"
        case .newSharedAlbum: return "Share \(things) to a New Shared Album"
        case .otherApps: return "Share \(things)\u{2026}"
        case .photosAlbum(_, let title), .newPhotosAlbum(let title): return "Add \(things) to \u{201C}\(title)\u{201D}"
        }
    }

    /// The line under the button.
    static func footer(_ destination: ShareDestination, count: Int) -> String {
        switch destination {
        case .sharedAlbum, .newSharedAlbum:
            return "Sharing uses Apple\u{2019}s iCloud Shared Albums and needs the internet. Everything up to here happened on this device. In the next sheet, choose \u{201C}Add to Shared Album\u{201D}."
        case .otherApps:
            return "The app you choose next decides where these go. Everything up to here happened on this device."
        case .photosAlbum, .newPhotosAlbum:
            return "Adds \(count == 1 ? "1 item" : "\(count) items") to the album. Nothing is shared."
        }
    }

    /// "7 items include a location"
    static func location(_ count: Int) -> String {
        count == 1 ? "1 item includes a location" : "\(count) items include a location"
    }

    /// "3 photos may show other people"
    static func people(_ count: Int) -> String {
        count == 1 ? "1 photo may show other people" : "\(count) photos may show other people"
    }

    static let nothingToCheck = "Nothing to check: no locations, no other people found."
    static let sharedAlbumNote = "Shared Albums are delivered by Apple\u{2019}s iCloud over the internet. This app prepares the copies on this device and hands them to Photos."
    static let offline = "No internet connection. The copies are ready. Photos will send them when you are online."
}

/// Pure: photos that may show people who are not in most of the shared photos. Faces are compared only
/// within the items being shared (feature prints of face crops); nothing is stored and nobody is
/// identified or named.
enum SharePeople {
    /// `prints`: item id → face prints found in it. Returns the items with a face seen in only that item,
    /// when other faces recur across the set (so there is a "usual" group to compare with).
    static func unusual(_ prints: [String: [[Float]]], threshold: Float = 0.6) -> Set<String> {
        var faces: [(item: String, print: [Float])] = []
        for (item, list) in prints.sorted(by: { $0.key < $1.key }) {
            for print in list { faces.append((item, print)) }
        }
        guard faces.count >= 2 else { return [] }
        var parent = Array(faces.indices)
        func find(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        for i in faces.indices {
            for j in faces.indices where j > i && distance(faces[i].print, faces[j].print) < threshold {
                parent[find(i)] = find(j)
            }
        }
        var itemsPerCluster: [Int: Set<String>] = [:]
        for (index, face) in faces.enumerated() { itemsPerCluster[find(index), default: []].insert(face.item) }
        let withFaces = Set(faces.map(\.item)).count
        let recurring = itemsPerCluster.values.contains { $0.count >= max(2, Int((Double(withFaces) * 0.4).rounded(.up))) }
        guard recurring, withFaces >= 3 else { return [] }
        var result = Set<String>()
        for (cluster, items) in itemsPerCluster where items.count == 1 {
            _ = cluster
            result.formUnion(items)
        }
        return result
    }

    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        let na = a.reduce(0) { $0 + $1 * $1 }.squareRoot(), nb = b.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard na > 0, nb > 0 else { return .infinity }
        var sum: Float = 0
        for i in a.indices { let d = a[i] / na - b[i] / nb; sum += d * d }
        return sum.squareRoot()
    }

    /// Face prints of one image (on this device).
    static func prints(_ image: CGImage) -> [[Float]] {
        let faces = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]).performBackgroundSafe([faces])
        var result: [[Float]] = []
        for face in (faces.results ?? []).prefix(6) where face.boundingBox.width > 0.04 {
            let box = VNImageRectForNormalizedRect(face.boundingBox, image.width, image.height)
            let crop = CGRect(x: box.minX, y: CGFloat(image.height) - box.maxY, width: box.width, height: box.height).integral
            guard let faceImage = image.cropping(to: crop) else { continue }
            let request = VNGenerateImageFeaturePrintRequest()
            try? VNImageRequestHandler(cgImage: faceImage, options: [:]).performBackgroundSafe([request])
            if let print = request.results?.first, let floats = StorySubjectTagger.floats(print) { result.append(floats) }
        }
        return result
    }
}

/// What PhotoKit can tell about the items without changing anything.
enum ShareInspector {
    static func assets(_ items: [ShareItem]) -> [String: PHAsset] {
        let ids = items.compactMap { item -> String? in if case .asset(let id, _) = item { return id } else { return nil } }
        var result: [String: PHAsset] = [:]
        guard !ids.isEmpty else { return result }
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            result[asset.localIdentifier] = asset
        }
        return result
    }

    /// Items with a location (Photos assets with a location; files are read from their metadata).
    static func withLocation(_ items: [ShareItem]) -> Set<String> {
        let assets = assets(items)
        var result = Set<String>()
        for item in items {
            switch item {
            case .asset(let id, _):
                if assets[id]?.location != nil { result.insert(item.id) }
            case .file(let url, let isVideo):
                if !isVideo, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                   let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                   properties[kCGImagePropertyGPSDictionary as String] != nil {
                    result.insert(item.id)
                }
            case .text:
                break
            }
        }
        return result
    }

    /// A small image of a photo item (never from the network).
    static func image(_ item: ShareItem, side: CGFloat = 640) async -> CGImage? {
        switch item {
        case .asset(let id, _):
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            return await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
                var resumed = false
                PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit,
                                                      options: options) { image, _ in
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(returning: image?.cgImage)
                }
            }
        case .file(let url, let isVideo):
            if isVideo {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: side, height: side)
                return try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
            }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                   kCGImageSourceCreateThumbnailWithTransform: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
        case .text:
            return nil
        }
    }

    /// Whether the device has a network path right now (no connection is made; only the system's path
    /// state is read).
    static func isOnline() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: "ShareInspector.path")
            var done = false
            monitor.pathUpdateHandler = { path in
                guard !done else { return }
                done = true
                monitor.cancel()
                continuation.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: queue)
        }
    }
}

/// Copies for sharing in a temporary folder: originals are only read. Location is removed from the
/// copies unless `keepLocation` (photos: GPS and IPTC place fields, without re-encoding; videos: the
/// metadata filter for sharing).
enum ShareCopies {
    struct Result: Sendable {
        var files: [URL] = []
        var failures: [String] = []
    }

    static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ShareFlow", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func removeTemporaryFiles() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("ShareFlow", isDirectory: true))
    }

    /// Pure: photo metadata without location.
    static func withoutLocation(_ properties: [String: Any]) -> [String: Any] {
        var properties = properties
        properties.removeValue(forKey: kCGImagePropertyGPSDictionary as String)
        if var iptc = properties[kCGImagePropertyIPTCDictionary as String] as? [String: Any] {
            for key in [kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
                        kCGImagePropertyIPTCCountryPrimaryLocationCode, kCGImagePropertyIPTCCountryPrimaryLocationName] {
                iptc.removeValue(forKey: key as String)
            }
            properties[kCGImagePropertyIPTCDictionary as String] = iptc
        }
        return properties
    }

    /// Writes image data to `url`, without location when asked (lossless copy of the image data).
    static func writeImage(_ data: Data, to url: URL, keepLocation: Bool) -> Bool {
        if keepLocation { return (try? data.write(to: url)) != nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, type, CGImageSourceGetCount(source), nil) else { return false }
        let options: [CFString: Any] = [kCGImageMetadataShouldExcludeGPS: true]
        var error: Unmanaged<CFError>?
        if CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &error) { return true }
        // Fallback: re-add each image with cleaned properties.
        guard let fallback = CGImageDestinationCreateWithURL(url as CFURL, type, CGImageSourceGetCount(source), nil) else { return false }
        for index in 0..<CGImageSourceGetCount(source) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] ?? [:]
            CGImageDestinationAddImageFromSource(fallback, source, index, withoutLocation(properties) as CFDictionary)
        }
        return CGImageDestinationFinalize(fallback)
    }

    static func copy(_ items: [ShareItem], keepLocation: Bool, allowICloud: Bool = false, progress: @escaping (Int, Int) -> Void = { _, _ in }) async -> Result {
        var result = Result()
        guard let folder = try? folder() else {
            result.failures.append("No room for the copies.")
            return result
        }
        var used = Set<String>()
        let media = items.filter(\.isMedia)
        for (index, item) in media.enumerated() {
            if Task.isCancelled { break }
            progress(index, media.count)
            switch item {
            case .asset(let id, let isVideo):
                guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
                    result.failures.append("An item is no longer in Photos.")
                    continue
                }
                let original = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? (isVideo ? "Video.mov" : "Photo.jpg")
                if isVideo {
                    guard let avAsset = await videoAsset(asset) else {
                        result.failures.append("\(original): not on this device")
                        continue
                    }
                    let name = CullSharePlanner.fileName(original: original, dataExtension: "mov", used: &used)
                    let url = folder.appendingPathComponent(name)
                    if await exportVideo(avAsset, to: url, keepLocation: keepLocation) {
                        result.files.append(url)
                    } else {
                        result.failures.append("\(original): could not be copied")
                    }
                } else {
                    // Cull's iCloud setting: Photos may download the original (`ShareICloudRule`).
                    let fromICloud = ShareICloudRule.downloads(item, allowed: allowICloud)
                    let fetched: ImageData?
                    if fromICloud {
                        fetched = await CullShareExport.imageData(asset, allowNetwork: allowICloud).map { ImageData(data: $0.data, uti: $0.uti) }
                    } else {
                        fetched = await imageData(asset)
                    }
                    guard let data = fetched else {
                        result.failures.append(ShareICloudRule.missing(original, triedICloud: fromICloud))
                        continue
                    }
                    let ext = data.uti.flatMap { UTType($0)?.preferredFilenameExtension }
                    let url = folder.appendingPathComponent(CullSharePlanner.fileName(original: original, dataExtension: ext, used: &used))
                    if writeImage(data.data, to: url, keepLocation: keepLocation) {
                        result.files.append(url)
                    } else {
                        result.failures.append("\(original): could not be copied")
                    }
                }
            case .file(let source, let isVideo):
                let name = CullSharePlanner.fileName(original: source.lastPathComponent, dataExtension: nil, used: &used)
                let url = folder.appendingPathComponent(name)
                let ok: Bool
                if isVideo {
                    ok = await exportVideo(AVURLAsset(url: source), to: url, keepLocation: keepLocation)
                } else if let data = try? Data(contentsOf: source) {
                    ok = writeImage(data, to: url, keepLocation: keepLocation)
                } else {
                    ok = false
                }
                if ok { result.files.append(url) } else { result.failures.append("\(source.lastPathComponent): could not be copied") }
            case .text:
                break
            }
        }
        progress(media.count, media.count)
        return result
    }

    private struct ImageData: @unchecked Sendable {
        var data: Data
        var uti: String?
    }

    private static func imageData(_ asset: PHAsset) async -> ImageData? {
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = false
        // Cancellable, and nil after 120 s instead of waiting forever.
        return await PhotosRequestDeadline.run(stall: PhotosRequestDeadline.photoStall, timedOut: nil, cancelled: nil) { finish, _ in
            let id = PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, uti, _, _ in
                finish(data.map { ImageData(data: $0, uti: uti) })
            }
            return { PHImageManager.default().cancelImageRequest(id) }
        }
    }

    private static func videoAsset(_ asset: PHAsset) async -> AVAsset? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.version = .current
        options.deliveryMode = .highQualityFormat
        // Cancellable, and nil after 300 s instead of waiting forever.
        return await PhotosRequestDeadline.run(stall: PhotosRequestDeadline.largeStall, timedOut: nil, cancelled: nil) { finish, _ in
            let id = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                finish(avAsset)
            }
            return { PHImageManager.default().cancelImageRequest(id) }
        }
    }

    /// Passthrough copy; without location the sharing metadata filter drops location and personal fields.
    /// The credit goes in through `session.metadata`, which that filter never touches (it applies to the
    /// source's own items only), so the creator is kept even though the filter would drop it as personal.
    static func exportVideo(_ asset: AVAsset, to url: URL, keepLocation: Bool,
                            credit: CreatorCredit = .current) async -> Bool {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { return false }
        if !keepLocation { session.metadataItemFilter = AVMetadataItemFilter.forSharing() }
        if let credited = await CreatorCreditWriter.videoMetadata(for: asset, keepLocation: keepLocation, credit: credit) { session.metadata = credited }
        session.shouldOptimizeForNetworkUse = true
        do {
            if #available(iOS 18.0, *) {
                try await session.export(to: url, as: .mov)
            } else {
                session.outputURL = url
                session.outputFileType = .mov
                await session.export()
                if session.status != .completed { return false }
            }
            return true
        } catch {
            return false
        }
    }
}

/// Regular albums in Photos (by title): find or create, add, remove (for Undo). Needs Full Access.
enum CollectionAlbums {
    /// A regular album whose title is exactly `title`, if there is one (needs Full Access).
    static func existing(_ title: String) -> PHAssetCollection? {
        guard PhotoAccess.hasFullLibrary() else { return nil }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }

    static func target(_ title: String) async -> PhotoAlbums.Target {
        guard PhotoAccess.hasFullLibrary() else {
            return PhotoAlbums.Target(album: nil, wantedTitle: title,
                                      problem: "albums need Full Access to Photos and the app\u{2019}s \u{201C}Full access to Photos\u{201D} setting.")
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        if let found = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject {
            return found.canPerform(.addContent)
                ? PhotoAlbums.Target(album: found, wantedTitle: title, problem: nil)
                : PhotoAlbums.Target(album: nil, wantedTitle: title, problem: "Photos does not allow adding to that album.")
        }
        do {
            let box = CreatedAssetBox()
            try await PHPhotoLibrary.shared().performChanges {
                box.localIdentifier = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                    .placeholderForCreatedAssetCollection.localIdentifier
            }
            if let id = box.localIdentifier, let created = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
                return PhotoAlbums.Target(album: created, wantedTitle: title, problem: nil)
            }
        } catch {
            return PhotoAlbums.Target(album: nil, wantedTitle: title, problem: error.localizedDescription)
        }
        return PhotoAlbums.Target(album: nil, wantedTitle: title, problem: "the album could not be created.")
    }

    /// Adds assets; returns the ones that were not already in the album (what Undo removes).
    static func add(_ ids: [String], to album: PHAssetCollection) async throws -> [String] {
        let existing = PHAsset.fetchAssets(in: album, options: nil)
        var present = Set<String>()
        existing.enumerateObjects { asset, _, _ in present.insert(asset.localIdentifier) }
        let new = ids.filter { !present.contains($0) }
        guard !new.isEmpty else { return [] }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: new, options: nil)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.addAssets(assets)
        }
        return new
    }

    static func remove(_ ids: [String], from album: PHAssetCollection) async throws {
        guard !ids.isEmpty else { return }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest(for: album)?.removeAssets(assets)
        }
    }

    /// Regular albums and Shared Albums the app can see.
    static func list(shared: Bool) -> [(id: String, title: String, count: Int)] {
        var result: [(String, String, Int)] = []
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: shared ? .albumCloudShared : .albumRegular, options: nil)
        collections.enumerateObjects { collection, _, _ in
            let count = collection.estimatedAssetCount == NSNotFound ? PHAsset.fetchAssets(in: collection, options: nil).count : collection.estimatedAssetCount
            result.append((collection.localIdentifier, collection.localizedTitle ?? "Album", count))
        }
        return result.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }.map { (id: $0.0, title: $0.1, count: $0.2) }
    }
}

extension UndoCenter {
    /// Offers Undo for photos just added to an album. Undo takes exactly those out again and then says
    /// what happened, including when Photos refused ("Couldn't undo: …").
    func postAlbumAdd(_ title: String, added: [String], album: PHAssetCollection) {
        postReportingOutcome(title) { [weak self] in
            Task { @MainActor in
                do {
                    try await CollectionAlbums.remove(added, from: album)
                    self?.reportUndoOutcome("Undone")
                } catch {
                    self?.reportUndoOutcome(Self.undoFailure(error.localizedDescription))
                }
            }
        }
    }

    /// "Couldn't undo: <reason>"
    nonisolated static func undoFailure(_ reason: String) -> String {
        "Couldn\u{2019}t undo: \(reason)"
    }
}
