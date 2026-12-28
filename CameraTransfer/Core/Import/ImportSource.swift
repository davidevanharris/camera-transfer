import Foundation
import ImageIO
import AVFoundation
import CoreGraphics
import CryptoKit

/// Result of deleting files from a source.
struct ImportDeleteReport: Equatable, Sendable {
    var deleted: [String] = []
    /// File name and reason.
    var failed: [(String, String)] = []

    static func == (lhs: ImportDeleteReport, rhs: ImportDeleteReport) -> Bool {
        lhs.deleted == rhs.deleted && lhs.failed.map { $0.0 } == rhs.failed.map { $0.0 } && lhs.failed.map { $0.1 } == rhs.failed.map { $0.1 }
    }
}

enum ImportSourceError: LocalizedError {
    case notAvailable(String)
    case sizeMismatch(expected: Int64, actual: Int64)
    case unknownItem(String)
    case deleteNotSupported

    var errorDescription: String? {
        switch self {
        case .notAvailable(let name): return "\(name) is not connected any more."
        case .sizeMismatch(let expected, let actual):
            // A file the camera left empty (it lost power while writing, say) is listed with no size and
            // reads as nothing: never "0 bytes instead of 0".
            if expected <= 0 && actual <= 0 { return "The file is empty on the card (0 bytes), so there is nothing in it to import." }
            return "The copy came out a different size from the original (\(actual.formatted()) bytes, not \(expected.formatted())), so it was not kept. The original was not changed."
        case .unknownItem(let name): return "\(name) is no longer on the source."
        case .deleteNotSupported: return "This source does not allow deleting files."
        }
    }
}

/// Where files are imported from: a card or camera found by ImageCaptureCore, or a folder picked in
/// the Files picker. Implementations must never load whole files into memory.
protocol ImportSource: AnyObject {
    /// Stable across app launches when possible (used to resume an interrupted import).
    var id: String { get }
    var displayName: String { get }
    var kindLabel: String { get }
    var supportsDelete: Bool { get }

    /// Lists the importable files (names, sizes, dates; no file contents).
    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem]
    /// Same as `listItems(progress:)`, and also hands over files in batches as they are discovered
    /// (so the grid can fill in while a slow card or camera is still being read). Every item is
    /// delivered through `found` at least once; the returned list is complete.
    func listItems(progress: @escaping (Int) -> Void, found: @escaping ([ImportItem]) -> Void) async throws -> [ImportItem]
    /// Fills in capture dates and camera models in the background; `update` gets batches.
    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async
    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage?
    func metadata(for item: ImportItem) async -> ImportMetadata?
    /// Copies the original, unchanged, to `destination` (a file URL). Must react to task cancellation
    /// promptly, also in the middle of a large file, and leave no partial file behind.
    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws
    /// `copyOriginal`, and the SHA-256 of the bytes written, computed while copying (one read of
    /// the file instead of a copy and a second full read). nil: this source cannot (the engine then
    /// hashes the copy afterwards).
    func copyOriginalHashing(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws -> String?
    /// The SHA-256 (hex) of the file read from the source afresh, with nothing written to storage (the second read
    /// that checks a copy before the card may be erased). nil: this source cannot read a file without copying it
    /// (the engine then copies it to a scratch file and hashes that).
    func readOriginalHash(_ item: ImportItem) async throws -> String?
    func delete(_ items: [ImportItem]) async -> ImportDeleteReport
    /// The identity of the card now connected (volume UUID or a fingerprint), read fresh; nil when
    /// the source cannot tell (cameras over USB). Delete-from-card requires it to match the one
    /// recorded when the import started.
    var volumeIdentity: String? { get }
    /// Whether the source's root (a card's folder) can be looked at to tell "this file does not read"
    /// from "the card is gone". Only then does the engine retry a failed read of one file and wait
    /// for the card to come back before it calls it disconnected.
    var supportsReadRetry: Bool { get }
    /// Whether the root is there right now (only meaningful with `supportsReadRetry`).
    var isReachable: Bool { get }
    /// Whether the source must be listed again after the app was suspended before it can be read
    /// (iOS closes a camera's or card reader's session then; audit finding 5).
    var needsListingAfterSuspension: Bool { get }
    /// How much of the card the last listing covered, in percent, when it was cut short (a slow
    /// camera's catalogue did not finish in time); nil when the listing is complete. While it is
    /// set, nothing may call the card removable (audit finding 8).
    var incompleteListingPercent: Int? { get }
    /// Folders and files the last listing could not read (0: none). While above 0 the list may lack
    /// what they hold.
    var unreadableCount: Int { get }
}

