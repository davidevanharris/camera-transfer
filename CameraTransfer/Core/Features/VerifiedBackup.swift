import Foundation
import CryptoKit

// Verified backup to an external drive (or any folder the user picks in the Files picker).
//
// Each file is streamed to a hidden partial file next to its final place while a SHA-256 of the source
// is computed, then the partial file is read back and hashed again; only when size and checksum both
// match is it renamed into place and recorded in a JSON manifest on the destination. Existing files are
// never overwritten or deleted unless `BackupOptions.existingFilePolicy == .replace`, which only a UI
// confirmation should set. The only files this engine ever removes are its own partial files.

// MARK: - File system seam

/// Sequential writer returned by `BackupFileSystem.makeWriter`.
protocol BackupWriter: AnyObject {
    func write(_ data: Data) throws
    /// Flushes to the storage device and closes.
    func close() throws
}

/// The file operations the backup engine needs, so tests can use an in-memory fake.
protocol BackupFileSystem: AnyObject {
    /// Size of a regular file, or nil when there is no regular file at `url`.
    func size(of url: URL) -> Int64?
    func createDirectory(_ url: URL) throws
    /// Reads the file sequentially in chunks. `body` returns false to stop early (cancellation).
    func read(_ url: URL, chunkSize: Int, _ body: (Data) throws -> Bool) throws
    /// Creates (or truncates) a file for writing. Only ever called for the engine's own partial files
    /// and, with `.replace`, for a file the user agreed to replace.
    func makeWriter(_ url: URL) throws -> BackupWriter
    /// Renames; fails when the destination exists.
    func move(_ source: URL, to destination: URL) throws
    /// Removes a file. The engine only calls this for its own partial files (and, with `.replace`, the
    /// file being replaced, after the new copy is verified).
    func remove(_ url: URL) throws
    /// Writes a whole small file atomically (the manifest).
    func writeAtomically(_ data: Data, to url: URL) throws
    func readAll(_ url: URL) throws -> Data
    /// Free bytes on the volume holding `url`, when known.
    func availableCapacity(at url: URL) -> Int64?
}

/// The real file system. Reads of the destination bypass the cache where the OS allows it (F_NOCACHE),
/// so the read-back check reads what is on the drive rather than what is still in memory.
final class LocalBackupFileSystem: BackupFileSystem {
    private let fileManager = FileManager.default

    init() {}

    func size(of url: URL) -> Int64? {
        // FileManager attributes, not URL resource values: those can be cached in the URL object.
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (attributes[.size] as? NSNumber)?.int64Value ?? 0
    }

    func createDirectory(_ url: URL) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func read(_ url: URL, chunkSize: Int, _ body: (Data) throws -> Bool) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        _ = fcntl(handle.fileDescriptor, F_NOCACHE, 1)
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: chunkSize) }
            guard let chunk, !chunk.isEmpty else { return }
            if try !body(chunk) { return }
        }
    }

    func makeWriter(_ url: URL) throws -> BackupWriter {
        guard fileManager.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        return LocalBackupWriter(handle: try FileHandle(forWritingTo: url))
    }

    func move(_ source: URL, to destination: URL) throws {
        try fileManager.moveItem(at: source, to: destination)
    }

    func remove(_ url: URL) throws {
        try fileManager.removeItem(at: url)
    }

    func writeAtomically(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
    }

    func readAll(_ url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    func availableCapacity(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
              let capacity = values.volumeAvailableCapacity else { return nil }
        return Int64(capacity)
    }
}

private final class LocalBackupWriter: BackupWriter {
    let handle: FileHandle
    init(handle: FileHandle) { self.handle = handle }
    func write(_ data: Data) throws { try handle.write(contentsOf: data) }
    func close() throws {
        defer { try? handle.close() }
        try handle.synchronize()
    }
}

// MARK: - Checksums

