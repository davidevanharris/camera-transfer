import Foundation

// Glue between the card tools' logic (SafeToFormat, VerifiedBackup, CardNaming) and the screens:
// listing every file of a card, remembering backup folders, and building the checker's copy sources.

/// Every file a card holds (not only photos), for "Safe to format?" and backups.
enum CardFileLister {
    /// Regular files below `root`, hidden system files left out (".Spotlight-V100", ".Trashes", "._x").
    /// Every folder that can hold photos is included (the `_Rejected` folder culling creates, and
    /// folders outside DCIM).
    static func allFiles(root: URL, isCancelled: () -> Bool = { false }) -> [CardFileEntry] {
        listAll(root: root, isCancelled: isCancelled).entries
    }

    /// `allFiles` plus how many entries could not be read: a listing with problems is not complete,
    /// so no verdict about the whole card may be given from it (finding 10).
    static func listAll(root: URL, isCancelled: () -> Bool = { false }) -> (entries: [CardFileEntry], problems: Int) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var problems = 0
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                              errorHandler: { _, _ in
                                                                  problems += 1
                                                                  return true
                                                              }) else {
            return ([], 1)
        }
        var result: [CardFileEntry] = []
        for case let url as URL in enumerator {
            if isCancelled() { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else {
                problems += 1
                continue
            }
            guard values.isRegularFile == true else { continue }
            let path = CardImport.relativePath(of: url, root: root)
            result.append(CardFileEntry(id: path, relativePath: path, filename: url.lastPathComponent,
                                        size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate))
        }
        return (result.sorted { $0.relativePath < $1.relativePath }, problems)
    }

    /// The file's URL on the mounted card (also when the picked folder is the DCIM folder itself, whose
    /// paths start with "DCIM/" like the card's; finding 9).
    static func url(for entry: CardFileEntry, root: URL) -> URL? {
        CardImport.url(forRelativePath: entry.relativePath, root: root)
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
/// Whether the card list a "Safe to format?" check gets is only part of the card.
enum SafeToFormatListing {
    /// Cut short (a camera that listed only part of its files in time), or still being listed: never
    /// called safe (audit finding 8).
    static func isPartial(incompletePercent: Int?, stillListing: Bool) -> Bool {
        incompletePercent != nil || stillListing
    }
}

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
/// and says plainly what was not checked. The card's state has two words everywhere (Done screen, Done
/// notification, this check): "Keep the card: …" until every file is verified.
enum SafeToFormatWording {
    /// One file added to Photos by an import that cannot be re-checked now (add-only access).
    static let verifiedCantRecheck = "Verified when imported. Can\u{2019}t re-check now: this app can only add to Photos."
    static let addedCantRecheck = "Added to Photos when imported. Can\u{2019}t check now: this app can only add to Photos."
    /// The button that fixes it (opens iOS Settings).
    static let allowFullAccess = "Allow Full Access\u{2026}"

    private static func files(_ n: Int) -> String { n == 1 ? "1 file" : "\(n.formatted()) files" }

    /// - Parameter coversWholeCard: every file on the card was listed (a card read through Files);
    ///   false when only photos and videos could be listed (a card or camera read directly).
    static func headline(_ report: SafeToFormatReport, coversWholeCard: Bool) -> String {
        switch report.verdict {
        // Never an unconditional "safe to format" (DESIGN-RULES 5): say what was verified.
        case .nothingChecked: return "Nothing was checked"
        case .notSafe:
            let n = report.unverified.count
            if n == 0 && report.listingProblems > 0 {
                return "Keep the card: \(report.listingProblems) could not be read"
            }
            if report.onlyNeedsPhotosAccess {
                // Neither "safe" nor "would lose them": the copies are in Photos, unseen.
                return report.cantRecheck.allSatisfy(\.verifiedAtImport) ? "Copied and verified when imported"
                                                                          : "Added to Photos when imported"
            }
            return "Keep the card: \(files(n)) without a verified copy"
        case .safe:
            guard coversWholeCard else { return "Every listed photo and video has a verified copy" }
            let inTwo = !report.files.isEmpty && report.files.allSatisfy { $0.verifiedLocations.count >= 2 }
            if report.totalFiles == 1 {
                return inTwo ? "The 1 original is verified in two places" : "The 1 original has a verified copy"
            }
            return inTwo ? "All \(report.totalFiles.formatted()) originals verified in two places"
                         : "All \(report.totalFiles.formatted()) originals have a verified copy"
        }
    }

    static func explanation(_ report: SafeToFormatReport, coversWholeCard: Bool) -> String {
        switch report.verdict {
        case .nothingChecked:
            return "No files were found to check, so this makes no claim about the card."
        case .notSafe:
            let n = report.unverified.count
            if n == 0 && report.listingProblems > 0 {
                let m = report.listingProblems
                return "\(m.formatted()) \(m == 1 ? "item" : "items") on the card could not be read, so the card is not called safe to format."
            }
            let k = report.cantRecheck.count
            if report.onlyNeedsPhotosAccess {
                if report.cantRecheck.allSatisfy(\.verifiedAtImport) {
                    return "This app can only add to Photos, so it can\u{2019}t look for the \(files(k)) now. To re-check now, allow full access to Photos."
                }
                return "This app can only add to Photos, so it couldn\u{2019}t confirm the \(files(k)) and can\u{2019}t look for them now. Keep the card until you check: allow full access to Photos."
            }
            let strict = report.withoutRecord
            let m = strict.count
            let bytes = strict.reduce(Int64(0)) { $0 + $1.file.size }
            let lose = "\(m.formatted()) \(m == 1 ? "file has" : "files have") no verified copy (\(ImportFormat.bytes(bytes))). Formatting the card would lose \(m == 1 ? "it" : "them")."
            guard k > 0 else { return lose }
            return lose + " \(k.formatted()) more \(k == 1 ? "was" : "were") added to Photos when imported; this app can only add to Photos, so it can\u{2019}t check \(k == 1 ? "it" : "them") now."
        case .safe:
            if coversWholeCard {
                let places = CopyLocation.allCases.filter { report.count(in: $0) > 0 }.map(\.label)
                let whereText = places.isEmpty ? "" : " Copies were found in " + places.joined(separator: ", ") + "."
                return "Every file on the card, including files from earlier imports, was compared with a copy it has.\(whereText) This app never formats your card."
            }
            return (report.totalFiles == 1 ? "The 1 photo or video listed has a verified copy." : "All \(report.totalFiles.formatted()) photos and videos listed have a verified copy.") + " Not checked: shots culling moved to the _Rejected folder, and other files on the card (settings, sidecar files). This is not a verdict on the whole card: to check every file, open the card with Browse Files."
        }
    }

    /// "Share Report…": a plain-text summary of what is on screen (the card's name, counts, and the
    /// files without a verified copy with their reasons). No Photos identifiers, no folders outside
    /// the card.
    static func shareText(_ report: SafeToFormatReport, cardName: String, coversWholeCard: Bool) -> String {
        var lines = ["Check Before Formatting: \(cardName)",
                     report.checkedAt.formatted(date: .abbreviated, time: .shortened),
                     "",
                     headline(report, coversWholeCard: coversWholeCard),
                     explanation(report, coversWholeCard: coversWholeCard),
                     ""]
        lines.append("Files checked: \(report.totalFiles)")
        lines.append("With a verified copy: \(report.verifiedCount)")
        for location in CopyLocation.allCases where report.count(in: location) > 0 {
            lines.append("In \(location.label): \(report.count(in: location))")
        }
        if !report.ignored.isEmpty { lines.append("Not checked (system files): \(report.ignored.count)") }
        if !report.hashFailures.isEmpty { lines.append("Couldn\u{2019}t be read: \(report.hashFailures.count)") }
        if report.listingProblems > 0 { lines.append("Items on the card that could not be read: \(report.listingProblems)") }
        if !report.unverified.isEmpty {
            lines.append("")
            lines.append("Without a verified copy (\(report.unverified.count)):")
            for status in report.unverified {
                lines.append("\(status.file.relativePath) (\(ImportFormat.bytes(status.file.size))): \(reason(status))")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Whether the result offers "Allow Full Access…": some file could be checked with read access.
    static func offersFullAccess(_ report: SafeToFormatReport) -> Bool { !report.cantRecheck.isEmpty }

    /// Why one file is not verified, in a few words (never a Photos identifier).
    static func reason(_ status: SafeToFormatFileStatus) -> String {
        if status.cantRecheckInPhotos {
            return status.verifiedAtImport ? verifiedCantRecheck : addedCantRecheck
        }
        guard let best = status.best else { return "No copy found" }
        return "\(best.location.label): \(best.strength.label)"
    }
}
