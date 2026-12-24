import Foundation
import AVFoundation
import Photos

// Best of the day: saving the best part of a video as a NEW video. The original is never changed or
// deleted. Passthrough export (no re-encoding) keeps the codec, HDR / Dolby Vision, orientation and
// metadata; a passthrough copy can only start on a keyframe, so the start moves back to the keyframe at or
// before the suggested start (widening, never cutting). Videos from Photos become a new Photos video
// (same date and place, the same albums, optionally a Favorite); videos from a card or folder become a
// new file in the app's "Best Parts" folder.

/// What a finished copy did.
struct BestTrimResult: Hashable, Sendable {
    var title: String
    /// Where it went, in words ("Added to Photos and the album Summer").
    var destination: String
    /// Re-encoded because passthrough was not possible (e.g. a slow-motion video).
    var reencoded = false
    var widenedBy = 0.0
}

/// The AVFoundation / PhotoKit side, behind a protocol so the trim flow can be tested with fakes.
protocol BestTrimBackend: Sendable {
    /// Keyframe times (seconds) of the video's picture track between `from` and `to`.
    func keyframes(_ video: BestVideoItem, from: Double, to: Double) async -> [Double]
    /// Size of the video file in bytes (0 when unknown).
    func fileSize(_ video: BestVideoItem) async -> Int64
    /// Writes `range` of the video to a new file at `url`. Returns whether it had to re-encode.
    func export(_ video: BestVideoItem, range: VideoTimeRange, to url: URL) async throws -> Bool
    /// Saves the new file as a NEW item next to the original; returns where it went.
    func save(_ file: URL, for video: BestVideoItem, title: String, favorite: Bool) async throws -> String
}

enum BestTrimError: LocalizedError, Equatable {
    case noPhotosPermission
    case exportFailed(String)
    case nothingToTrim

    var errorDescription: String? {
        switch self {
        case .noPhotosPermission:
            return "The app may not add videos to Photos. Allow it in Settings > Privacy & Security > Photos."
        case .exportFailed(let reason):
            return "The copy could not be made: \(reason)"
        case .nothingToTrim:
            return "There is no suggested part to copy."
        }
    }
}

/// Plans and makes the copies for one video. Never touches the original.
struct BestTrimmer: Sendable {
    let backend: BestTrimBackend
    var temporaryDirectory = FileManager.default.temporaryDirectory

    /// The copies for these ranges, with starts widened to keyframes.
    func plan(_ video: BestVideoItem, ranges: [VideoTimeRange], duration: Double) async -> BestVideo.TrimPlan {
        var keys: [Double] = []
        for range in ranges {
            keys += await backend.keyframes(video, from: max(0, range.start - 3.5), to: range.start + 0.05)
        }
        let size = video.fileSize > 0 ? video.fileSize : await backend.fileSize(video)
        return BestVideo.trimPlan(ranges: ranges, duration: duration, fileSize: size, name: video.name, keyframes: keys)
    }

    /// Makes every planned copy; stops at the first failure (copies already made stay).
    func run(_ video: BestVideoItem, plan: BestVideo.TrimPlan, favorite: Bool) async throws -> [BestTrimResult] {
        guard !plan.pieces.isEmpty else { throw BestTrimError.nothingToTrim }
        var results: [BestTrimResult] = []
        for piece in plan.pieces {
            try Task.checkCancellation()
            let url = temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            defer { try? FileManager.default.removeItem(at: url) }
            let reencoded = try await backend.export(video, range: piece.range, to: url)
            let destination = try await backend.save(url, for: video, title: piece.title, favorite: favorite)
            results.append(BestTrimResult(title: piece.title, destination: destination, reencoded: reencoded, widenedBy: piece.widenedBy))
        }
        return results
    }
}

/// The real backend.
struct AVBestTrimBackend: BestTrimBackend {
    /// Folder for copies of card / folder videos.
    var filesFolder: URL = LibraryStore.shared.documentsURL.appendingPathComponent("Best Parts", isDirectory: true)

