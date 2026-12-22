import Foundation
import Photos

// "Safe to format" report: for every file on a card, is there a verified copy somewhere else?
// The verdict is "safe" only when every checked file has at least one copy whose evidence counts as
// verified under the policy. Anything unknown, unmatched or only loosely matched makes it "not safe".

/// One file on the card. Include every file the user would lose (sidecars too), not only media.
struct CardFileEntry: Identifiable, Hashable, Sendable {
    var id: String
    var relativePath: String
    var filename: String
    var size: Int64
    /// Naive camera-clock capture time (see `CaptureTime`), when known.
    var captureDate: Date?
    var modified: Date?
    var pixelWidth: Int?
    var pixelHeight: Int?

    init(id: String, relativePath: String, filename: String, size: Int64, captureDate: Date? = nil,
         modified: Date? = nil, pixelWidth: Int? = nil, pixelHeight: Int? = nil) {
        self.id = id
        self.relativePath = relativePath
        self.filename = filename
        self.size = size
        self.captureDate = captureDate
        self.modified = modified
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    init(_ item: ImportItem) {
        self.init(id: item.id, relativePath: item.relativePath, filename: item.filename, size: item.size,
                  captureDate: item.captureDate, modified: item.modified,
                  pixelWidth: item.pixelWidth, pixelHeight: item.pixelHeight)
    }

    var identity: ContentIdentity {
        ContentIdentity(filename: filename, size: size, captureDate: captureDate, path: relativePath, modified: modified)
    }

    /// An `ImportItem` view of the file, so the importer's matchers can be reused.
    var importItem: ImportItem {
        var item = ImportItem(id: id, filename: filename, relativePath: relativePath,
                              kind: ImportMediaKind.classify(filename) ?? .photo, size: size,
                              captureDate: captureDate, modified: modified)
        item.pixelWidth = pixelWidth
        item.pixelHeight = pixelHeight
        return item
    }
}

/// Where a copy is.
enum CopyLocation: String, Codable, CaseIterable, Sendable {
    case photosLibrary
    case appLibraryFolder
    case backup

    var label: String {
        switch self {
        case .photosLibrary: return "Photos"
        case .appLibraryFolder: return "App folder"
        case .backup: return "Backup drive"
        }
    }
}

/// How strong the evidence for a copy is, strongest first.
enum CopyEvidenceStrength: Int, Codable, Comparable, Sendable {
    /// The card file's SHA-256 equals the copy's (hashed now, or recorded by a verified backup whose
    /// file is still present with the recorded size).
    case checksumMatch = 0
    /// Imported by this app's importer (staged copy size-checked, Photos confirmed the asset) and that
    /// asset still exists in Photos now.
    case photosImportConfirmed = 1
    /// File name, size and capture time match, but the content was not compared.
    case metadataMatch = 2
    /// Recorded somewhere, but the copy could not be found now (asset deleted, backup file missing).
    case recordedButMissing = 3
    /// Added to Photos, but never read back (add-only access, or found by existence, name or time).
    case notConfirmed = 4
    /// Added to Photos by an import of this app, but this app cannot look into Photos now (add-only
    /// access), so the copy can be neither found nor missed. Never a verified copy; it is not called
    /// "no longer there" either.
    case addedCantRecheck = 5

    /// Strongest first. A copy that cannot be re-checked ranks above one known to be missing, so the
    /// "why not" text never says "no longer there" for it.
    private var rank: Int {
        switch self {
        case .checksumMatch: return 0
        case .photosImportConfirmed: return 1
        case .metadataMatch: return 2
        case .addedCantRecheck: return 3
        case .recordedButMissing: return 4
        case .notConfirmed: return 5
        }
    }

    static func < (lhs: CopyEvidenceStrength, rhs: CopyEvidenceStrength) -> Bool { lhs.rank < rhs.rank }

    var label: String {
        switch self {
        case .checksumMatch: return "Checksum matches"
        case .photosImportConfirmed: return "Imported and still in Photos"
        case .metadataMatch: return "Same name, size and time (content not compared)"
        case .recordedButMissing: return "Recorded, but the copy is no longer there"
        case .notConfirmed: return "Added to Photos, but not confirmed"
        case .addedCantRecheck: return "Added when imported. Can\u{2019}t check now: this app can only add to Photos."
        }
    }
}

struct CopyEvidence: Equatable, Sendable {
    var location: CopyLocation
    var strength: CopyEvidenceStrength
    /// Human-readable detail (path on the drive...). Never a Photos identifier.
    var detail: String
    /// `addedCantRecheck` only: Photos confirmed the copy when it was imported (read back then).
    var verifiedAtImport = false
}

/// Which evidence counts as a verified copy.
struct SafeToFormatPolicy: Equatable, Sendable {
    var accepted: Set<CopyEvidenceStrength> = [.checksumMatch, .photosImportConfirmed]

