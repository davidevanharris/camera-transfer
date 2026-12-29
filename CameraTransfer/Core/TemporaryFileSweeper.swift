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
        "StoryEdits", "ClipsToShare", "QuickShare", "ResultsShare", "DiagnosticsExport", "Sightings",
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
    /// The name an item is moved to before it is removed (in the same folder; a UUID follows). One left behind by
    /// an ended sweep is swept like the item it was.
    static let asidePrefix = ".sweep-"

    /// `afterCheck` (tests): runs between the date check and the move aside, where this run could write the name.
    @discardableResult
    static func sweep(folder: URL = FileManager.default.temporaryDirectory, madeBefore: Date,
                      fileManager: FileManager = .default, afterCheck: (URL) -> Void = { _ in }) -> Report {
        var report = Report()
        let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names {
            let url = folder.appendingPathComponent(name)
            if sharedFolders.contains(name) {
                let children = (try? fileManager.contentsOfDirectory(atPath: url.path)) ?? []
                for child in children {
                    remove(url.appendingPathComponent(child), madeBefore: madeBefore, fileManager: fileManager,
                           afterCheck: afterCheck, report: &report)
                }
            } else if jobFolderPrefixes.contains(where: { name.hasPrefix($0) }) || isOwnedLooseItem(name)
                        || isAside(name) {
                remove(url, madeBefore: madeBefore, fileManager: fileManager, afterCheck: afterCheck, report: &report)
            }
        }
        return report
    }

    static func isAside(_ name: String) -> Bool {
        guard name.hasPrefix(asidePrefix) else { return false }
        return UUID(uuidString: String(name.dropFirst(asidePrefix.count).prefix(36))) != nil
    }

    /// Removes `url` only when nothing in it changed in this run. A few folders reuse fixed names (Photo Edit Pair
    /// Files, the Sightings list, BurstVideos), so this run could write the same name between the check and the
    /// removal: the item is first moved aside, where this run never writes, and checked again there. It is the same
    /// file (same file number and contents date) with nothing inside changed in this run, or it is put back.
    private static func remove(_ url: URL, madeBefore: Date, fileManager: FileManager, afterCheck: (URL) -> Void,
                               report: inout Report) {
        let (newest, bytes) = newestChangeAndSize(of: url, fileManager: fileManager)
        // Unknown date: treated as in use.
        guard let newest, newest < madeBefore, let checked = identity(of: url, fileManager: fileManager) else {
            report.keptFromThisRun += 1
            return
        }
        afterCheck(url)
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent(asidePrefix + UUID().uuidString + "-" + url.lastPathComponent)
        guard (try? fileManager.moveItem(at: url, to: aside)) != nil else {
            report.keptFromThisRun += 1
            return
        }
        // Moving sets the item's own attributes date, so it is judged by its file number and contents date; what
        // is inside is judged as before.
        let unchanged = identity(of: aside, fileManager: fileManager) == checked
            && newestChangeOfContents(of: aside, fileManager: fileManager).map { $0 < madeBefore } == true
        guard unchanged else {
            report.keptFromThisRun += 1
            // Back under its name, unless this run made a new one there meanwhile (then it waits for the next sweep).
            if !fileManager.fileExists(atPath: url.path) { try? fileManager.moveItem(at: aside, to: url) }
            return
        }
        if (try? fileManager.removeItem(at: aside)) != nil {
            report.removedItems += 1
            report.removedBytes += bytes
        }
    }

    private struct Identity: Equatable {
        var fileNumber: UInt64
        var contentsDate: Date
    }

    private static func identity(of url: URL, fileManager: FileManager) -> Identity? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let number = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let date = attributes[.modificationDate] as? Date else { return nil }
        return Identity(fileNumber: number, contentsDate: date)
    }

    /// The latest change of everything inside `url` (not `url`'s own dates), nil when one is unknown. Distant past
    /// for a file or an empty folder.
    private static func newestChangeOfContents(of url: URL, fileManager: FileManager) -> Date? {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .attributeModificationDateKey]
        var newest = Date.distantPast
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                                      errorHandler: { _, _ in true }) else { return newest }
        while let item = enumerator.nextObject() as? URL {
            let found = try? item.resourceValues(forKeys: Set(keys))
            guard let date = [found?.contentModificationDate, found?.attributeModificationDate].compactMap({ $0 }).max() else {
                return nil
            }
            newest = max(newest, date)
        }
        return newest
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