enum FileChecksum {
    /// Lowercase hex SHA-256 of a whole file, streamed. Returns nil when cancelled.
    static func sha256(of url: URL, fileSystem: BackupFileSystem, chunkSize: Int = 1 << 20,
                       isCancelled: () -> Bool = { false }) throws -> (hex: String, size: Int64)? {
        var hasher = SHA256()
        var size: Int64 = 0
        var stopped = false
        try fileSystem.read(url, chunkSize: chunkSize) { chunk in
            if isCancelled() { stopped = true; return false }
            hasher.update(data: chunk)
            size += Int64(chunk.count)
            return true
        }
        if stopped { return nil }
        return (hex(hasher.finalize()), size)
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Model

/// One file to back up.
struct BackupItem: Codable, Hashable, Sendable {
    /// Where the file is read from (may be inside a security-scoped folder).
    var sourceURL: URL
    /// "/"-separated path below the destination folder; the folder structure is preserved.
    var relativePath: String
    /// Size the source is expected to have (from the listing), checked against what was read.
    var expectedSize: Int64?
    /// Card identity, recorded in the manifest so "Safe to format" can match the file later.
    var identity: ContentIdentity?

    init(sourceURL: URL, relativePath: String, expectedSize: Int64? = nil, identity: ContentIdentity? = nil) {
        self.sourceURL = sourceURL
        self.relativePath = relativePath
        self.expectedSize = expectedSize
        self.identity = identity
    }

    /// Items for importer files read from a folder or card mounted at `sourceRoot` (the same mapping
    /// `FolderImportSource` uses: `relativePath` below the root).
    static func items(from importItems: [ImportItem], sourceRoot: URL, under prefix: String = "") -> [BackupItem] {
        importItems.compactMap { item -> BackupItem? in
            // A path that would leave the root is not backed up.
            guard let url = CardImport.url(forRelativePath: item.relativePath, root: sourceRoot) else { return nil }
            let path = prefix.isEmpty ? item.relativePath : prefix + "/" + item.relativePath
            return BackupItem(sourceURL: url, relativePath: path, expectedSize: item.size, identity: item.identity)
        }
    }
}

/// What to do when the destination already has a file at an item's path with different content.
enum BackupExistingFilePolicy: String, Codable, Sendable {
    /// Leave the existing file alone and report a conflict (default).
    case skip
    /// Leave the existing file alone and write the copy as "name (2).ext".
    case keepBoth
    /// Replace the existing file once the new copy is verified. Destructive: set only after the user
    /// confirmed it in the UI.
    case replace
}

struct BackupOptions: Sendable {
    var existingFilePolicy: BackupExistingFilePolicy = .skip
    /// On a re-run, a file listed as verified in the manifest whose size on the drive still matches is
    /// not hashed again. Off: every existing file is re-read and re-hashed.
    var trustManifestOnResume = true
    /// The manifest is rewritten after this many files (and always at the end or on cancel).
    var manifestWriteInterval = 25
    var chunkSize = 1 << 20
    /// Refuse to start when the drive reports less free space than needed.
    var checkFreeSpace = true

    init() {}
}

/// Manifest written to the root of the backup folder. Entries accumulate across runs (keyed by path).
struct BackupManifest: Codable, Equatable, Sendable {
    static let fileName = "CameraTransfer-Backup-Manifest.json"

    struct Entry: Codable, Equatable, Sendable {
        var relativePath: String
        var size: Int64
        /// Lowercase hex SHA-256 of the source, equal to the read-back hash of the copy.
        var sha256: String
        var verifiedAt: Date
        /// Original file name on the source.
        var sourceFilename: String
        var identity: ContentIdentity?
    }

    var formatVersion = 1
    var app = AppIdentity.displayName
    var createdAt: Date
    var updatedAt: Date
    var entries: [Entry]
    /// The card this folder backs up (`CardIdentity` kind and key), when known. A manifest of another
    /// card is never trusted without re-reading (finding 8).
    var cardIdentity: String?

    init(createdAt: Date, entries: [Entry] = []) {
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.entries = entries
    }

    /// Adds or replaces the entry for a path; keeps entries sorted by path.
    mutating func upsert(_ entry: Entry, now: Date) {
        let key = entry.relativePath.uppercased()
        entries.removeAll { $0.relativePath.uppercased() == key }
        entries.append(entry)
        entries.sort { $0.relativePath.uppercased() < $1.relativePath.uppercased() }
        updatedAt = now
    }

    func entry(forPath path: String) -> Entry? {
        let key = path.uppercased()
        return entries.first { $0.relativePath.uppercased() == key }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Reads the manifest of a backup folder; nil when there is none or it cannot be read.
    static func load(root: URL, fileSystem: BackupFileSystem) -> BackupManifest? {
        let url = root.appendingPathComponent(fileName)
        guard fileSystem.size(of: url) != nil, let data = try? fileSystem.readAll(url) else { return nil }
        return try? decoder.decode(BackupManifest.self, from: data)
    }
}

enum BackupFileOutcome: Equatable, Sendable {
    /// Copied now; size and SHA-256 of the copy match the source.
    case copiedAndVerified
    /// Already on the drive with matching size and SHA-256 (hashed now).
    case alreadyPresentVerified
    /// Already on the drive and listed as verified in the manifest for this very file (same card,
    /// same name, size, capture and modification time); the size on the drive still matches, so it
    /// was not re-hashed in this run (`trustManifestOnResume`).
    case alreadyVerifiedInManifest
    /// A different file is at the destination path; nothing was written (policy `.skip`).
    case conflict(existingSize: Int64)
    case failed(String)
    /// Not done because the run was cancelled.
    case notDone

    /// Whether a verified copy of the item exists on the drive after the run.
    var isVerified: Bool {
        switch self {
        case .copiedAndVerified, .alreadyPresentVerified, .alreadyVerifiedInManifest: return true
        case .conflict, .failed, .notDone: return false
        }
    }
}

struct BackupFileResult: Equatable, Sendable {
    var item: BackupItem
    /// Where the verified copy is (differs from the item's path with `.keepBoth`).
    var destinationRelativePath: String
    var outcome: BackupFileOutcome
    var size: Int64?
    var sha256: String?
}

struct BackupRunReport: Equatable, Sendable {
    var results: [BackupFileResult]
    var cancelled: Bool
    var manifestURL: URL
    /// Set when the manifest could not be written (the copies themselves may still be fine).
    var manifestError: String?

    var verifiedCount: Int { results.filter { $0.outcome.isVerified }.count }
    var copiedCount: Int { results.filter { $0.outcome == .copiedAndVerified }.count }
    /// Files counted from an earlier run's checksums (not read again now).
    var fromManifestCount: Int { results.filter { $0.outcome == .alreadyVerifiedInManifest }.count }
    var failed: [BackupFileResult] {
        results.filter { if case .failed = $0.outcome { return true }; return false }
    }
    var conflicts: [BackupFileResult] {
        results.filter { if case .conflict = $0.outcome { return true }; return false }
    }
    /// True only when every item has a verified copy and the manifest was written.
    var isComplete: Bool { !cancelled && manifestError == nil && results.allSatisfy { $0.outcome.isVerified } }

    var summaryLine: String {
        var parts = ["\(verifiedCount) of \(results.count) verified"]
        if copiedCount > 0 { parts.append("\(copiedCount) copied") }
        if fromManifestCount > 0 { parts.append("\(fromManifestCount) verified in an earlier backup (not read again)") }
        if !conflicts.isEmpty { parts.append("\(conflicts.count) skipped (a different file has the same name)") }
        if !failed.isEmpty { parts.append("\(failed.count) failed") }
        if manifestError != nil { parts.append("manifest not written") }
        return parts.joined(separator: ", ") + (cancelled ? " (stopped)" : "") + "."
    }
}

struct BackupProgress: Equatable, Sendable {
    var fileIndex: Int
    var fileCount: Int
    var currentPath: String
    var bytesDone: Int64
    var bytesTotal: Int64
}

enum BackupError: LocalizedError, Equatable {
    case invalidPath(String)
    case notEnoughSpace(needed: Int64, available: Int64)
    case destinationUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidPath(let path): return "\"\(path)\" is not a valid path inside the backup folder."
        case .notEnoughSpace(let needed, let available):
            return "The drive has \(ImportFormat.bytes(available)) free; this backup needs \(ImportFormat.bytes(needed))."
        case .destinationUnavailable: return "The backup folder cannot be opened. Pick it again in Files."
        }
    }
}

// MARK: - Paths

enum BackupPaths {
    /// Cleans a "/"-separated relative path: drops empty and "." components, refuses "..", makes each
    /// component a safe file name. Returns nil for an unusable path.
    static func clean(_ relativePath: String) -> String? {
        var components: [String] = []
        for raw in relativePath.split(separator: "/", omittingEmptySubsequences: true) {
            let part = String(raw)
            if part == "." { continue }
            if part == ".." { return nil }
            let cleaned = FileNameCleaner.clean(part, fallback: "")
            if cleaned.isEmpty { return nil }
            components.append(cleaned)
        }
        return components.isEmpty ? nil : components.joined(separator: "/")
    }