    func isVerified(_ evidence: CopyEvidence) -> Bool { accepted.contains(evidence.strength) }

    /// Only checksum matches count (the strictest setting).
    static let checksumOnly = SafeToFormatPolicy(accepted: [.checksumMatch])
}

/// A source of copies. `cardSHA256` is the card file's hash when the checker computed one.
protocol VerifiedCopyProvider {
    func evidence(for file: CardFileEntry, cardSHA256: String?) -> [CopyEvidence]
}

// MARK: - Providers

/// Photos: importer ledger entries whose asset still exists. With `existingAssetIDs == nil` (the app
/// cannot read the library, e.g. add-only access) nothing from the ledger counts as present: an entry
/// with a Photos identifier is `addedCantRecheck` (never verified, never called missing either).
struct PhotosLedgerCopyProvider: VerifiedCopyProvider {
    private let index: [String: [ImportLedger.Entry]]
    /// RAW sizes recorded for more than one file: name and size cannot tell those files apart.
    private let sharedRAWSizes: Set<Int64>
    let existingAssetIDs: Set<String>?

    init(entries: [ImportLedger.Entry], existingAssetIDs: Set<String>?) {
        let photos = entries.filter { $0.destination == .photos }
        index = Dictionary(grouping: photos, by: { $0.identity.bucket })
        var namesBySize: [Int64: Set<String>] = [:]
        for entry in photos where ImportMediaKind.classify(entry.identity.filename) == .raw {
            namesBySize[entry.identity.size, default: []].insert(entry.identity.filename)
        }
        sharedRAWSizes = Set(namesBySize.filter { $0.value.count > 1 }.keys)
        self.existingAssetIDs = existingAssetIDs
    }

    /// A ledger entry stands for this card file (finding 11): with both checksums, they must be
    /// equal; otherwise name, size and the exact capture second (no time-zone hour shifts: both
    /// were read by this app from the same file) must match, and a RAW whose size other RAWs share
    /// (uncompressed RAWs) needs the checksums.
    static func sameFile(_ entry: ImportLedger.Entry, _ file: CardFileEntry, cardSHA256: String?, sharedRAWSizes: Set<Int64>) -> Bool {
        let identity = file.identity
        guard entry.identity.filename == identity.filename, entry.identity.size == identity.size else { return false }
        if let cardSHA256, let recorded = entry.sha256 { return cardSHA256 == recorded }
        if ImportMediaKind.classify(file.filename) == .raw && sharedRAWSizes.contains(file.size) { return false }
        if let lhs = entry.identity.captureSecond, let rhs = identity.captureSecond { return abs(lhs - rhs) <= 1 }
        if let lhsPath = entry.identity.path, lhsPath == identity.path,
           let lhs = entry.identity.modifiedSecond, let rhs = identity.modifiedSecond {
            return abs(lhs - rhs) <= 2
        }
        return false
    }

    func evidence(for file: CardFileEntry, cardSHA256: String?) -> [CopyEvidence] {
        let matches = (index[file.identity.bucket] ?? []).filter {
            PhotosLedgerCopyProvider.sameFile($0, file, cardSHA256: cardSHA256, sharedRAWSizes: sharedRAWSizes)
        }
        return matches.map { entry in
            guard let asset = entry.assetIdentifier else {
                return CopyEvidence(location: .photosLibrary, strength: .recordedButMissing,
                                    detail: "Imported, but no Photos item was recorded")
            }
            guard let existing = existingAssetIDs else {
                // This app cannot look into Photos now (add-only access): the copy can be neither
                // found nor missed. Not verified, exactly as strict as before; only the words differ.
                return CopyEvidence(location: .photosLibrary, strength: .addedCantRecheck,
                                    detail: "Added to Photos when imported", verifiedAtImport: entry.confirmed == true)
            }
            guard existing.contains(asset) else {
                return CopyEvidence(location: .photosLibrary, strength: .recordedButMissing,
                                    detail: "Imported, but the photo is no longer in Photos")
            }
            if entry.destination == .photos && entry.confirmed == false {
                // Sent with add-only access, or found in Photos by existence, name or time only:
                // never read back (with its RAW), so not a verified copy.
                return CopyEvidence(location: .photosLibrary, strength: .notConfirmed,
                                    detail: "Added to Photos, but the app could not confirm the copy")
            }
            let compared = cardSHA256 != nil && entry.sha256 != nil
            return CopyEvidence(location: .photosLibrary, strength: compared ? .checksumMatch : .photosImportConfirmed,
                                detail: "In Photos")
        }
    }
}

/// Photos: the on-device library index (name, capture time and dimensions only).
struct PhotosIndexCopyProvider: VerifiedCopyProvider {
    private let byName: [String: [LibraryAssetRecord]]

