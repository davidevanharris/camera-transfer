import Foundation

/// Removes, at launch, the temporary files an earlier run of the app left behind because it ended (crash, closed
/// by iOS, out of memory) in the middle of a save, share, render or model preparation. Each of those removes its
/// own files when it finishes, fails or is stopped; only an ended app leaves them, and iOS empties the temporary
/// folder rarely, so they could hold gigabytes on a full device.
///
/// Only names this app makes are touched (the list below), only in the app's own temporary folder, and only
/// what was last changed before this run began: nothing a running save, share or render of this run uses is
/// removed. Imports never stage here (Application Support, `ImportPaths.staging`, handled by
/// `ImportStagingJanitor`), and nothing here can be resumed by a later run.
enum TemporaryFileSweeper {
    /// One folder per job, named with this prefix and a UUID.
    static let jobFolderPrefixes = [
        "CullImport-",      // Cull keepers to Photos (CullActions)
        "RawPairing-",      // RAW pairing to Photos (RawPairingExecutor)
        "EditorPicked-",    // a file picked into the video editor (EditorBrowserView)
        "Composite-",       // group composite (GroupCompositeView)
        "missing-",         // missing photos list (MissingPhotosView)
        "Share-",           // Best Photos share (CullShareExport)
    ]

    /// Folders that hold one subfolder or file per job; their contents are swept, the folder stays.
    static let sharedFolders = [
        "LivePhotos", "BurstVideos", "LivePhotoKey", "Photo Edit Exports", "Photo Edit Pair Files", "ShareFlow",
        "StoryEdits", "ClipsToShare", "QuickShare", "ResultsShare", "ImportShare", "DiagnosticsExport", "Sightings",
        "PhotosResourceRead",
    ]

    /// A loose file or folder at the top of the temporary folder that this app makes.
    static func isOwnedLooseItem(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        let stem = (name as NSString).deletingPathExtension
        // A Core ML model compiled for the species or animal model, when the app ended before it was moved to
        // Application Support (MLModel.compileModel writes it here; hundreds of MB).
        if ext == "mlmodelc" { return true }
        // A Best Parts trim (BestOfDayTrim): "<UUID>.mov".
        if ext == "mov", UUID(uuidString: stem) != nil { return true }
        // The Cull decisions list for the share sheet (CullActionsView).
        if name.hasPrefix("Cull decisions "), ext == "csv" { return true }
        return false
    }

    struct Report: Equatable {
        var removedItems = 0
        var removedBytes: Int64 = 0
        /// Owned items changed during this run (in use), left alone.
        var keptFromThisRun = 0
    }

    /// Sweeps `folder` (the app's temporary folder). `madeBefore`: when this run began; anything changed at or
    /// after it belongs to this run and stays.
    @discardableResult
    static func sweep(folder: URL = FileManager.default.temporaryDirectory, madeBefore: Date,
                      fileManager: FileManager = .default) -> Report {
        var report = Report()
        let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names {
            let url = folder.appendingPathComponent(name)
            if sharedFolders.contains(name) {
                let children = (try? fileManager.contentsOfDirectory(atPath: url.path)) ?? []
                for child in children {
                    remove(url.appendingPathComponent(child), madeBefore: madeBefore, fileManager: fileManager, report: &report)
                }
            } else if jobFolderPrefixes.contains(where: { name.hasPrefix($0) }) || isOwnedLooseItem(name) {
                remove(url, madeBefore: madeBefore, fileManager: fileManager, report: &report)
            }
        }
        return report
    }

    private static func remove(_ url: URL, madeBefore: Date, fileManager: FileManager, report: inout Report) {
        let (newest, bytes) = newestChangeAndSize(of: url, fileManager: fileManager)
        // Unknown date: treated as in use.
        guard let newest, newest < madeBefore else {
            report.keptFromThisRun += 1
            return
        }
        if (try? fileManager.removeItem(at: url)) != nil {
            report.removedItems += 1
            report.removedBytes += bytes
        }
    }

    /// The latest change of `url` and everything inside it, and the bytes it takes. A change is the later of the
    /// contents date and the attributes date: a copy or move keeps the contents date of the original but always
    /// sets the attributes date, so a file copied in during this run counts as this run's.
    static func newestChangeAndSize(of url: URL, fileManager: FileManager = .default) -> (Date?, Int64) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .attributeModificationDateKey,
                                      .totalFileAllocatedSizeKey, .fileSizeKey]
        func values(_ item: URL) -> (Date?, Int64) {
            let found = try? item.resourceValues(forKeys: Set(keys))
            let dates = [found?.contentModificationDate, found?.attributeModificationDate].compactMap { $0 }
            return (dates.max(), Int64(found?.totalFileAllocatedSize ?? found?.fileSize ?? 0))
        }
        var (newest, bytes) = values(url)
        guard newest != nil else { return (nil, 0) }
        if let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) {
            while let item = enumerator.nextObject() as? URL {
                let (date, size) = values(item)
                guard let date else { return (nil, bytes) }
                if date > newest! { newest = date }
                bytes += size
            }
        }
        return (newest, bytes)
    }
}
