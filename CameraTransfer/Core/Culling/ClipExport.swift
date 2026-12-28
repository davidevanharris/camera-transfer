import Foundation
import AVFoundation
import Photos
import CoreLocation

// Clip finder: saving clips as NEW videos. The original is only read, never changed or deleted. A clip is
// copied without re-encoding when it can start on a keyframe (`ClipCopyPlan.piece`), otherwise it is
// re-encoded as HEVC at the source's resolution. A highlight reel joins clips with AVMutableComposition
// (passthrough first, HEVC if that fails). Copies keep the original's metadata, orientation (the track's
// transform), creation date and place, and go to Photos through `PhotoExporter.addBatch` (the app's one
// path that adds files to Photos and reads every new item back), into the album "Clips to Share" when the
// app may use albums.

/// Pure: QuickTime ISO 6709 location strings ("+37.7749-122.4194+010.000/").
enum ClipMetadata {
    /// Latitude, longitude and altitude in decimal degrees / metres; nil for anything else (degree-minute
    /// forms, coordinate reference systems, out-of-range values).
    static func parseISO6709(_ text: String) -> (latitude: Double, longitude: Double, altitude: Double?)? {
        var parts: [Double] = []
        var current = ""
        for character in text.trimmingCharacters(in: .whitespaces) {
            if character == "+" || character == "-" {
                if !current.isEmpty {
                    guard let value = Double(current) else { return nil }
                    parts.append(value)
                }
                current = String(character)
            } else if character.isASCII && (character.isNumber || character == ".") {
                guard !current.isEmpty else { return nil }
                current.append(character)
            } else if character == "/" {
                break
            } else {
                return nil
            }
        }
        if !current.isEmpty {
            guard let value = Double(current) else { return nil }
            parts.append(value)
        }
        guard parts.count >= 2, abs(parts[0]) <= 90, abs(parts[1]) <= 180 else { return nil }
        return (parts[0], parts[1], parts.count >= 3 ? parts[2] : nil)
    }
}

/// The album clips go into.
enum ClipAlbum {
    static let title = "Clips to Share"

    /// The album (found by title, else created) when the app may use albums; otherwise no album and the
    /// reason, so the result says "added to Photos, but not to album …".
    static func target() async -> PhotoAlbums.Target {
        guard PhotoAccess.hasFullLibrary() else {
            return PhotoAlbums.Target(album: nil, wantedTitle: title,
                                      problem: "albums need Full Access to Photos and the app's \u{201C}Full access to Photos\u{201D} setting.")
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
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                box.localIdentifier = request.placeholderForCreatedAssetCollection.localIdentifier
            }
            if let identifier = box.localIdentifier,
               let created = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [identifier], options: nil).firstObject {
                return PhotoAlbums.Target(album: created, wantedTitle: title, problem: nil)
            }
            return PhotoAlbums.Target(album: nil, wantedTitle: title, problem: "the album could not be created.")
        } catch {
            return PhotoAlbums.Target(album: nil, wantedTitle: title, problem: error.localizedDescription)
        }
    }
}

/// What saving clips did.
struct ClipSaveResult: Sendable {
    /// The new files, kept until the share sheet is done (temporary folder).
    var files: [URL] = []
    var confirmed = 0
    var unconfirmed = 0
    var failed = 0
    var reencoded = 0
    var albumTitle: String?
    /// The sentence for the banner.
    var line = ""
}

enum ClipExporter {
    /// Keyframe times (seconds) of the picture track between `from` and `to`.
    static func keyframes(_ asset: AVAsset, from: Double, to: Double) async -> [Double] {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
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

    /// The copy plan for a range: passthrough from a keyframe when possible, else exact and re-encoded.
    static func plan(_ asset: AVAsset, range: VideoTimeRange, cuts: [Double]) async -> ClipCopyPlan.Piece {
        let keys = await keyframes(asset, from: max(0, range.start - 2.5), to: range.start + 0.05)
        return ClipCopyPlan.piece(range, keyframes: keys, cuts: cuts)
    }

    /// Writes one clip to `url` (.mov). Returns whether it was re-encoded. Cancelling the task stops the
    /// export, removes the part-written file and throws `CancellationError` (no fallback is tried).
    static func export(_ asset: AVAsset, piece: ClipCopyPlan.Piece, to url: URL) async throws -> Bool {
        try Task.checkCancellation()
        let range = CMTimeRange(start: CMTime(seconds: piece.range.start, preferredTimescale: 600),
                                end: CMTime(seconds: piece.range.end, preferredTimescale: 600))
        let metadata = (try? await asset.load(.metadata)) ?? []
        if piece.passthrough {
            do {
                try await run(asset, preset: AVAssetExportPresetPassthrough, range: range, metadata: metadata, to: url)
                return false
            } catch {
                try? FileManager.default.removeItem(at: url)
                try stopIfCancelled(error)
            }
        }
        try await reencode(asset, range: range, metadata: metadata, to: url)
        return true
    }

    /// Joins `segments` (time order, not overlapping) into one video at `url`. Returns whether it was
    /// re-encoded.
    static func exportReel(_ asset: AVAsset, segments: [VideoTimeRange], to url: URL) async throws -> Bool {
        try Task.checkCancellation()
        let composition = AVMutableComposition()
        guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first,
              let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ClipFinderError.noPicture
        }
        video.preferredTransform = try await sourceVideo.load(.preferredTransform)
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first
        let audio = sourceAudio == nil ? nil : composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        for segment in segments where segment.duration > 0.05 {
            let range = CMTimeRange(start: CMTime(seconds: segment.start, preferredTimescale: 600),
                                    end: CMTime(seconds: segment.end, preferredTimescale: 600))
            try video.insertTimeRange(range, of: sourceVideo, at: cursor)
            if let audio, let sourceAudio {
                try? audio.insertTimeRange(range, of: sourceAudio, at: cursor)
            }
            cursor = CMTimeAdd(cursor, range.duration)
        }
        guard cursor.seconds > 0 else { throw BestTrimError.nothingToTrim }
        let metadata = (try? await asset.load(.metadata)) ?? []
        let whole = CMTimeRange(start: .zero, duration: cursor)
        do {
            try await run(composition, preset: AVAssetExportPresetPassthrough, range: whole, metadata: metadata, to: url)
            return false
        } catch {
            try? FileManager.default.removeItem(at: url)
            try stopIfCancelled(error)
        }
        try await reencode(composition, range: whole, metadata: metadata, to: url)
        return true
    }