extension ImportSource {
    var volumeIdentity: String? { nil }
    var supportsReadRetry: Bool { false }
    var isReachable: Bool { true }
    var needsListingAfterSuspension: Bool { false }
    var incompleteListingPercent: Int? { nil }
    var unreadableCount: Int { 0 }

    func copyOriginalHashing(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws -> String? {
        try await copyOriginal(item, to: destination, progress: progress)
        return nil
    }

    func readOriginalHash(_ item: ImportItem) async throws -> String? { nil }

    /// Default: no streaming; the whole list is handed over once it is complete.
    func listItems(progress: @escaping (Int) -> Void, found: @escaping ([ImportItem]) -> Void) async throws -> [ImportItem] {
        let items = try await listItems(progress: progress)
        if !items.isEmpty { found(items) }
        return items
    }
}

// MARK: - Card busy (other card reads yield to an import)

/// Set while an import reads the card. Background reads of the same card (reading dates for the
/// duplicate check, thumbnails) wait while it is set, so they never compete with the copy.
final class ImportCardActivity: @unchecked Sendable {
    static let shared = ImportCardActivity()
    private let lock = NSLock()
    private var busy = false

    var isBusy: Bool {
        lock.lock()
        defer { lock.unlock() }
        return busy
    }

    func setBusy(_ value: Bool) {
        lock.lock()
        busy = value
        lock.unlock()
    }

    /// Waits (cancellably) until no import reads the card.
    func waitUntilIdle() async {
        while isBusy && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }
}

// MARK: - Staged files only

/// Stands in for a card that is not connected, so files already copied off it can still be added
/// to Photos (after a relaunch or a pause). Any read from the card fails as "not connected".
final class StagedOnlyImportSource: ImportSource {
    let id: String
    let displayName: String
    let kindLabel = "Card (not connected)"
    let supportsDelete = false

    init(id: String, displayName: String) {
        self.id = id
        self.displayName = displayName
    }

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] { [] }
    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {}
    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? { nil }
    func metadata(for item: ImportItem) async -> ImportMetadata? { nil }

    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        throw ImportSourceError.notAvailable(displayName)
    }

    func delete(_ items: [ImportItem]) async -> ImportDeleteReport {
        ImportDeleteReport(deleted: [], failed: items.map { ($0.filename, ImportSourceError.deleteNotSupported.localizedDescription) })
    }
}

// MARK: - Chunked copy

enum ChunkedFileCopier {
    /// Copies in 8 MB chunks (fewer system calls on fast UHS-II readers) to a hidden ".part" file, checks cancellation between chunks, verifies the
    /// size and renames into place. The partial file is removed on any failure or cancellation.
    static func copy(from source: URL, to destination: URL, expectedSize: Int64?,
                     chunkSize: Int = 8 * 1024 * 1024,
                     isCancelled: () -> Bool = { Task.isCancelled },
                     progress: (Int64) -> Void = { _ in }) throws {
        _ = try copy(from: source, to: destination, expectedSize: expectedSize, chunkSize: chunkSize,
                     hashing: false, isCancelled: isCancelled, progress: progress)
    }

