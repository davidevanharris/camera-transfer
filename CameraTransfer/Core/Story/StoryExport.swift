import Foundation
import AVFoundation
import Photos

// Saving a story edit: a NEW HEVC video (H.264 only if HEVC is not available), at the edit's render size
// (the sources' resolution, at most 4K), dated with the last moment's date, added to Photos through
// PhotoExporter.addBatch (the app's one path that adds files and reads every new item back), into the
// album "Story Edits" when the app may use albums. The originals are only read, never changed or deleted.

enum StoryAlbum {
    static let title = "Story Edits"

    static func target() async -> PhotoAlbums.Target {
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

/// What Save Video says about leaving the app. Wording only.
enum StorySaveWording {
    /// Shown while a save runs: the sheet can't be left, and the video is made only while the app is open.
    static let whileSaving = "Keep the app open until this is done. If you leave the app, the save starts again when you come back. Cancel discards the unfinished file; your edit and versions stay."
    /// Shown while a save that had to start again runs.
    static let restarted = "Saving started again from the beginning: the video can\u{2019}t be made while the app is in the background. Keep the app open until it\u{2019}s done."
}

struct StorySaveResult: Sendable {
    var file: URL
    var line: String
    /// Read back from Photos.
    var confirmed: Bool
    /// Photos did not say it refused the video (with add-only access it cannot be read back, so an
    /// unconfirmed save still counts as kept).
    var kept = true
}

enum StoryExporter {
    /// Pure: the cut list as plain text (for sharing or notes).
    static func cutList(_ plan: StoryPlan, videos: [StoryVideo], entries: [StoryTimelineEntry]) -> String {
        let names = Dictionary(videos.map { ($0.id, $0.item.name) }, uniquingKeysWith: { first, _ in first })
        var lines = ["Story edit: \(plan.summary)", "Length: \(StoryText.length(plan.duration)), \(plan.items.count) moments", ""]
        for (index, item) in plan.items.enumerated() {
            let at = entries.first { $0.itemID == item.candidateID }.map { StoryText.clock($0.start) } ?? "-"
            var line = "\(index + 1). [\(at)] \(names[item.videoID] ?? item.videoID) \(StoryText.clock(item.range.start))\u{2013}\(StoryText.clock(item.range.end))"
            if !item.text.isEmpty { line += " \u{201C}\(StoryText.shorten(item.text, limit: 120))\u{201D}" }
            line += "\n   \(item.reason)"
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// A folder for one save (temporary; cleared when Story Edit closes).
    static func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("StoryEdits", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Removes one save's folder only: an earlier save in the same session (which Share uses) stays.
    static func removeFolder(_ folder: URL?) {
        guard let folder else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    static func removeTemporaryFiles() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("StoryEdits", isDirectory: true))
    }

    /// Creation-date metadata (QuickTime and common keys), which Photos uses as the video's date.
    static func dateMetadata(_ date: Date) -> [AVMetadataItem] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let text = formatter.string(from: date)
        return [AVMetadataIdentifier.quickTimeMetadataCreationDate, .commonIdentifierCreationDate].map { identifier in
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = text as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            return item
        }
    }

    /// Writes the edit to a new .mov file: HEVC, or H.264 when this device cannot write HEVC. Returns
    /// whether HEVC was used.
    @discardableResult
    static func export(_ edit: StoryComposition, date: Date?, to url: URL,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> Bool {
        let presets = AVAssetExportSession.exportPresets(compatibleWith: edit.composition)
        if presets.contains(AVAssetExportPresetHEVCHighestQuality) {
            do {
                try await run(edit, preset: AVAssetExportPresetHEVCHighestQuality, date: date, to: url, progress: progress)
                return true
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try? FileManager.default.removeItem(at: url)
                if Task.isCancelled { throw CancellationError() }
            }
        }
        try await run(edit, preset: AVAssetExportPresetHighestQuality, date: date, to: url, progress: progress)
        return false
    }

    private static func run(_ edit: StoryComposition, preset: String, date: Date?, to url: URL,
                            progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let session = AVAssetExportSession(asset: edit.composition, presetName: preset) else {
            throw BestTrimError.exportFailed("this edit cannot be exported")
        }
        session.videoComposition = edit.videoComposition
        session.audioMix = edit.audioMix
        session.shouldOptimizeForNetworkUse = false
        let items = CreatorCreditMetadata.videoMetadata(existing: date.map(dateMetadata) ?? [], credit: .current)
        if !items.isEmpty { session.metadata = items }
        let poll = Task {
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        defer { poll.cancel() }
        try await withTaskCancellationHandler {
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
        } onCancel: {
            session.cancelExport()
        }
        try Task.checkCancellation()
        progress(1)
    }

    /// Adds the new video to Photos (read back) in "Story Edits" where albums are allowed.
    static func addToPhotos(_ file: URL) async throws -> StorySaveResult {
        if !PhotoAccess.canReadOwnAssets {
            guard await PhotoExporter.requestAddOnlyAccess() else { throw PhotoExportError.accessDenied }
        }
        let target = await StoryAlbum.target()
        let entry = PhotoExporter.BatchEntry(id: file.path, primary: file, alternateRAW: nil, isVideo: true, camera: nil, captureDate: nil)
        let outcome = try await PhotoExporter.addBatch([entry], album: target, willCommit: { _ in })
        var confirmed = 0, unconfirmed = 0, failed = 0
        switch outcome.checks[entry.id] ?? .notKept(PhotosVerifier.notKeptReason) {
        case .confirmed: confirmed = 1
        case .unconfirmed: unconfirmed = 1
        case .notKept: failed = 1
        }
        let line = PhotosWording.result(confirmed: confirmed, unconfirmed: unconfirmed, failed: failed,
                                        album: outcome.albumTitle, albumProblem: outcome.albumProblem,
                                        noun: { $0 == 1 ? "1 story edit" : "\($0) story edits" })
        return StorySaveResult(file: file, line: line, confirmed: confirmed == 1, kept: failed == 0)
    }
}
