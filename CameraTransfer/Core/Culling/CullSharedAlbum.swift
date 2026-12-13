import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers

// Quick add to an iCloud Shared Album, with a caption.
//
// What iOS allows (checked against Apple's documentation):
// - PhotoKit lists shared albums (PHAssetCollectionSubtype.albumCloudShared) but documents no way for an
//   app to create one or add photos to one; `CullSharedAlbumProbe` asks PhotoKit on the device
//   (PHCollection.canPerform(.addContent)) and the app reports the answer instead of assuming it.
// - UIActivity.ActivityType has no constant for "Add to Shared Album", so the app cannot preselect that
//   activity or name it. The supported route is the system share sheet with the photos; the app can only
//   exclude the documented system activities it does not need, so the Shared Album row is near the top.
// - Whether the Shared Album sheet takes a caption from the shared text is not documented. The caption is
//   offered to the share sheet as text and copied to the clipboard, so it can be pasted into the comment.
// The app itself uploads nothing: the system's Photos service does the Shared Album upload.

/// What PhotoKit says about shared albums on this device.
struct CullSharedAlbumProbe: Equatable, Sendable {
    /// Shared albums the app can see (needs read access).
    var sharedAlbums = 0
    /// Of those, how many PhotoKit says an app may add photos to.
    var addable = 0
    var canRead = false

    static func run() -> CullSharedAlbumProbe {
        var probe = CullSharedAlbumProbe()
        let status = PhotoAccess.readWriteStatus()
        probe.canRead = status == .authorized || status == .limited
        guard probe.canRead else { return probe }
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil)
        albums.enumerateObjects { collection, _, _ in
            probe.sharedAlbums += 1
            if collection.canPerform(.addContent) { probe.addable += 1 }
        }
        return probe
    }

    var summary: String {
        guard canRead else {
            return "Without read access the app cannot check the shared albums; it uses the system share sheet either way."
        }
        if sharedAlbums == 0 {
            return "PhotoKit lists no shared albums the app can see (it may hide them); the share sheet still offers \"Add to Shared Album\"."
        }
        if addable == 0 {
            return "PhotoKit lists \(sharedAlbums) shared album(s) and says apps may add to none of them, so the share sheet is the way."
        }
        return "PhotoKit lists \(sharedAlbums) shared album(s) and reports \(addable) as addable; the app still uses the share sheet, the documented route."
    }
}

/// Pure choices for the share sheet.
enum CullSharePlanner {
    /// Documented system activities that are not "Add to Shared Album". Excluding them leaves the Shared
    /// Album row (and other apps' share extensions, which cannot be excluded by a documented constant).
    static let nonAlbumActivities: [UIActivity.ActivityType] = [
        .message, .mail, .print, .copyToPasteboard, .assignToContact, .saveToCameraRoll, .addToReadingList,
        .postToFacebook, .postToTwitter, .postToWeibo, .postToTencentWeibo, .postToFlickr, .postToVimeo,
        .airDrop, .openInIBooks, .markupAsPDF
    ]

    static func excludedActivities(onlySharedAlbum: Bool) -> [UIActivity.ActivityType] {
        onlySharedAlbum ? nonAlbumActivities : []
    }

    /// The caption as it is shared and copied (trimmed; nil when empty).
    static func caption(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// File name for an exported photo: the original stem with the extension of the data actually
    /// exported ("IMG_0001.HEIC" edited to JPEG becomes "IMG_0001.jpeg"). Unique within `used`.
    static func fileName(original: String, dataExtension: String?, used: inout Set<String>) -> String {
        let stem = (original as NSString).deletingPathExtension
        let ext = dataExtension ?? (original as NSString).pathExtension
        let base = stem.isEmpty ? "Photo" : stem
        var name = ext.isEmpty ? base : "\(base).\(ext)"
        var counter = 2
        while used.contains(name.lowercased()) {
            name = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
            counter += 1
        }
        used.insert(name.lowercased())
        return name
    }

    /// Which file of a card shot to share: the JPEG / HEIF (Shared Albums take photos, not RAW files);
    /// the RAW only when there is nothing else.
    static func shareFile(for item: CullItem) -> CullFileRef? {
        item.files.first { $0.role == .jpeg } ?? item.files.first
    }
}

/// Copies the chosen photos to a temporary folder for the share sheet (the sheet gets plain files).
enum CullShareExport {
    struct Result: Sendable {
        var folder: URL
        var files: [URL] = []
        var failures: [String] = []
    }

    static func prepare(_ items: [CullItem], allowNetwork: Bool) async -> Result {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Share-\(UUID().uuidString)", isDirectory: true)
        var result = Result(folder: folder)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            result.failures.append(error.localizedDescription)
            return result
        }
        var used = Set<String>()
        for item in items {
            if let identifier = item.assetIdentifier {
                guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                    result.failures.append("\(item.name): no longer in Photos")
                    continue
                }
                let original = PHAssetResource.assetResources(for: asset).first { $0.type == .photo }?.originalFilename ?? item.name
                guard let data = await imageData(asset, allowNetwork: allowNetwork) else {
                    result.failures.append("\(item.name): not on this device")
                    continue
                }
                let ext = data.uti.flatMap { UTType($0)?.preferredFilenameExtension }
                let url = folder.appendingPathComponent(CullSharePlanner.fileName(original: original, dataExtension: ext, used: &used))
                do {
                    try data.data.write(to: url)
                    result.files.append(url)
                } catch {
                    result.failures.append("\(item.name): \(error.localizedDescription)")
                }
            } else if let file = CullSharePlanner.shareFile(for: item) {
                let url = folder.appendingPathComponent(CullSharePlanner.fileName(original: file.filename, dataExtension: nil, used: &used))
                do {
                    try FileManager.default.copyItem(at: file.url, to: url)
                    result.files.append(url)
                } catch {
                    result.failures.append("\(item.name): \(error.localizedDescription)")
                }
            }
        }
        return result
    }

    private struct ImageData: @unchecked Sendable {
        var data: Data
        var uti: String?
    }

    /// The photo as Photos shows it (edits included), at full size. Downloads from iCloud only when the
    /// user allowed it in Settings (then Photos downloads it, not this app).
    private static func imageData(_ asset: PHAsset, allowNetwork: Bool) async -> ImageData? {
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowNetwork
        options.isSynchronous = false
        return await withCheckedContinuation { (continuation: CheckedContinuation<ImageData?, Never>) in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, uti, _, _ in
                continuation.resume(returning: data.map { ImageData(data: $0, uti: uti) })
            }
        }
    }
}