    init(records: [LibraryAssetRecord]) {
        var map: [String: [LibraryAssetRecord]] = [:]
        for record in records {
            for name in Set(record.filenames) { map[name, default: []].append(record) }
        }
        byName = map
    }

    func evidence(for file: CardFileEntry, cardSHA256: String?) -> [CopyEvidence] {
        let name = file.filename.uppercased()
        let item = file.importItem
        return (byName[name] ?? [])
            .filter { LibraryIndexProvider.matches($0, item: item, name: name) }
            .map { CopyEvidence(location: .photosLibrary, strength: .metadataMatch, detail: "Photos item \($0.id)") }
    }
}

/// A file in the app's folder or on a backup drive that can be hashed.
struct HashableCopyFile: Hashable, Sendable {
    var url: URL
    var size: Int64
}

/// The app's library folder: candidates of the same size are hashed (lazily, cached) and compared with
/// the card file's hash, so renamed copies are found too. Without a card hash only name + size match.
final class FolderCopyProvider: VerifiedCopyProvider {
    let location: CopyLocation
    private let bySize: [Int64: [HashableCopyFile]]
    private let hasher: (URL) -> String?
    private var cache: [URL: String] = [:]

    init(files: [HashableCopyFile], location: CopyLocation = .appLibraryFolder, hasher: @escaping (URL) -> String?) {
        self.location = location
        bySize = Dictionary(grouping: files, by: \.size)
        self.hasher = hasher
    }

    /// Hashes with the real file system.
    convenience init(files: [HashableCopyFile], location: CopyLocation = .appLibraryFolder,
                     fileSystem: BackupFileSystem = LocalBackupFileSystem()) {
        self.init(files: files, location: location, hasher: { url in
            (try? FileChecksum.sha256(of: url, fileSystem: fileSystem))?.hex
        })
    }

    /// Every regular file below `root` (e.g. `LibraryStore.shared.documentsURL`).
    static func listFiles(root: URL) -> [HashableCopyFile] {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                              options: [.skipsHiddenFiles]) else { return [] }
        var result: [HashableCopyFile] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            result.append(HashableCopyFile(url: url, size: Int64(values.fileSize ?? 0)))
        }
        return result
    }

    func evidence(for file: CardFileEntry, cardSHA256: String?) -> [CopyEvidence] {
        let candidates = bySize[file.size] ?? []
        guard let cardSHA256 else {
            return candidates
                .filter { $0.url.lastPathComponent.uppercased() == file.filename.uppercased() }
                .map { CopyEvidence(location: location, strength: .metadataMatch, detail: $0.url.lastPathComponent) }
        }
        var result: [CopyEvidence] = []
        for candidate in candidates {
            let hash: String?
            if let cached = cache[candidate.url] {
                hash = cached
            } else {
                hash = hasher(candidate.url)
                if let hash { cache[candidate.url] = hash }
            }
            if hash == cardSHA256 {
                result.append(CopyEvidence(location: location, strength: .checksumMatch, detail: candidate.url.lastPathComponent))
            }
        }
        return result
    }
}

/// A verified backup's manifest. A copy counts only when its file is still on the drive with the
/// recorded size (`presentSize`), and, with a card hash, when the hashes are equal.
struct BackupManifestCopyProvider: VerifiedCopyProvider {
    private let bySize: [Int64: [BackupManifest.Entry]]
    private let presentSize: (String) -> Int64?

    /// `presentSize(relativePath)` returns the size of the file on the drive now, or nil when missing.
    init(manifest: BackupManifest, presentSize: @escaping (String) -> Int64?) {
        bySize = Dictionary(grouping: manifest.entries, by: \.size)
        self.presentSize = presentSize
    }