    static func url(root: URL, relativePath: String) -> URL {
        var url = root
        let parts = relativePath.split(separator: "/")
        for (index, part) in parts.enumerated() {
            url.appendPathComponent(String(part), isDirectory: index < parts.count - 1)
        }
        return url
    }

    /// "a/b/name.ext" -> "a/b/name (n).ext"
    static func numbered(_ relativePath: String, _ n: Int) -> String {
        let directory = (relativePath as NSString).deletingLastPathComponent
        let name = (relativePath as NSString).lastPathComponent
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        let newName = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
        return directory.isEmpty ? newName : directory + "/" + newName
    }

    /// Hidden partial file next to the final place.
    static func partial(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".ctpartial")
    }
}

// MARK: - Engine

/// Copies and verifies. Synchronous and blocking: run it off the main thread (`runDetached`).
final class VerifiedBackupEngine {
    let fileSystem: BackupFileSystem
    let options: BackupOptions
    let now: () -> Date

    init(fileSystem: BackupFileSystem = LocalBackupFileSystem(), options: BackupOptions = BackupOptions(),
         now: @escaping () -> Date = Date.init) {
        self.fileSystem = fileSystem
        self.options = options
        self.now = now
    }

    /// Backs up `items` into `root` (a folder URL from the Files picker; security-scoped access is
    /// started and stopped here). Throws only for problems that stop the whole run before it starts;
    /// per-file problems are in the report. Re-running with the same items resumes: verified files are
    /// skipped and partial files of an interrupted copy are redone.
    func run(items: [BackupItem], to root: URL, cardIdentity: String? = nil,
             isCancelled: () -> Bool = { Task.isCancelled },
             progress: (BackupProgress) -> Void = { _ in }) throws -> BackupRunReport {
        let accessing = root.startAccessingSecurityScopedResource()
        defer { if accessing { root.stopAccessingSecurityScopedResource() } }

        var cleaned: [(BackupItem, String)] = []
        for item in items {
            guard let path = BackupPaths.clean(item.relativePath),
                  path.uppercased() != BackupManifest.fileName.uppercased() else {
                throw BackupError.invalidPath(item.relativePath)
            }
            cleaned.append((item, path))
        }

        do {
            try fileSystem.createDirectory(root)
        } catch {
            throw BackupError.destinationUnavailable
        }
        let manifestURL = root.appendingPathComponent(BackupManifest.fileName)
        var manifest = BackupManifest.load(root: root, fileSystem: fileSystem) ?? BackupManifest(createdAt: now())
        // An earlier run's checksums are trusted only for the same card (finding 8); otherwise every
        // file already there is read and compared.
        let trustManifest = options.trustManifestOnResume && manifest.cardIdentity == cardIdentity
        if manifest.cardIdentity == nil && manifest.entries.isEmpty { manifest.cardIdentity = cardIdentity }

        let bytesTotal = cleaned.reduce(Int64(0)) { $0 + max($1.0.expectedSize ?? 0, 0) }
        if options.checkFreeSpace {
            let needed = cleaned.reduce(Int64(0)) { total, pair in
                let destination = BackupPaths.url(root: root, relativePath: pair.1)
                return fileSystem.size(of: destination) == nil ? total + max(pair.0.expectedSize ?? 0, 0) : total
            }
            if let available = fileSystem.availableCapacity(at: root), needed > available {
                throw BackupError.notEnoughSpace(needed: needed, available: available)
            }
        }

        var results: [BackupFileResult] = []
        var cancelled = false
        var bytesDone: Int64 = 0
        var sinceManifestWrite = 0
        var manifestError: String?

        func writeManifest() {
            do {
                let data = try BackupManifest.encoder.encode(manifest)
                try fileSystem.writeAtomically(data, to: manifestURL)
                manifestError = nil
            } catch {
                manifestError = error.localizedDescription
            }
        }

        for (index, pair) in cleaned.enumerated() {
            let (item, path) = pair
            if cancelled || isCancelled() {
                cancelled = true
                results.append(BackupFileResult(item: item, destinationRelativePath: path, outcome: .notDone))
                continue
            }
            progress(BackupProgress(fileIndex: index, fileCount: cleaned.count, currentPath: path,
                                    bytesDone: bytesDone, bytesTotal: bytesTotal))
            let base = bytesDone
            let result = backUp(item, path: path, root: root, manifest: &manifest, trustManifest: trustManifest,
                                isCancelled: isCancelled) { done in
                progress(BackupProgress(fileIndex: index, fileCount: cleaned.count, currentPath: path,
                                        bytesDone: base + done, bytesTotal: bytesTotal))
            }
            if result.outcome == .notDone { cancelled = true }
            bytesDone = base + max(item.expectedSize ?? result.size ?? 0, 0)
            results.append(result)
            if result.outcome.isVerified {
                sinceManifestWrite += 1
                if sinceManifestWrite >= max(options.manifestWriteInterval, 1) {
                    writeManifest()
                    sinceManifestWrite = 0
                }
            }
        }
        writeManifest()
        return BackupRunReport(results: results, cancelled: cancelled, manifestURL: manifestURL, manifestError: manifestError)
    }