    /// The copy, and with `hashing` the SHA-256 (hex) of exactly the bytes written, chunk by chunk.
    static func copy(from source: URL, to destination: URL, expectedSize: Int64?,
                     chunkSize: Int = 8 * 1024 * 1024, hashing: Bool,
                     isCancelled: () -> Bool = { Task.isCancelled },
                     progress: (Int64) -> Void = { _ in }) throws -> String? {
        var hasher: SHA256? = hashing ? SHA256() : nil
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let part = destination.deletingLastPathComponent().appendingPathComponent("." + destination.lastPathComponent + ".part")
        try? fileManager.removeItem(at: part)
        guard fileManager.createFile(atPath: part.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var succeeded = false
        defer { if !succeeded { try? fileManager.removeItem(at: part) } }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: part)
        var written: Int64 = 0
        do {
            while true {
                if isCancelled() { throw CancellationError() }
                let chunk = try autoreleasepool { try input.read(upToCount: chunkSize) }
                guard let chunk, !chunk.isEmpty else { break }
                try output.write(contentsOf: chunk)
                hasher?.update(data: chunk)
                written += Int64(chunk.count)
                progress(written)
            }
            try output.synchronize()
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        if let expectedSize, expectedSize > 0, written != expectedSize {
            throw ImportSourceError.sizeMismatch(expected: expectedSize, actual: written)
        }
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: part, to: destination)
        succeeded = true
        return hasher.map { $0.finalize().map { String(format: "%02x", $0) }.joined() }
    }
}

enum ImportMetadataReader {
    static func properties(of url: URL) -> [String: Any]? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [String: Any] else {
            return nil
        }
        return properties
    }

    static func thumbnail(fromData data: Data, maxPixelSize: Int) -> CGImage? {
        ThumbnailGenerator.imageThumbnail(from: data, maxPixelSize: maxPixelSize)
    }
}

// MARK: - Folder source

/// A folder picked in the Files picker (a card, its DCIM folder, or a camera in USB storage mode).
/// Kept as the second source type for anything ImageCaptureCore does not surface.
final class FolderImportSource: ImportSource {
    let root: URL
    let id: String
    let displayName: String
    let kindLabel = "Folder"
    let supportsDelete = true
    let supportsReadRetry = true
    private var urlByID: [String: URL] = [:]
    private let lock = NSLock()
    private let accessing: Bool
    private var unreadable = 0