    /// Checks presence on the drive at `root`.
    init(manifest: BackupManifest, root: URL, fileSystem: BackupFileSystem = LocalBackupFileSystem()) {
        self.init(manifest: manifest, presentSize: { path in
            fileSystem.size(of: BackupPaths.url(root: root, relativePath: path))
        })
    }

    func evidence(for file: CardFileEntry, cardSHA256: String?) -> [CopyEvidence] {
        let candidates = bySize[file.size] ?? []
        var result: [CopyEvidence] = []
        for entry in candidates {
            let sameContent: Bool
            if let cardSHA256 {
                sameContent = entry.sha256 == cardSHA256
            } else {
                // Without a card hash: name and (when both known) capture time.
                guard entry.sourceFilename.uppercased() == file.filename.uppercased() else { continue }
                if let identity = entry.identity, !identity.matches(file.identity) { continue }
                let present = presentSize(entry.relativePath) == entry.size
                result.append(CopyEvidence(location: .backup, strength: present ? .metadataMatch : .recordedButMissing,
                                           detail: entry.relativePath))
                continue
            }
            guard sameContent else { continue }
            let present = presentSize(entry.relativePath) == entry.size
            result.append(CopyEvidence(location: .backup, strength: present ? .checksumMatch : .recordedButMissing,
                                       detail: entry.relativePath))
        }
        return result
    }
}

// MARK: - Report

struct SafeToFormatFileStatus: Equatable, Sendable {
    var file: CardFileEntry
    var evidence: [CopyEvidence]
    var isVerified: Bool
    /// Locations with a verified copy.
    var verifiedLocations: Set<CopyLocation>
    /// The strongest evidence found, verified or not (for "why not" text).
    var best: CopyEvidence? { evidence.min { $0.strength < $1.strength } }
    /// Not verified, but added to Photos by an import, and this app cannot look into Photos now.
    var cantRecheckInPhotos: Bool { !isVerified && evidence.contains { $0.strength == .addedCantRecheck } }
    /// That copy was also confirmed by Photos when it was imported.
    var verifiedAtImport: Bool { evidence.contains { $0.strength == .addedCantRecheck && $0.verifiedAtImport } }
}

enum SafeToFormatVerdict: Equatable, Sendable {
    case safe
    case notSafe
    /// No files were checked (empty list): nothing is claimed.
    case nothingChecked
}

struct SafeToFormatReport: Equatable, Sendable {
    var verdict: SafeToFormatVerdict
    var files: [SafeToFormatFileStatus]
    /// Files left out by the caller's ignore rule (listed so the user can see them).
    var ignored: [CardFileEntry]
    /// Card files that could not be hashed (counted as unverified).
    var hashFailures: [String]
    var checkedAt: Date
    /// Entries of the card listing that could not be read: the listing is incomplete, so the card is
    /// never called safe (finding 10).
    var listingProblems = 0

    var isSafeToFormat: Bool { verdict == .safe }
    var totalFiles: Int { files.count }
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.file.size } }
    var verifiedCount: Int { files.filter(\.isVerified).count }
    var unverified: [SafeToFormatFileStatus] { files.filter { !$0.isVerified } }
    var unverifiedBytes: Int64 { unverified.reduce(0) { $0 + $1.file.size } }
    /// Unverified files added to Photos by an import that cannot be re-checked now (add-only access).
    var cantRecheck: [SafeToFormatFileStatus] { files.filter(\.cantRecheckInPhotos) }
    /// Unverified files with no such record: the strict "no verified copy" list.
    var withoutRecord: [SafeToFormatFileStatus] { files.filter { !$0.isVerified && !$0.cantRecheckInPhotos } }
    /// Not safe only because Photos cannot be looked into: every unverified file was added to Photos by
    /// an import, and the listing is complete. The verdict stays `.notSafe`; only the words differ.
    var onlyNeedsPhotosAccess: Bool {
        verdict == .notSafe && listingProblems == 0 && hashFailures.isEmpty && !unverified.isEmpty && withoutRecord.isEmpty
    }
    func count(in location: CopyLocation) -> Int { files.filter { $0.verifiedLocations.contains(location) }.count }

    var title: String {
        switch verdict {
        case .safe: return "Safe to format"
        case .notSafe: return "Not safe to format"
        case .nothingChecked: return "Nothing was checked"
        }
    }

    var summaryLines: [String] {
        switch verdict {
        case .nothingChecked:
            return ["No files were checked, so this report makes no claim about the card."]
        case .safe, .notSafe:
            var lines = ["\(verifiedCount) of \(totalFiles) files have a verified copy."]
            for location in CopyLocation.allCases {
                let n = count(in: location)
                if n > 0 { lines.append("\(location.label): \(n)") }
            }
            if !unverified.isEmpty {
                lines.append("\(unverified.count) files (\(ImportFormat.bytes(unverifiedBytes))) have no verified copy.")
            }
            if !ignored.isEmpty { lines.append("\(ignored.count) files were not checked (ignored).") }
            if listingProblems > 0 { lines.append("\(listingProblems) items on the card could not be read.") }
            return lines
        }
    }
}