    /// `run` on a background thread.
    func runDetached(items: [BackupItem], to root: URL, cardIdentity: String? = nil,
                     progress: @escaping @Sendable (BackupProgress) -> Void = { _ in }) async throws -> BackupRunReport {
        let box = UncheckedBox(self)
        return try await Task.detached(priority: .userInitiated) {
            try box.value.run(items: items, to: root, cardIdentity: cardIdentity, isCancelled: { Task.isCancelled }, progress: progress)
        }.value
    }

    // MARK: One file

    private func backUp(_ item: BackupItem, path: String, root: URL, manifest: inout BackupManifest, trustManifest: Bool,
                        isCancelled: () -> Bool, progress: (Int64) -> Void) -> BackupFileResult {
        var targetPath = path
        var target = BackupPaths.url(root: root, relativePath: path)
        var replacing = false

        if let existingSize = fileSystem.size(of: target) {
            // A file is already there: is it this file?
            // Path, size and name are not enough (two cards can share them; Sony uncompressed RAWs
            // all have one size): the recorded identity must be this file's, field by field.
            if trustManifest, let entry = manifest.entry(forPath: path),
               entry.size == existingSize, let expected = item.expectedSize, expected == existingSize,
               entry.sourceFilename.uppercased() == item.sourceURL.lastPathComponent.uppercased(),
               let recorded = entry.identity, let current = item.identity,
               BackupIdentity.sameFile(recorded, current) {
                return BackupFileResult(item: item, destinationRelativePath: path, outcome: .alreadyVerifiedInManifest,
                                        size: entry.size, sha256: entry.sha256)
            }
            do {
                guard let source = try FileChecksum.sha256(of: item.sourceURL, fileSystem: fileSystem,
                                                           chunkSize: options.chunkSize, isCancelled: isCancelled),
                      let existing = try FileChecksum.sha256(of: target, fileSystem: fileSystem,
                                                             chunkSize: options.chunkSize, isCancelled: isCancelled) else {
                    return BackupFileResult(item: item, destinationRelativePath: path, outcome: .notDone)
                }
                if let expected = item.expectedSize, expected >= 0, source.size != expected {
                    return BackupFileResult(item: item, destinationRelativePath: path,
                                            outcome: .failed("The source is \(source.size) bytes, expected \(expected)."))
                }
                if source.hex == existing.hex && source.size == existing.size {
                    manifest.upsert(.init(relativePath: path, size: source.size, sha256: source.hex, verifiedAt: now(),
                                          sourceFilename: item.sourceURL.lastPathComponent, identity: item.identity), now: now())
                    return BackupFileResult(item: item, destinationRelativePath: path, outcome: .alreadyPresentVerified,
                                            size: source.size, sha256: source.hex)
                }
                switch options.existingFilePolicy {
                case .skip:
                    return BackupFileResult(item: item, destinationRelativePath: path,
                                            outcome: .conflict(existingSize: existingSize))
                case .replace:
                    replacing = true
                case .keepBoth:
                    var n = 2
                    while true {
                        let candidate = BackupPaths.numbered(path, n)
                        let candidateURL = BackupPaths.url(root: root, relativePath: candidate)
                        guard let size = fileSystem.size(of: candidateURL) else {
                            targetPath = candidate
                            target = candidateURL
                            break
                        }
                        // An earlier keep-both copy of this same file?
                        if size == source.size,
                           let hash = try FileChecksum.sha256(of: candidateURL, fileSystem: fileSystem,
                                                              chunkSize: options.chunkSize, isCancelled: isCancelled),
                           hash.hex == source.hex {
                            manifest.upsert(.init(relativePath: candidate, size: size, sha256: hash.hex, verifiedAt: now(),
                                                  sourceFilename: item.sourceURL.lastPathComponent, identity: item.identity), now: now())
                            return BackupFileResult(item: item, destinationRelativePath: candidate,
                                                    outcome: .alreadyPresentVerified, size: size, sha256: hash.hex)
                        }
                        n += 1
                        if n > 9999 {
                            return BackupFileResult(item: item, destinationRelativePath: path,
                                                    outcome: .failed("Too many files with this name."))
                        }
                    }
                }
            } catch {
                return BackupFileResult(item: item, destinationRelativePath: path, outcome: .failed(error.localizedDescription))
            }
        }

        let partial = BackupPaths.partial(for: target)
        do {
            try fileSystem.createDirectory(target.deletingLastPathComponent())
            if fileSystem.size(of: partial) != nil { try fileSystem.remove(partial) }
            // Copy while hashing the source.
            let writer = try fileSystem.makeWriter(partial)
            var hasher = SHA256()
            var written: Int64 = 0
            var stopped = false
            do {
                try fileSystem.read(item.sourceURL, chunkSize: options.chunkSize) { chunk in
                    if isCancelled() { stopped = true; return false }
                    try writer.write(chunk)
                    hasher.update(data: chunk)
                    written += Int64(chunk.count)
                    progress(written)
                    return true
                }
                try writer.close()
            } catch {
                try? writer.close()
                throw error
            }
            if stopped {
                try? fileSystem.remove(partial)
                return BackupFileResult(item: item, destinationRelativePath: targetPath, outcome: .notDone)
            }
            let sourceHash = FileChecksum.hex(hasher.finalize())
            if let expected = item.expectedSize, expected >= 0, written != expected {
                try? fileSystem.remove(partial)
                return BackupFileResult(item: item, destinationRelativePath: targetPath,
                                        outcome: .failed("Read \(written) bytes from the source, expected \(expected)."))
            }
            // Read back what is on the drive.
            guard let copy = try FileChecksum.sha256(of: partial, fileSystem: fileSystem,
                                                     chunkSize: options.chunkSize, isCancelled: isCancelled) else {
                try? fileSystem.remove(partial)
                return BackupFileResult(item: item, destinationRelativePath: targetPath, outcome: .notDone)
            }
            guard copy.size == written, copy.hex == sourceHash else {
                try? fileSystem.remove(partial)
                return BackupFileResult(item: item, destinationRelativePath: targetPath,
                                        outcome: .failed("The copy on the drive does not match the original (checksum differs)."))
            }
            if replacing {
                // Only reached with `.replace`: the user confirmed replacing the different file. The old
                // file is set aside, not removed, until the new one is in its place: if the move fails,
                // it goes back, so the drive always keeps one copy.
                let aside = target.deletingLastPathComponent()
                    .appendingPathComponent(".\(target.lastPathComponent).replaced-\(UUID().uuidString)")
                try fileSystem.move(target, to: aside)
                do {
                    try fileSystem.move(partial, to: target)
                } catch {
                    try? fileSystem.move(aside, to: target)
                    throw error
                }
                try? fileSystem.remove(aside)
            } else {
                try fileSystem.move(partial, to: target)
            }
            guard fileSystem.size(of: target) == written else {
                return BackupFileResult(item: item, destinationRelativePath: targetPath,
                                        outcome: .failed("The copy is not at its place after renaming."))
            }
            manifest.upsert(.init(relativePath: targetPath, size: written, sha256: sourceHash, verifiedAt: now(),
                                  sourceFilename: item.sourceURL.lastPathComponent, identity: item.identity), now: now())
            return BackupFileResult(item: item, destinationRelativePath: targetPath, outcome: .copiedAndVerified,
                                    size: written, sha256: sourceHash)
        } catch {
            try? fileSystem.remove(partial)
            return BackupFileResult(item: item, destinationRelativePath: targetPath, outcome: .failed(error.localizedDescription))
        }
    }
}