    var unreadableCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return unreadable
    }

    init(root: URL) {
        self.root = root
        accessing = root.startAccessingSecurityScopedResource()
        displayName = root.lastPathComponent
        let values = try? root.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeNameKey])
        id = "folder:" + (values?.volumeUUIDString ?? "") + ":" + root.standardizedFileURL.path
    }

    deinit {
        if accessing { root.stopAccessingSecurityScopedResource() }
    }

    /// The file's location on the card (for reading it in place, e.g. its provenance).
    func fileURL(for item: ImportItem) -> URL? { try? url(for: item) }

    private func url(for item: ImportItem) throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        guard let url = urlByID[item.id] else { throw ImportSourceError.unknownItem(item.filename) }
        return url
    }

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] {
        let root = self.root
        let scan = try await Task.detached(priority: .userInitiated) {
            try CardScanner.scan(root: root, isCancelled: { Task.isCancelled }, progress: progress)
        }.value
        var map: [String: URL] = [:]
        var items: [ImportItem] = []
        for file in scan.files {
            guard let kind = ImportMediaKind.classify(file.filename) else { continue }
            // Ids are unique paths below the picked folder (finding 9); a duplicate is never allowed
            // to stand for another file.
            guard map[file.relativePath] == nil else { continue }
            map[file.relativePath] = file.url
            items.append(ImportItem(id: file.relativePath, filename: file.filename, relativePath: file.relativePath,
                                    kind: kind, size: file.size, modified: file.modified))
        }
        lock.lock()
        urlByID = map
        unreadable = scan.unreadable
        lock.unlock()
        if scan.unreadable > 0 {
            ImportLog.shared.append("\(displayName): \(scan.unreadable) folders or files could not be read; the list may be incomplete")
        }
        return items
    }

    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {
        var batch: [ImportItem] = []
        for item in items where item.kind != .video {
            if Task.isCancelled { return }
            // Reading dates from the card waits while an import copies from it.
            await ImportCardActivity.shared.waitUntilIdle()
            guard let url = try? self.url(for: item) else { continue }
            let properties: [String: Any]? = await Task.detached(priority: .utility) {
                ImportMetadataReader.properties(of: url)
            }.value
            guard let properties else { continue }
            let metadata = ImportMetadata.parse(properties)
            var enriched = item
            enriched.captureDate = metadata.captureDate
            enriched.cameraModelName = metadata.cameraModel
            enriched.pixelWidth = metadata.pixelWidth
            enriched.pixelHeight = metadata.pixelHeight
            batch.append(enriched)
            if batch.count >= 100 {
                update(batch)
                batch = []
            }
        }
        if !batch.isEmpty { update(batch) }
    }

    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? {
        guard let url = try? self.url(for: item) else { return nil }
        if item.kind == .video {
            return await ThumbnailGenerator.videoThumbnail(at: url, maxPixelSize: maxPixelSize)
        }
        return await Task.detached(priority: .utility) {
            SendableCGImage(ThumbnailGenerator.imageThumbnail(at: url, maxPixelSize: maxPixelSize))
        }.value.image
    }

    func metadata(for item: ImportItem) async -> ImportMetadata? {
        guard let url = try? self.url(for: item) else { return nil }
        if item.kind == .video {
            let asset = AVURLAsset(url: url)
            var metadata = ImportMetadata()
            if let duration = try? await asset.load(.duration) {
                metadata.duration = duration.seconds
            }
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize) {
                // A damaged file can give any size; `Int(_:)` of NaN or infinity would stop the app.
                metadata.pixelWidth = ImportMetadata.whole(Double(abs(size.width)))
                metadata.pixelHeight = ImportMetadata.whole(Double(abs(size.height)))
            }
            return metadata
        }
        return await Task.detached(priority: .userInitiated) {
            guard let properties = ImportMetadataReader.properties(of: url) else { return nil }
            if let firmware = ReportedFirmware.fromEXIF(properties) { FirmwareSightingStore.shared.record(firmware) }
            return ImportMetadata.parse(properties)
        }.value
    }

    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        _ = try await copy(item, to: destination, hashing: false, progress: progress)
    }

    func copyOriginalHashing(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws -> String? {
        try await copy(item, to: destination, hashing: true, progress: progress)
    }

    /// Reads the card file straight through SHA-256: a second read of the card used to be copied to a scratch file
    /// first, writing every photo to storage once more (twice more with Delete from Card).
    func readOriginalHash(_ item: ImportItem) async throws -> String? {
        let source = try url(for: item)
        let task = Task.detached(priority: .userInitiated) {
            try ImportChecksum.sha256(of: source, isCancelled: { Task.isCancelled })
        }
        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            if !(error is CancellationError), !isReachable { throw ImportSourceError.notAvailable(displayName) }
            throw error
        }
    }

    private func copy(_ item: ImportItem, to destination: URL, hashing: Bool, progress: @escaping (Int64) -> Void) async throws -> String? {
        let source = try url(for: item)
        let size = item.size
        let task = Task.detached(priority: .userInitiated) {
            try ChunkedFileCopier.copy(from: source, to: destination, expectedSize: size, hashing: hashing,
                                       isCancelled: { Task.isCancelled }, progress: progress)
        }
        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            // The card (or the picked folder) went away: say so, so the import stops with "disconnected"
            // and Resume carries on, instead of failing every remaining file as unreadable.
            if !(error is CancellationError), !isReachable { throw ImportSourceError.notAvailable(displayName) }
            throw error
        }
    }

    /// Whether the picked folder is still there (false once the card is removed or unmounted).
    var isReachable: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    var volumeIdentity: String? { CardVolumeIdentity.current(of: root) }

    func delete(_ items: [ImportItem]) async -> ImportDeleteReport {
        var report = ImportDeleteReport()
        for item in items {
            do {
                let url = try url(for: item)
                // Re-checked right before removing: the same size and time as listed (finding 4).
                guard ImportDeleteIdentity.fileStillMatches(url, item: item) else {
                    report.failed.append((item.filename, ImportDeleteIdentity.notSameFileReason))
                    continue
                }
                try FileManager.default.removeItem(at: url)
                report.deleted.append(item.id)
            } catch {
                report.failed.append((item.filename, (error as NSError).localizedDescription))
            }
        }
        return report
    }
}