    /// HEVC at the source's resolution, H.264 when HEVC is not available.
    private static func reencode(_ asset: AVAsset, range: CMTimeRange, metadata: [AVMetadataItem], to url: URL) async throws {
        do {
            try await run(asset, preset: AVAssetExportPresetHEVCHighestQuality, range: range, metadata: metadata, to: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            try stopIfCancelled(error)
            try await run(asset, preset: AVAssetExportPresetHighestQuality, range: range, metadata: metadata, to: url)
        }
    }

    /// Throws `CancellationError` when the task was cancelled (or the error is one), so a user's Stop never
    /// falls through to the next, slower preset.
    private static func stopIfCancelled(_ error: Error) throws {
        if error is CancellationError || Task.isCancelled { throw CancellationError() }
    }

    private static func run(_ asset: AVAsset, preset: String, range: CMTimeRange, metadata: [AVMetadataItem], to url: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw BestTrimError.exportFailed("this video cannot be exported")
        }
        session.timeRange = range
        session.metadata = CreatorCreditMetadata.videoMetadata(existing: metadata, credit: .current)
        session.shouldOptimizeForNetworkUse = false
        do {
            if #available(iOS 18.0, *) {
                // Stops by itself when the task is cancelled.
                try await session.export(to: url, as: .mov)
            } else {
                session.outputURL = url
                session.outputFileType = .mov
                await withTaskCancellationHandler {
                    await session.export()
                } onCancel: {
                    session.cancelExport()
                }
                if session.status == .cancelled { throw CancellationError() }
                if session.status != .completed {
                    throw BestTrimError.exportFailed(session.error?.localizedDescription ?? "unknown error")
                }
            }
            if Task.isCancelled { throw CancellationError() }
        } catch {
            // A stopped or failed export leaves no part-written file behind.
            try? FileManager.default.removeItem(at: url)
            try stopIfCancelled(error)
            throw error
        }
    }

    // MARK: Date and place

    /// The original's creation date and place: from Photos for Photos videos, else from the file's own
    /// metadata (falling back to the file date).
    static func dateAndPlace(_ video: BestVideoItem, asset: AVAsset) async -> (date: Date?, place: PhotoExporter.PhotosPlace?) {
        if let identifier = video.assetIdentifier,
           let original = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject {
            return (original.creationDate ?? video.date, original.location.map { PhotoExporter.PhotosPlace($0) })
        }
        var date = video.date
        if let item = try? await asset.load(.creationDate), let value = try? await item.load(.dateValue) {
            date = value
        }
        var place: PhotoExporter.PhotosPlace?
        let metadata = (try? await asset.load(.metadata)) ?? []
        let candidates = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .quickTimeMetadataLocationISO6709)
            + AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierLocation)
        for item in candidates {
            guard let text = try? await item.load(.stringValue), let parsed = ClipMetadata.parseISO6709(text) else { continue }
            place = PhotoExporter.PhotosPlace(latitude: parsed.latitude, longitude: parsed.longitude, altitude: parsed.altitude ?? 0)
            break
        }
        return (date, place)
    }

    // MARK: Photos

    /// Adds the files to Photos as NEW videos (one Photos change, read back) with the original's date and
    /// place, into "Clips to Share" where albums are allowed.
    static func addToPhotos(_ files: [URL], date: Date?, place: PhotoExporter.PhotosPlace?) async throws -> ClipSaveResult {
        if !PhotoAccess.canReadOwnAssets {
            guard await PhotoExporter.requestAddOnlyAccess() else { throw PhotoExportError.accessDenied }
        }
        var result = ClipSaveResult(files: files)
        guard !files.isEmpty else { return result }
        let target = await ClipAlbum.target()
        let entries = files.map { url in
            PhotoExporter.BatchEntry(id: url.path, primary: url, alternateRAW: nil, isVideo: true, camera: nil,
                                     captureDate: nil, creationDate: date, place: place)
        }
        let outcome = try await PhotoExporter.addBatch(entries, album: target, willCommit: { _ in })
        for entry in entries {
            switch outcome.checks[entry.id] ?? .notKept(PhotosVerifier.notKeptReason) {
            case .confirmed: result.confirmed += 1
            case .unconfirmed: result.unconfirmed += 1
            case .notKept: result.failed += 1
            }
        }
        result.albumTitle = outcome.albumTitle
        result.line = PhotosWording.result(confirmed: result.confirmed, unconfirmed: result.unconfirmed, failed: result.failed,
                                           album: outcome.albumTitle, albumProblem: outcome.albumProblem,
                                           noun: { $0 == 1 ? "1 clip" : "\($0) clips" })
        return result
    }

    /// A new empty folder for one save's files (temporary; removed when the clip finder closes).
    static func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipsToShare", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Removes every temporary clip folder (never anything else).
    static func removeTemporaryFiles() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipsToShare", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }
}