    func keyframes(_ video: BestVideoItem, from: Double, to: Double) async -> [Double] {
        guard let asset = try? await BestVideoLibrary.asset(for: video),
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 600),
                                       end: CMTime(seconds: max(from, to), preferredTimescale: 600))
        guard reader.startReading() else { return [] }
        var keys: [Double] = []
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); break }
            guard CMSampleBufferGetNumSamples(buffer) > 0 else { continue }
            var isSync = true
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [NSDictionary],
               let first = attachments.first, let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
                isSync = !notSync
            }
            if isSync {
                let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                if time.isFinite { keys.append(time) }
            }
        }
        return keys
    }

    func fileSize(_ video: BestVideoItem) async -> Int64 {
        if let url = video.url {
            return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        guard let asset = try? await BestVideoLibrary.asset(for: video) as? AVURLAsset else { return 0 }
        return Int64((try? asset.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    func export(_ video: BestVideoItem, range: VideoTimeRange, to url: URL) async throws -> Bool {
        let asset = try await BestVideoLibrary.asset(for: video)
        let timeRange = CMTimeRange(start: CMTime(seconds: range.start, preferredTimescale: 600),
                                    end: CMTime(seconds: range.end, preferredTimescale: 600))
        // The creator and copyright from Settings › Sharing, as on every other copy the app writes.
        let metadata = CreatorCreditMetadata.videoMetadata(existing: (try? await asset.load(.metadata)) ?? [], credit: .current)
        do {
            try await export(asset, preset: AVAssetExportPresetPassthrough, range: timeRange, metadata: metadata, to: url)
            return false
        } catch {
            // Slow motion and other edited videos cannot be copied without re-encoding.
            try? FileManager.default.removeItem(at: url)
            try await export(asset, preset: AVAssetExportPresetHighestQuality, range: timeRange, metadata: metadata, to: url)
            return true
        }
    }

    private func export(_ asset: AVAsset, preset: String, range: CMTimeRange, metadata: [AVMetadataItem], to url: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw BestTrimError.exportFailed("this video cannot be exported")
        }
        session.timeRange = range
        session.metadata = metadata
        session.shouldOptimizeForNetworkUse = false
        if #available(iOS 18.0, *) {
            try await session.export(to: url, as: .mov)
        } else {
            session.outputURL = url
            session.outputFileType = .mov
            await session.export()
            if session.status != .completed {
                throw BestTrimError.exportFailed(session.error?.localizedDescription ?? "unknown error")
            }
        }
    }

    func save(_ file: URL, for video: BestVideoItem, title: String, favorite: Bool) async throws -> String {
        if let identifier = video.assetIdentifier {
            return try await saveToPhotos(file, originalIdentifier: identifier, title: title, favorite: favorite)
        }
        return try saveAsFile(file, for: video, title: title)
    }

    private func saveToPhotos(_ file: URL, originalIdentifier: String, title: String, favorite: Bool) async throws -> String {
        let readWrite = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let addOnly = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        guard readWrite == .authorized || readWrite == .limited || addOnly == .authorized || addOnly == .limited else {
            throw BestTrimError.noPhotosPermission
        }
        let original = PHAsset.fetchAssets(withLocalIdentifiers: [originalIdentifier], options: nil).firstObject
        // The original's albums (only where the app may use albums).
        var albums: [PHAssetCollection] = []
        if let original, PhotoAccess.hasFullLibrary() {
            let collections = PHAssetCollection.fetchAssetCollectionsContaining(original, with: .album, options: nil)
            collections.enumerateObjects { collection, _, _ in
                if collection.assetCollectionSubtype == .albumRegular && collection.canPerform(.addContent) {
                    albums.append(collection)
                }
            }
        }
        let creationDate = original?.creationDate
        let location = original?.location
        let fileName = title + ".mov"
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = fileName
            request.addResource(with: .video, fileURL: file, options: options)
            request.creationDate = creationDate
            request.location = location
            request.isFavorite = favorite
            if let placeholder = request.placeholderForCreatedAsset {
                for album in albums {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                }
            }
        }
        let names = albums.compactMap(\.localizedTitle)
        if names.isEmpty { return "Added to Photos as \"\(fileName)\"" }
        return "Added to Photos as \"\(fileName)\" and to the album \(names.joined(separator: ", "))"
    }

    private func saveAsFile(_ file: URL, for video: BestVideoItem, title: String) throws -> String {
        try FileManager.default.createDirectory(at: filesFolder, withIntermediateDirectories: true)
        var target = filesFolder.appendingPathComponent(title).appendingPathExtension("mov")
        var counter = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = filesFolder.appendingPathComponent("\(title) \(counter)").appendingPathExtension("mov")
            counter += 1
        }
        try FileManager.default.copyItem(at: file, to: target)
        if let date = video.date {
            try? FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: target.path)
        }
        return "Saved as \"\(target.lastPathComponent)\" in the app's Best Parts folder (Files > On My \(DeviceWords.word))"
    }
}