/// Builds the report. Pure apart from the providers it is given.
struct SafeToFormatChecker {
    var providers: [VerifiedCopyProvider]
    var policy = SafeToFormatPolicy()
    /// Files the caller chooses not to check (they are listed in the report as ignored). The default
    /// ignores only macOS bookkeeping files ("._*", ".DS_Store").
    var ignore: (CardFileEntry) -> Bool = SafeToFormatChecker.isSystemBookkeeping

    static func isSystemBookkeeping(_ file: CardFileEntry) -> Bool {
        file.filename.hasPrefix("._") || file.filename == ".DS_Store"
    }

    /// `cardHashes` maps file id -> SHA-256 for files that were hashed (`hashCardFiles`). Ids listed
    /// in `hashFailures` are reported and are never verified by checksum.
    func report(for files: [CardFileEntry], cardHashes: [String: String] = [:], hashFailures: [String] = [],
                listingProblems: Int = 0, now: Date = Date()) -> SafeToFormatReport {
        var statuses: [SafeToFormatFileStatus] = []
        var ignored: [CardFileEntry] = []
        for file in files {
            if ignore(file) { ignored.append(file); continue }
            let hash = cardHashes[file.id]
            var evidence: [CopyEvidence] = []
            for provider in providers {
                evidence.append(contentsOf: provider.evidence(for: file, cardSHA256: hash))
            }
            let verified = evidence.filter { policy.isVerified($0) }
            statuses.append(SafeToFormatFileStatus(file: file, evidence: evidence, isVerified: !verified.isEmpty,
                                                   verifiedLocations: Set(verified.map(\.location))))
        }
        let verdict: SafeToFormatVerdict
        if statuses.isEmpty && listingProblems == 0 {
            verdict = .nothingChecked
        } else if listingProblems == 0 && statuses.allSatisfy(\.isVerified) {
            verdict = .safe
        } else {
            verdict = .notSafe
        }
        var report = SafeToFormatReport(verdict: verdict, files: statuses, ignored: ignored, hashFailures: hashFailures, checkedAt: now)
        report.listingProblems = listingProblems
        return report
    }

    /// Hashes card files (SHA-256, streamed). `url(file)` maps a file to its URL on the mounted card.
    /// Stops early when cancelled; files not hashed are simply absent from the result.
    static func hashCardFiles(_ files: [CardFileEntry], url: (CardFileEntry) -> URL?,
                              fileSystem: BackupFileSystem = LocalBackupFileSystem(),
                              isCancelled: () -> Bool = { Task.isCancelled },
                              progress: (Int, Int) -> Void = { _, _ in }) -> (hashes: [String: String], failures: [String]) {
        var hashes: [String: String] = [:]
        var failures: [String] = []
        for (index, file) in files.enumerated() {
            if isCancelled() { break }
            progress(index, files.count)
            guard let fileURL = url(file) else { failures.append(file.id); continue }
            do {
                guard let result = try FileChecksum.sha256(of: fileURL, fileSystem: fileSystem, isCancelled: isCancelled) else { break }
                if result.size == file.size {
                    hashes[file.id] = result.hex
                } else {
                    failures.append(file.id)
                }
            } catch {
                failures.append(file.id)
            }
        }
        return (hashes, failures)
    }
}

/// Which Photos assets exist now (needs read access; returns nil with add-only or no access).
enum PhotosAssetPresence {
    static func existing(_ identifiers: [String]) -> Set<String>? {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }
        var result: Set<String> = []
        var start = 0
        while start < identifiers.count {
            let chunk = Array(identifiers[start..<min(start + 500, identifiers.count)])
            PHAsset.fetchAssets(withLocalIdentifiers: chunk, options: nil).enumerateObjects { asset, _, _ in
                result.insert(asset.localIdentifier)
            }
            start += 500
        }
        return result
    }
}