// MARK: - In-memory source (tests and previews)

/// A source backed by in-memory data, so the import engine can be tested end to end without hardware.
final class InMemoryImportSource: ImportSource {
    let id: String
    let displayName: String
    let kindLabel = "Test source"
    var supportsDelete = true
    var files: [String: Data]
    var items: [ImportItem]
    /// File ids whose copy fails (simulates a cable pull or a read error).
    var failingIDs: Set<String> = []
    /// Called before each copy; lets a test cancel mid-import.
    var beforeCopy: ((ImportItem) -> Void)?
    var undeletableIDs: Set<String> = []
    /// File ids whose copy throws this specific error (read errors, full storage, ...).
    var errorsByID: [String: Error] = [:]
    /// File ids whose bytes come out different on every read after the first (a flaky card).
    var unstableIDs: Set<String> = []
    /// File ids whose copy throws a cancellation nobody asked for (the system cancelling a read).
    var cancelledIDs: Set<String> = []
    /// The card's identity as the source reports it (tests swap cards by changing it).
    var volumeIdentity: String?
    /// Tests: whether failed reads are retried, and whether the card is there right now.
    var supportsReadRetry = false
    var isReachable = true
    /// Tests: behaves like a camera whose session iOS closes while the app is suspended.
    var needsListingAfterSuspension = false
    /// Tests: a listing cut short at this percentage.
    var incompleteListingPercent: Int?
    /// Tests: how many times the source was listed.
    private(set) var listCount = 0
    private(set) var copyCount: [String: Int] = [:]

    init(id: String = "memory", displayName: String = "Memory card", items: [ImportItem], files: [String: Data]) {
        self.id = id
        self.displayName = displayName
        self.items = items
        self.files = files
    }

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] {
        listCount += 1
        progress(items.count)
        return items
    }

    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {}

    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? { nil }

    func metadata(for item: ImportItem) async -> ImportMetadata? { nil }

    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        beforeCopy?(item)
        try Task.checkCancellation()
        copyCount[item.id, default: 0] += 1
        if failingIDs.contains(item.id) { throw ImportSourceError.notAvailable(displayName) }
        if let error = errorsByID[item.id] { throw error }
        if cancelledIDs.contains(item.id) { throw CancellationError() }
        guard var data = files[item.id] else { throw ImportSourceError.unknownItem(item.filename) }
        if unstableIDs.contains(item.id), let count = copyCount[item.id], count > 1, !data.isEmpty {
            data[0] = data[0] &+ UInt8(truncatingIfNeeded: count)
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination)
        progress(Int64(data.count))
    }

    /// Tests: whether `readOriginalHash` reads without copying (a camera's source cannot).
    var readsWithoutCopying = true
    /// Tests: how many reads were hashed without a copy.
    private(set) var hashReadCount: [String: Int] = [:]

    func readOriginalHash(_ item: ImportItem) async throws -> String? {
        guard readsWithoutCopying else { return nil }
        beforeCopy?(item)
        try Task.checkCancellation()
        copyCount[item.id, default: 0] += 1
        hashReadCount[item.id, default: 0] += 1
        if failingIDs.contains(item.id) { throw ImportSourceError.notAvailable(displayName) }
        if let error = errorsByID[item.id] { throw error }
        if cancelledIDs.contains(item.id) { throw CancellationError() }
        guard var data = files[item.id] else { throw ImportSourceError.unknownItem(item.filename) }
        if unstableIDs.contains(item.id), let count = copyCount[item.id], count > 1, !data.isEmpty {
            data[0] = data[0] &+ UInt8(truncatingIfNeeded: count)
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func delete(_ items: [ImportItem]) async -> ImportDeleteReport {
        var report = ImportDeleteReport()
        for item in items {
            if undeletableIDs.contains(item.id) {
                report.failed.append((item.filename, "read-only"))
            } else {
                files[item.id] = nil
                report.deleted.append(item.id)
            }
        }
        return report
    }
}
