import Foundation

// Glue between the card tools' logic (SafeToFormat, VerifiedBackup, CardNaming) and the screens:
// listing every file of a card, remembering backup folders, and building the checker's copy sources.

/// Every file a card holds (not only photos), for "Safe to format?" and backups.
enum CardFileLister {
    /// Regular files below `root`, hidden system files left out (".Spotlight-V100", ".Trashes", "._x").
    static func allFiles(root: URL, isCancelled: () -> Bool = { false }) -> [CardFileEntry] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return []
        }
        var result: [CardFileEntry] = []
        for case let url as URL in enumerator {
            if isCancelled() { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let path = CardImport.relativePath(of: url, root: root)
            result.append(CardFileEntry(id: path, relativePath: path, filename: url.lastPathComponent,
                                        size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate))
        }
        return result.sorted { $0.relativePath < $1.relativePath }
    }

    /// The file's URL on the mounted card.
    static func url(for entry: CardFileEntry, root: URL) -> URL {
        var url = root
        for component in entry.relativePath.split(separator: "/") { url.appendPathComponent(String(component)) }
        return url
    }

    /// Uses the importer's dates for files it listed (the duplicate matchers need capture times).
    static func merge(_ entries: [CardFileEntry], with items: [ImportItem]) -> [CardFileEntry] {
        let byPath = Dictionary(items.map { ($0.relativePath.uppercased(), $0) }, uniquingKeysWith: { first, _ in first })
        return entries.map { entry in
            guard let item = byPath[entry.relativePath.uppercased()] else { return entry }
            var merged = entry
            merged.captureDate = item.captureDate
            merged.pixelWidth = item.pixelWidth
            merged.pixelHeight = item.pixelHeight
            if merged.modified == nil { merged.modified = item.modified }
            return merged
        }
    }
}

/// Backup folders the user chose (security-scoped bookmarks), so "Safe to format?" can count copies
/// on those drives. Stored on this device only.
final class BackupFolderStore: @unchecked Sendable {
    static let shared = BackupFolderStore(defaults: .standard)
    static let key = "verifiedBackupFolders"
    static let limit = 10

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    private var bookmarks: [Data] {
        get { defaults.array(forKey: BackupFolderStore.key) as? [Data] ?? [] }
        set { defaults.set(newValue, forKey: BackupFolderStore.key) }
    }

    /// Remembers a folder (newest first; the same folder once).
    func remember(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        var list = bookmarks.filter { existing in
            var stale = false
            let resolved = try? URL(resolvingBookmarkData: existing, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
            return resolved?.standardizedFileURL != url.standardizedFileURL
        }
        list.insert(data, at: 0)
        bookmarks = Array(list.prefix(BackupFolderStore.limit))
    }

    /// The remembered folders that can still be found (a drive that is not connected is skipped).
    func folders() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return bookmarks.compactMap { data in
            var stale = false
            return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        }
    }
}

/// Builds the copy sources "Safe to format?" consults on this device.
enum SafeToFormatSources {
    /// Photos (importer ledger, checked against the library now), the library index (for the "why
    /// not" text only), the app's own folder and every remembered backup drive that is connected.
    /// Returns the providers and the backup folders whose security scope was opened (close them with
    /// `stopAccessing`).
    static func make(appFolder: URL?, backupFolders: [URL]) -> (providers: [VerifiedCopyProvider], opened: [URL]) {
        var providers: [VerifiedCopyProvider] = []
        let entries = ImportLedger.shared.entries()
        let assetIDs = entries.compactMap(\.assetIdentifier)
        providers.append(PhotosLedgerCopyProvider(entries: entries, existingAssetIDs: PhotosAssetPresence.existing(assetIDs)))
        let records = LibraryIndexStore.shared.records()
        if !records.isEmpty { providers.append(PhotosIndexCopyProvider(records: records)) }
        if let appFolder {
            providers.append(FolderCopyProvider(files: FolderCopyProvider.listFiles(root: appFolder), location: .appLibraryFolder))
        }
        var opened: [URL] = []
        let fileSystem = LocalBackupFileSystem()
        for folder in backupFolders {
            if folder.startAccessingSecurityScopedResource() { opened.append(folder) }
            // The chosen folder holds one folder per backed-up card (each with its manifest).
            let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                                         options: [.skipsHiddenFiles])) ?? []
            for root in [folder] + children {
                if let manifest = BackupManifest.load(root: root, fileSystem: fileSystem) {
                    providers.append(BackupManifestCopyProvider(manifest: manifest, root: root, fileSystem: fileSystem))
                }
            }
        }
        return (providers, opened)
    }

    static func stopAccessing(_ opened: [URL]) {
        for url in opened { url.stopAccessingSecurityScopedResource() }
    }
}

/// Words for the "Safe to format?" verdict. Never says safe unless every checked file was verified,
/// and says plainly what was not checked.
enum SafeToFormatWording {
    /// - Parameter coversWholeCard: every file on the card was listed (a card read through Files);
    ///   false when only photos and videos could be listed (a card or camera read directly).
    static func headline(_ report: SafeToFormatReport, coversWholeCard: Bool) -> String {
        switch report.verdict {
        case .nothingChecked: return "Nothing was checked"
        case .notSafe: return "Not safe to format"
        case .safe: return coversWholeCard ? "Safe to format" : "Every photo and video has a verified copy"
        }
    }

    static func explanation(_ report: SafeToFormatReport, coversWholeCard: Bool) -> String {
        switch report.verdict {
        case .nothingChecked:
            return "No files were found to check, so this makes no claim about the card."
        case .notSafe:
            let n = report.unverified.count
            return "\(n) \(n == 1 ? "file has" : "files have") no verified copy (\(ImportFormat.bytes(report.unverifiedBytes))). Formatting the card would lose \(n == 1 ? "it" : "them")."
        case .safe:
            if coversWholeCard {
                return "All \(report.totalFiles) files on the card have a verified copy."
            }
            return "All \(report.totalFiles) photos and videos have a verified copy. Other files on the card (settings, sidecar files) can't be read this way and were not checked: to check them too, open the card with Browse Files."
        }
    }

    /// Why one file is not verified, in a few words.
    static func reason(_ status: SafeToFormatFileStatus) -> String {
        guard let best = status.best else { return "No copy found" }
        return "\(best.location.label): \(best.strength.label)"
    }
}