/// Moves a non-Sendable reference into a detached task (the engine is used from one task at a time).
struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

// MARK: - File names

/// Makes a string safe as one file name on APFS and on exFAT/FAT32 drives (the strictest common rules).
enum FileNameCleaner {
    static let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
    static let reservedNames: Set<String> = {
        var names: Set<String> = ["CON", "PRN", "AUX", "NUL"]
        for n in 1...9 { names.insert("COM\(n)"); names.insert("LPT\(n)") }
        return names
    }()
    /// Byte limit of one name (255 UTF-16 units on exFAT; 255 bytes on APFS), with room to spare.
    static let maxUTF8Bytes = 240

    /// Replaces illegal characters with "_", collapses whitespace, removes leading dots/spaces and
    /// trailing dots/spaces, avoids reserved Windows device names and limits the length.
    /// Returns `fallback` when nothing usable is left.
    static func clean(_ name: String, fallback: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            scalars.append(illegal.contains(scalar) ? "_" : scalar)
        }
        var value = String(scalars)
        value = value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        while let first = value.first, first == "." || first == " " { value.removeFirst() }
        while let last = value.last, last == "." || last == " " { value.removeLast() }
        if value.isEmpty { return fallback }
        let stem = (value as NSString).deletingPathExtension.uppercased()
        if reservedNames.contains(stem) || reservedNames.contains(value.uppercased()) {
            value = "_" + value
        }
        if value.utf8.count > maxUTF8Bytes {
            let ext = (value as NSString).pathExtension
            var base = (value as NSString).deletingPathExtension
            let limit = maxUTF8Bytes - (ext.isEmpty ? 0 : ext.utf8.count + 1)
            while base.utf8.count > limit, !base.isEmpty { base.removeLast() }
            value = ext.isEmpty ? base : base + "." + ext
        }
        return value
    }
}

/// When a manifest entry may stand for a card file without re-reading it (finding 8).
enum BackupIdentity {
    /// Same name, size, path, capture second and modification time (FAT's 2-second steps). A field
    /// known on one side only, or missing on both, cannot confirm anything: then the file is hashed.
    static func sameFile(_ lhs: ContentIdentity, _ rhs: ContentIdentity) -> Bool {
        guard lhs.filename == rhs.filename, lhs.size == rhs.size, lhs.path == rhs.path else { return false }
        guard let leftModified = lhs.modifiedSecond, let rightModified = rhs.modifiedSecond,
              abs(leftModified - rightModified) <= 2 else { return false }
        switch (lhs.captureSecond, rhs.captureSecond) {
        case let (left?, right?): return abs(left - right) <= 1
        case (nil, nil): return true
        default: return false
        }
    }

    /// The folder on the drive for one card: its name plus a short key of its identity, so two cards
    /// with the same name never share a folder.
    static func folderName(cardName: String, cardKey: String?) -> String {
        let name = FileNameCleaner.clean(cardName, fallback: "Card")
        guard let cardKey, !cardKey.isEmpty else { return name }
        let short = String(cardKey.filter { $0.isLetter || $0.isNumber }.prefix(8)).uppercased()
        return short.isEmpty ? name : FileNameCleaner.clean("\(name) (\(short))", fallback: name)
    }
}
