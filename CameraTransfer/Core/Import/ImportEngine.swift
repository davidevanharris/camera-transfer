import Foundation
import Photos
import CryptoKit

/// What a destination returns for a delivered unit. Delivery counts as verified only with a receipt.
struct ImportReceipt: Equatable, Sendable {
    /// Photos local identifier (Photos destination).
    var assetIdentifier: String?
    /// Final file locations (app folder / share staging).
    var files: [URL] = []
    /// Photos: what the read-back said (nil for other destinations and fakes: taken as confirmed
    /// when an identifier is present).
    var check: PhotosCheck? = nil
    /// Photos: the album the item went into, and why it is not in the wanted album.
    var album: String? = nil
    var albumID: String? = nil
    var albumProblem: String? = nil
    var notInAlbum = false
    /// Photos: seconds the read-back of this unit's whole change block took (the same on every
    /// receipt of a block; the engine counts it once per block).
    var blockReadBackSeconds: Double? = nil
    /// Photos: in Photos (found, right media type), its RAW still to be checked; not counted as
    /// imported before `confirmResources` says so.
    var resourcesPending = false
    /// Photos: found by existence (or name and time) only, never read back: recorded as imported
    /// but never verified (not deletable from the card, not "verified" for formatting).
    var existenceOnly = false

    /// Whether this receipt is a read-back confirmation for `kind` (other destinations: the copy).
    func isConfirmed(for kind: ImportDestinationKind) -> Bool {
        guard kind == .photos else { return true }
        return !existenceOnly && (check ?? .confirmed) == .confirmed
    }
}

/// One unit handed to a destination with its staged files.
struct ImportDeliveryRequest {
    var unit: ImportUnit
    var stagedFiles: [URL]
    var camera: CameraModel?
}

/// Where imported files go. Implementations take staged files (complete, size-verified copies).
protocol ImportDestination: AnyObject {
    var kind: ImportDestinationKind { get }
    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt
    /// Whether the destination consumes the staged files (moves them), so the engine must not delete them.
    var keepsStagedFiles: Bool { get }
    /// Whether `deliverBatch` creates several units in one atomic change (Photos).
    var supportsBatch: Bool { get }
    /// Adds every unit in one atomic change: either all of them are created or none (it throws).
    /// `willCommit` gets each unit's new identifier (unit id -> asset id) before the change is
    /// committed, so a crash in between can be checked on resume. Returns a receipt per unit id.
    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt]
    /// Whether an item with this identifier exists (nil: this app cannot tell, e.g. add-only access).
    func assetExists(_ identifier: String) -> Bool?
    /// Which of `identifiers` exist, with one read (nil: this app cannot tell).
    func existingAssets(_ identifiers: [String]) -> Set<String>?
    /// Items added to the destination since `since` that are these units (same original file name
    /// and capture time; for a RAW+JPEG pair also the RAW's name), with one read: unit id -> asset.
    /// For units journaled inside a change whose identifier was not found (nil: cannot tell).
    /// `excluding`: assets already recorded as other items of this import (never taken).
    func findAdded(_ units: [ImportUnit], since: Date, excluding: Set<String>) -> [String: String]?
    /// Whether `deliverBatch(_:willCommit:deferringResourceCheck:)` can leave a pair's RAW check
    /// for later (receipts with `resourcesPending`), to be done with `confirmResources`.
    var defersResourceCheck: Bool { get }
    func deliverBatch(_ batch: [ImportDeliveryRequest], willCommit: @escaping ([String: String]) -> Void,
                      deferringResourceCheck: Bool) async throws -> [String: ImportReceipt]
    /// The deferred checks, one read for all: unit id -> verdict; and the seconds it took.
    func confirmResources(_ pending: [(request: ImportDeliveryRequest, asset: String)]) async -> (checks: [String: PhotosCheck], seconds: Double)
}

extension ImportDestination {
    var supportsBatch: Bool { false }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        var receipts: [String: ImportReceipt] = [:]
        for request in batch {
            receipts[request.unit.id] = try await deliver(request.unit, stagedFiles: request.stagedFiles, camera: request.camera)
        }
        return receipts
    }

    func assetExists(_ identifier: String) -> Bool? { nil }

    func existingAssets(_ identifiers: [String]) -> Set<String>? {
        var found: Set<String> = []
        for identifier in identifiers {
            guard let exists = assetExists(identifier) else { return nil }
            if exists { found.insert(identifier) }
        }
        return found
    }

    func findAdded(_ units: [ImportUnit], since: Date, excluding: Set<String>) -> [String: String]? { [:] }

    var defersResourceCheck: Bool { false }

    func deliverBatch(_ batch: [ImportDeliveryRequest], willCommit: @escaping ([String: String]) -> Void,
                      deferringResourceCheck: Bool) async throws -> [String: ImportReceipt] {
        try await deliverBatch(batch, willCommit: willCommit)
    }

    func confirmResources(_ pending: [(request: ImportDeliveryRequest, asset: String)]) async -> (checks: [String: PhotosCheck], seconds: Double) {
        (Dictionary(pending.map { ($0.request.unit.id, PhotosCheck.confirmed) }, uniquingKeysWith: { first, _ in first }), 0)
    }
}

enum ImportDeliveryError: LocalizedError, Equatable {
    case noAsset
    /// Photos took the change but the read-back did not find the item (or all of it).
    case notKept(String)
    var errorDescription: String? {
        switch self {
        case .noAsset: return "Photos did not confirm that the item was created."
        case .notKept(let reason): return reason
        }
    }
}

/// Photos library (add-only by default; into the chosen album with Full library access). The access
/// check and the album are resolved once per destination (they were looked up for every item), and
/// several items go into one Photos change block.
final class PhotosImportDestination: ImportDestination {
    let kind = ImportDestinationKind.photos
    let keepsStagedFiles = false
    let supportsBatch = true
    private var accessChecked = false
    private var albumResolved = false
    private var album = PhotoAlbums.Target()
    let reader: PhotosAssetReading

    init(reader: PhotosAssetReading = LivePhotosReader()) {
        self.reader = reader
    }

    private func prepare() async throws -> PhotoAlbums.Target {
        if !accessChecked {
            if !PhotoAccess.canReadOwnAssets {
                guard await PhotoExporter.requestAddOnlyAccess() else { throw PhotoExportError.accessDenied }
            }
            accessChecked = true
        }
        if !albumResolved {
            album = await PhotoAlbums.resolveForImport()
            albumResolved = true
        }
        return album
    }

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let receipts = try await deliverBatch([ImportDeliveryRequest(unit: unit, stagedFiles: stagedFiles, camera: camera)],
                                              willCommit: { _ in })
        guard let receipt = receipts[unit.id] else { throw ImportDeliveryError.noAsset }
        return receipt
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest],
                      willCommit: @escaping ([String: String]) -> Void) async throws -> [String: ImportReceipt] {
        try await deliverBatch(batch, willCommit: willCommit, deferringResourceCheck: false)
    }

    var defersResourceCheck: Bool { true }

    private static func entry(_ request: ImportDeliveryRequest) -> PhotoExporter.BatchEntry {
        PhotoExporter.BatchEntry(id: request.unit.id,
                                 primary: request.stagedFiles[0],
                                 alternateRAW: request.stagedFiles.count > 1 ? request.stagedFiles[1] : nil,
                                 isVideo: request.unit.isVideo,
                                 camera: request.camera,
                                 captureDate: request.unit.primary.captureDate)
    }

    func confirmResources(_ pending: [(request: ImportDeliveryRequest, asset: String)]) async -> (checks: [String: PhotosCheck], seconds: Double) {
        await PhotoExporter.confirmResources(pending.map { (entry: PhotosImportDestination.entry($0.request), asset: $0.asset) },
                                             reader: reader)
    }

    func deliverBatch(_ batch: [ImportDeliveryRequest], willCommit: @escaping ([String: String]) -> Void,
                      deferringResourceCheck: Bool) async throws -> [String: ImportReceipt] {
        let album = try await prepare()
        let entries = batch.map(PhotosImportDestination.entry)
        let outcome = try await PhotoExporter.addBatch(entries, album: album, willCommit: willCommit, reader: reader,
                                                       deferResourceCheck: deferringResourceCheck)
        var receipts: [String: ImportReceipt] = [:]
        for (unitID, check) in outcome.checks {
            let missed = outcome.notInAlbum.contains(unitID)
            receipts[unitID] = ImportReceipt(assetIdentifier: outcome.identifiers[unitID], files: [], check: check,
                                             album: missed ? nil : outcome.albumTitle, albumID: outcome.albumID,
                                             albumProblem: missed ? outcome.albumProblem : nil, notInAlbum: missed,
                                             blockReadBackSeconds: outcome.verifySeconds,
                                             resourcesPending: outcome.resourcesPending.contains(unitID))
        }
        return receipts
    }

    func assetExists(_ identifier: String) -> Bool? {
        PhotoExporter.assetExists(identifier)
    }

    func existingAssets(_ identifiers: [String]) -> Set<String>? {
        guard reader.canRead else { return nil }
        return reader.existing(identifiers)
    }

    func findAdded(_ units: [ImportUnit], since: Date, excluding: Set<String>) -> [String: String]? {
        guard reader.canRead else { return nil }
        var stats = PhotosAddedFinder.Stats()
        let found = PhotosAddedFinder.find(units.map { PhotosAddedFinder.Wanted($0) }, since: since, excluding: excluding,
                                           candidates: PhotosAddedFinder.liveCandidates, stats: &stats)
        ImportLog.shared.append("Looked for \(units.count) items by name and capture time: \(stats.candidates) Photos items in their dates, "
                                + "\(stats.sameName) with the same name, \(stats.matched) the same item (\(stats.matchedOlder) changed before this import began)"
                                + (stats.samples.isEmpty ? "" : "; not matched: " + stats.samples.joined(separator: " | ")))
        return found
    }
}

/// The app's own Documents folder: `<Camera or Other camera>/Imported/<yyyy-MM-dd>/<file>`.
final class FolderImportDestination: ImportDestination {
    let kind: ImportDestinationKind
    let root: URL
    let keepsStagedFiles = true

    init(kind: ImportDestinationKind, root: URL) {
        self.kind = kind
        self.root = root
    }

    static let otherCameraFolder = "Other camera"

    static func folder(root: URL, camera: CameraModel?, date: Date) -> URL {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return root
            .appendingPathComponent(camera?.folderName ?? otherCameraFolder, isDirectory: true)
            .appendingPathComponent("Imported", isDirectory: true)
            .appendingPathComponent(formatter.string(from: date), isDirectory: true)
    }

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let fileManager = FileManager.default
        let directory = kind == .share
            ? root
            : FolderImportDestination.folder(root: root, camera: camera, date: unit.sortDate)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var result: [URL] = []
        for (file, item) in zip(stagedFiles, unit.items) {
            var target = directory.appendingPathComponent(LibraryStore.sanitize(item.filename, fallback: "file"))
            if fileManager.fileExists(atPath: target.path) {
                // The very same bytes already there (an earlier interrupted run): keep that copy. Name
                // and size alone prove nothing (Sony uncompressed RAWs all have one size), so the
                // contents are compared (finding 5); anything else gets a new name.
                if FolderImportDestination.sameContents(target, file) {
                    try? fileManager.removeItem(at: file)
                    result.append(target)
                    continue
                }
                let base = (item.filename as NSString).deletingPathExtension
                let ext = (item.filename as NSString).pathExtension
                target = ImportStagingJanitor.uniqueURL(for: ext.isEmpty ? base : "\(base)-\(UUID().uuidString.prefix(4)).\(ext)",
                                                        in: directory)
            }
            try fileManager.moveItem(at: file, to: target)
            let size = (try fileManager.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? -1
            if item.size > 0 && size != item.size {
                throw ImportSourceError.sizeMismatch(expected: item.size, actual: size)
            }
            result.append(target)
        }
        return ImportReceipt(assetIdentifier: nil, files: result)
    }

    /// Whether two local files hold the same bytes (size first, then SHA-256).
    static func sameContents(_ lhs: URL, _ rhs: URL) -> Bool {
        let fileManager = FileManager.default
        guard let left = (try? fileManager.attributesOfItem(atPath: lhs.path))?[.size] as? NSNumber,
              let right = (try? fileManager.attributesOfItem(atPath: rhs.path))?[.size] as? NSNumber,
              left.int64Value == right.int64Value,
              let leftHash = try? ImportChecksum.sha256(of: lhs),
              let rightHash = try? ImportChecksum.sha256(of: rhs) else { return false }
        return leftHash == rightHash
    }
}

// MARK: - Engine

struct ImportFailure: Identifiable, Equatable, Sendable {
    var unitID: String
    var name: String
    var reason: String
    /// Plain-language cause (nil for older records).
    var cause: ImportFailureCause? = nil
    /// The underlying system error, when there was one.
    var detail: ImportErrorDetail? = nil
    var phase: ImportPhase? = nil
    var id: String { unitID }
}

struct ImportRunSummary: Equatable, Sendable {
    var imported = 0
    var skippedAlreadyImported = 0
    var skippedForSpace: [ImportFailure] = []
    var failed: [ImportFailure] = []
    var cancelled = false
    /// Why the run stopped before the end (source gone, storage full, ...); nil when it ran through
    /// or was stopped by the user.
    var stopCause: ImportFailureCause?
    /// Why it stopped, in the words the summary shows (never a silent "stopped").
    var stopReason: ImportStopReason?
    /// Plain facts about why it stopped (nil when it ran through or you stopped it).
    var stopDiagnostics: ImportStopDiagnostics?
    var deletedFromSource = 0
    var deleteFailures: [String] = []
    var sharedFiles: [URL] = []
    /// Where the time went.
    var timings = ImportTimings()
    var mode: ImportPipelineMode = .oneAtATime
    /// Every unit of the run is off the card: copied into staging or in Photos, or was already
    /// imported (it can be removed; adding to Photos may go on). False when any unit failed to copy
    /// or was skipped (finding 1).
    var cardFinished = false
    /// Units of the run that were not copied off the card (failed, skipped for space or left to do).
    var cardNotCopied = 0
    /// Units left on the card: this run only added files already copied (no card connected), or the
    /// card's listing did not have them (it listed nothing or only part of its files, for example
    /// right after the phone was unlocked). They stay to do.
    var leftOnCard = 0
    /// Items whose copy stopped because the card or camera went away: still to do (Resume), not
    /// failed, and counted once (in what is left), not also as failures.
    var leftByDisconnect: [ImportFailure] = []
    /// Pairs in Photos whose RAW check could not run yet (checked again later; not imported).
    var rawCheckPending = 0
    /// Pairs in Photos whose RAW could not be confirmed after repeated checks (copies kept).
    var rawUnconfirmed = 0
    /// Of `imported`, items sent to Photos with add-only access (cannot be read back).
    var unconfirmed = 0
    /// Of `imported`, items whose "already imported" record could not be written yet (kept in memory
    /// and in the session's journal until it can be). Never a success while above 0.
    var notRecorded = 0
    /// Files, RAW+JPEG pairs and videos among `imported` (for counts people can reconcile).
    var importedFiles = 0
    var importedPairs = 0
    var importedVideos = 0
    /// The album the items actually went into (nil: none).
    var albumTitle: String?
    var albumID: String?
    /// Why some items are not in the album the settings name, and those items.
    var albumProblem: String?
    var notInAlbumAssets: [String] = []

    /// "12 items (17 files: 5 RAW+JPEG pairs)"
    var countsLine: String? {
        guard imported > 0, importedFiles > 0 else { return nil }
        return ImportCounts.line(items: imported, files: importedFiles, pairs: importedPairs, videos: importedVideos)
    }

    var line: String {
        var first = "\(imported.formatted()) imported"
        if importedFiles > imported || importedVideos > 0 {
            var details: [String] = []
            if importedPairs > 0 { details.append(importedPairs == 1 ? "1 RAW+JPEG pair" : "\(importedPairs.formatted()) RAW+JPEG pairs") }
            if importedVideos > 0 { details.append(PhotosWording.videos(importedVideos)) }
            first += " (\(PhotosWording.files(importedFiles))\(details.isEmpty ? "" : ": " + details.joined(separator: ", ")))"
        }
        var parts = [first]
        if unconfirmed > 0 { parts.append("\(unconfirmed.formatted()) of them \(PhotosWording.addOnlyNote)") }
        if skippedAlreadyImported > 0 { parts.append("\(skippedAlreadyImported.formatted()) already imported") }
        if !skippedForSpace.isEmpty { parts.append("\(skippedForSpace.count.formatted()) skipped (not enough space)") }
        if !failed.isEmpty { parts.append("\(failed.count.formatted()) failed") }
        if notRecorded > 0 { parts.append("\(notRecorded.formatted()) not recorded as imported yet") }
        if leftOnCard > 0 { parts.append("\(leftOnCard.formatted()) still on the card") }
        if !leftByDisconnect.isEmpty { parts.append("\(leftByDisconnect.count.formatted()) still to do (the card was disconnected)") }
        if rawCheckPending > 0 { parts.append("\(rawCheckPending == 1 ? "1 pair" : "\(rawCheckPending.formatted()) pairs"): RAW check pending") }
        if rawUnconfirmed > 0 { parts.append("\(rawUnconfirmed == 1 ? "1 pair" : "\(rawUnconfirmed.formatted()) pairs"): in Photos, RAW not confirmed") }
        if deletedFromSource > 0 { parts.append("\(deletedFromSource.formatted()) deleted from the card") }
        if !deleteFailures.isEmpty { parts.append("\(deleteFailures.count.formatted()) could not be deleted") }
        var text = parts.joined(separator: ", ") + "."
        if let albumProblem { text += " " + albumProblem }
        if let stopReason {
            text += " " + stopReason.sentence
        } else if cancelled || stopCause != nil {
            text += " " + ImportStopReason.interrupted.sentence
        }
        return text
    }

    /// Items that did not go through (failed or skipped for space).
    var notImportedCount: Int { failed.count + skippedForSpace.count }

    /// The run did everything it was asked to: nothing failed, was skipped, stopped or left on the
    /// card, and something was imported or found already imported. "0 imported." is never a success
    /// (it was shown as one after a resume whose card listed none of the files still to do).
    var isSuccess: Bool {
        stopReason == nil && stopCause == nil && !cancelled && failed.isEmpty && skippedForSpace.isEmpty
            && leftOnCard == 0 && leftByDisconnect.isEmpty && notRecorded == 0 && (imported > 0 || skippedAlreadyImported > 0)
    }

    /// The main cause to report: why it stopped, else the most common per-item cause.
    var mainCause: ImportFailureCause? {
        if let stopCause { return stopCause }
        if !skippedForSpace.isEmpty { return skippedForSpace[0].cause ?? .storageFull(needed: nil, free: nil) }
        let causes = failed.compactMap(\.cause)
        guard !causes.isEmpty else {
            if !leftByDisconnect.isEmpty { return .sourceDisconnected }
            return cancelled ? .cancelled : nil
        }
        var counts: [String: (Int, ImportFailureCause)] = [:]
        for cause in causes {
            let key = cause.title
            counts[key] = ((counts[key]?.0 ?? 0) + 1, cause)
        }
        return counts.values.max { $0.0 < $1.0 }?.1
    }
}

struct ImportProgressSnapshot: Equatable, Sendable {
    /// Units finished (in Photos, already imported, skipped or failed).
    var unitsDone = 0
    var unitsTotal = 0
    /// Bytes of finished units (the overall progress).
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0
    var currentName = ""
    /// Reading the card: units and bytes handled so far (copied, skipped or failed).
    var cardUnitsDone = 0
    /// Files of those units (a RAW + JPEG pair is 2 files), for Details ("474 of 828 files").
    var cardFilesDone = 0
    var cardBytesDone: Int64 = 0
    /// Of `cardBytesDone` and `bytesDone`: bytes of units finished with no work (already imported,
    /// already copied, skipped, found in Photos). Time left is measured without them: a resume that
    /// skips half the card in a second is not a fast card.
    var cardBytesSkipped: Int64 = 0
    var bytesSkipped: Int64 = 0
    var cardFinished = false
    /// Card reading ended (whether or not every file was copied).
    var cardStageEnded = false
    /// Units card reading ended without copying (failed, skipped for space, left to do).
    var cardNotCopied = 0
    /// Units added to Photos (the destination) in this run, and their bytes.
    var deliveredUnits = 0
    var deliveredBytes: Int64 = 0
    /// Pairs in Photos whose RAW check has not run yet ("Checking RAWs: N pairs").
    var rawChecksWaiting = 0
    /// Ordinal of this snapshot within the run (later is newer).
    var sequence = 0
    /// `currentName` names a block of several items being added, not one file.
    var currentIsBatch = false
    var mode: ImportPipelineMode = .oneAtATime
}

/// A read that was tried again and did not work: the system's error, how many reads were made, and
/// whether the source's root was still there (only used inside the engine).
struct ImportReadFailure: Error {
    var underlying: Error
    var attempts: Int
    var rootReachable: Bool?
    /// The root stayed out of reach for the whole grace period.
    var sustainedLoss: Bool
}

enum ImportVerificationError: LocalizedError {
    case checksumMismatch(String)
    var errorDescription: String? {
        switch self {
        case .checksumMismatch(let name):
            return "\(name) read differently twice from the card, so the copy was not trusted."
        }
    }
}

/// Streaming SHA-256 of a local file.
enum ImportChecksum {
    static func sha256(of url: URL, chunkSize: Int = 8 * 1024 * 1024, isCancelled: () -> Bool = { false }) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            if isCancelled() { throw CancellationError() }
            let chunk = try autoreleasepool { try handle.read(upToCount: chunkSize) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// A unit whose files are complete in the staging folder.
struct StagedImportUnit {
    var unit: ImportUnit
    var files: [URL]
    var record: StagedUnitRecord
    var directory: URL
}

/// Hands staged units from card reading to the Photos stage. One producer, one consumer. The lock
/// is only taken in synchronous helpers (never across a suspension point).
final class StagedUnitQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: [StagedImportUnit] = []
    private var finished = false
    private var takeWaiter: CheckedContinuation<Void, Never>?
    private var drainWaiter: CheckedContinuation<Void, Never>?

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var count: Int { locked { buffer.count } }

    func push(_ unit: StagedImportUnit) {
        let waiter: CheckedContinuation<Void, Never>? = locked {
            buffer.append(unit)
            let waiter = takeWaiter
            takeWaiter = nil
            return waiter
        }
        waiter?.resume()
    }

    /// No more units will come.
    func finish() {
        let waiters: [CheckedContinuation<Void, Never>] = locked {
            finished = true
            let result = [takeWaiter, drainWaiter].compactMap { $0 }
            takeWaiter = nil
            drainWaiter = nil
            return result
        }
        for waiter in waiters { waiter.resume() }
    }

    private enum TakeResult {
        case units([StagedImportUnit])
        case done
        case wait
    }

    private func tryTake(maxUnits: Int, maxBytes: Int64) -> (TakeResult, CheckedContinuation<Void, Never>?) {
        locked {
            if !buffer.isEmpty {
                var taken: [StagedImportUnit] = []
                var bytes: Int64 = 0
                while let next = buffer.first, taken.count < maxUnits,
                      taken.isEmpty || bytes + next.unit.totalSize <= maxBytes {
                    taken.append(buffer.removeFirst())
                    bytes += next.unit.totalSize
                }
                let drain = drainWaiter
                drainWaiter = nil
                return (.units(taken), drain)
            }
            return (finished ? .done : .wait, nil)
        }
    }

    /// Registers the consumer's wait; false when something arrived (or it finished) meanwhile.
    private func registerTake(_ continuation: CheckedContinuation<Void, Never>) -> Bool {
        locked {
            if !buffer.isEmpty || finished { return false }
            takeWaiter = continuation
            return true
        }
    }

    /// Waits for at least one unit, then takes as many as are ready up to the limits (at least one).
    /// Empty when finished and drained.
    func take(maxUnits: Int, maxBytes: Int64) async -> [StagedImportUnit] {
        while true {
            let (result, drain) = tryTake(maxUnits: maxUnits, maxBytes: maxBytes)
            drain?.resume()
            switch result {
            case .units(let units): return units
            case .done: return []
            case .wait:
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    if !registerTake(continuation) { continuation.resume() }
                }
            }
        }
    }

    private func registerDrain(_ continuation: CheckedContinuation<Void, Never>) -> (Bool, CheckedContinuation<Void, Never>?) {
        locked {
            if finished || buffer.isEmpty { return (false, nil) }
            let previous = drainWaiter
            drainWaiter = continuation
            return (true, previous)
        }
    }

    private func takeDrainWaiter() -> CheckedContinuation<Void, Never>? {
        locked {
            let drain = drainWaiter
            drainWaiter = nil
            return drain
        }
    }

    /// Waits until the consumer takes something (or the queue finishes), or `timeout` passes.
    func waitForDrain(timeout: TimeInterval) async {
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            // Cancelled once its own wait ended: never wake a later caller's wait (audit finding 14).
            guard !Task.isCancelled else { return }
            self?.takeDrainWaiter()?.resume()
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let (registered, previous) = registerDrain(continuation)
            previous?.resume()
            if !registered { continuation.resume() }
        }
        timer.cancel()
    }
}

/// Free space, measured at most every few seconds (the system call can be slow) and estimated in
/// between from the bytes staged and released.
final class ImportSpaceGauge: @unchecked Sendable {
    private let lock = NSLock()
    private let measure: () -> Int64?
    private let interval: TimeInterval
    private var lastValue: Int64?
    private var lastTime: Date?
    private var delta: Int64 = 0

    init(measure: @escaping () -> Int64?, interval: TimeInterval = 5) {
        self.measure = measure
        self.interval = interval
    }

    var available: Int64? {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        if lastTime == nil || now.timeIntervalSince(lastTime ?? now) >= interval {
            lastValue = measure()
            lastTime = now
            delta = 0
        }
        return lastValue.map { $0 - delta }
    }

    func used(_ bytes: Int64) {
        lock.lock()
        delta += bytes
        lock.unlock()
    }

    func released(_ bytes: Int64) {
        lock.lock()
        delta -= bytes
        lock.unlock()
    }
}

/// The identifiers a change handed out before it was committed (set inside the change block).
private final class HandedIdentifiers: @unchecked Sendable {
    private let lock = NSLock()
    private var identifiers: [String: String]?
    var value: [String: String]? { lock.lock(); defer { lock.unlock() }; return identifiers }
    func set(_ new: [String: String]) { lock.lock(); identifiers = new; lock.unlock() }
}

/// The run's mutable state, shared by the card stage and the Photos stage (lock-protected).
private final class ImportRunBox: @unchecked Sendable {
    let lock = NSLock()
    var state: ImportSessionState
    var summary = ImportRunSummary()
    var snapshot = ImportProgressSnapshot()
    var disconnectsInARow = 0
    /// When a read from the card last worked, the last read error, and its file (for "What happened").
    var lastGoodRead: Date?
    var lastReadError: ImportErrorDetail?
    var lastReadFile: String?
    var lastReadAttempts: Int?
    /// Set when a stage decided the whole run must stop (the other stage stops too).
    var stopAll = false
    /// Set when card reading must stop (the Photos stage may still finish what is staged).
    var stopCard = false
    var lastProgress = Date.distantPast
    /// Counts the progress snapshots handed out (so a late one is never shown after a newer one).
    var sequence = 0
    /// Units journaled inside a Photos change whose asset was not found yet: decided after the
    /// bounded re-checks, before anything of them is added again (index in `todo`, unit).
    var deferredInFlight: [(index: Int, unit: ImportUnit)] = []
    /// In-flight asset identifiers found so far (re-checks of the change the killed app made).
    var inFlightFound: Set<String> = []
    /// The re-checks are over (`inFlightFound` is final).
    var inFlightSettled = true
    /// Files this run has put in the destination (the ledger snapshot the run started with does not
    /// have them): the same file listed twice is not imported twice (audit finding 15).
    var doneThisRun = LedgerProvider(identities: [])
    /// The destination answered the first look for those assets (it can read them).
    var inFlightReadable = false
    /// The unit whose read just failed because the source was out of reach while the app was away
    /// (`ImportAwayPolicy`): it is tried again once the app is in front, not failed.
    var heldUnit: String?
    /// Photos changes refused while the phone was locked: still staged and to do, added again after unlock.
    var heldDeliveries: [StagedImportUnit] = []
    /// The smallest item still planned in this run (bytes).
    var smallestUnitSize: Int64 = 0
    /// Of those, the ones Photos refused after the change was handed to it (its asset identifier and the
    /// error): Photos may hold them all the same, so after unlock they are looked for before any new add.
    var heldHanded: [String: (asset: String, error: Error)] = [:]
    /// Said once per wait in the log.
    var awayLogged = false

    init(state: ImportSessionState) {
        self.state = state
    }

    func sync<T>(_ body: (ImportRunBox) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(self)
    }
}

/// Runs an import. Two methods share the same steps:
///
/// - `.oneAtATime`: each unit is copied off the card into staging, verified, added to Photos,
///   recorded, and its staged copy deleted before the next one (least space).
/// - `.pipelined` (default for cards): stage A reads the card continuously into the app's staging
///   folder; stage B adds staged units to Photos alongside, several per Photos change block (one
///   block at a time). Card reading only waits for Photos when free space would fall below the
///   reserve. Staged files and the journal survive the app being closed, so stage B can finish
///   later without the card; nothing is removed from staging before Photos confirmed the asset.
///
/// A failure is recorded and the next unit continues. Finished units are never imported again on
/// resume: the ledger, the journal and (for a change that may have been committed when the app
/// ended) an existence check of the Photos asset guard against it.
final class ImportEngine {
    let source: ImportSource
    let destination: ImportDestination
    let journal: ImportJournal
    let ledger: ImportLedger
    let log: ImportLog
    let stagingRoot: URL
    let freeSpace: () -> Int64?
    /// Where "also keep a copy" puts files (nil: not wanted).
    let keepCopyRoot: URL?
    /// The folder that holds "Recovered imports" (the app's Documents, shown in Files): staged files
    /// the engine can no longer use go there, never deleted.
    var recoveredRoot: URL
    /// Photos change blocks hold at most this many units and about this many bytes.
    var batchUnits = 20
    var batchBytes: Int64 = 500_000_000
    /// How often progress is handed out (the UI updates on the main actor for each call).
    var progressInterval: TimeInterval = 0.2
    /// A change the app was inside when it ended may be committed by Photos after the relaunch:
    /// its assets are looked for at once and again after these pauses (0, 2, 5 and 10 s), while
    /// other units go on, before an item is taken as not added.
    var inFlightRecheckDelays: [TimeInterval] = [2, 3, 5]
    /// A RAW check Photos has not answered in this long is left for later.
    var rawCheckTimeout: TimeInterval = 20
    /// A RAW that Photos says it did not keep is asked about again after this pause (Photos may still be
    /// taking the file in), and once more at the end of the run, before anything is concluded.
    var rawRecheckDelay: TimeInterval = 5
    var sleep: PhotosVerifier.Sleeper = PhotosVerifier.realSleep
    /// A failed read of one file is retried, and a card that is out of reach is waited for, this way
    /// (sources that can check their root only; see `ImportSource.supportsReadRetry`).
    var readRetry: ImportReadRetryPolicy = .standard
    var readSleep: @Sendable (TimeInterval) async -> Void = { seconds in
        guard seconds > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
    /// What the app was doing (in front, locked), for "What happened".
    var appFacts: @Sendable () -> ImportAppFacts = { ImportAppStateMonitor.shared.facts }

    init(source: ImportSource, destination: ImportDestination, journal: ImportJournal = .shared,
         ledger: ImportLedger = .shared, log: ImportLog = .shared, stagingRoot: URL = ImportPaths.staging,
         freeSpace: @escaping () -> Int64? = ImportSpace.availableBytes, keepCopyRoot: URL? = nil) {
        self.source = source
        self.destination = destination
        self.journal = journal
        self.ledger = ledger
        self.log = log
        self.stagingRoot = stagingRoot
        self.freeSpace = freeSpace
        self.keepCopyRoot = keepCopyRoot
        if stagingRoot.standardizedFileURL.path == ImportPaths.staging.standardizedFileURL.path,
           let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            self.recoveredRoot = documents
        } else {
            // Tests and other staging roots: beside the staging folder.
            self.recoveredRoot = stagingRoot.deletingLastPathComponent()
        }
    }

    static func camera(for unit: ImportUnit) -> CameraModel? {
        unit.items.lazy.compactMap { CameraModel.fromEXIF(make: nil, model: $0.cameraModelName) }.first
    }

    /// Starts a new session (journal header) for `units`. Other sessions' records and staged files
    /// are never touched (finding 3): an unfinished import keeps its copies until it is finished or
    /// discarded with a confirmation.
    func begin(units: [ImportUnit], options: ImportOptions) throws -> ImportSessionState {
        let header = ImportSessionState.Header(sessionID: UUID().uuidString,
                                               sourceID: source.id,
                                               sourceName: source.displayName,
                                               options: options,
                                               units: units.map { $0.items.map(\.id) },
                                               unitNames: units.map(\.name),
                                               startedAt: Date(),
                                               sourceVolume: source.volumeIdentity,
                                               unitBytes: units.map(\.totalSize),
                                               unitCaptureDates: units.map { unit in
                                                   unit.items.compactMap { item in
                                                       item.captureDate ?? item.modified.map { CaptureTimeReader.cameraClock(fromLocal: $0) }
                                                   }.min()
                                               })
        try journal.begin(header)
        log.append("Import started from \(source.displayName): \(units.count) items to \(options.destination.label)")
        return ImportSessionState(header: header)
    }

    /// The staging folder of a session.
    func stagingDirectory(for sessionID: String) -> URL {
        stagingRoot.appendingPathComponent(ImportJournal.folderName(sessionID), isDirectory: true)
    }

    /// Runs (or resumes) `state`. `units` must contain the session's units (looked up by id).
    ///
    /// - Parameters:
    ///   - mode: `.pipelined` reads the card and adds to Photos side by side.
    ///   - reserve: free space card reading leaves untouched while Photos catches up (pipeline).
    ///   - stagedOnly: only add units already staged (the card is not connected); the rest stay to do.
    ///   - unlistedStayOnCard: units still to do that are missing from `units` (the card listed
    ///     nothing or only part of its files, and no staged copy exists) are counted as left on the
    ///     card, keep the card stage from claiming the card is done, and (with the card) stop the run
    ///     as "card disconnected", instead of being dropped silently (the import screen passes true).
    ///   - changedOnCard: units still to do whose files the card lists with other sizes than this
    ///     import recorded (`ImportResumeUnits.changedOnCard`): they fail with a reason instead of
    ///     stopping the run as "card disconnected".
    ///   - stopRequest: who asked to stop, when `isCancelled` turns true (for the stop reason).
    ///   - onCardFinished: every unit of the run is off the card (called once, from any thread).
    func run(state initial: ImportSessionState,
             units: [ImportUnit],
             includeFailed: Bool = false,
             mode: ImportPipelineMode = .oneAtATime,
             reserve: Int64 = 0,
             stagedOnly: Bool = false,
             retryUncertain: Bool = false,
             unlistedStayOnCard: Bool = false,
             recheckRAWUnconfirmed: Bool = false,
             changedOnCard: Set<String> = [],
             isCancelled: @escaping () -> Bool,
             stopRequest: @escaping () -> ImportStopRequest? = { nil },
             onProgress: @escaping (ImportProgressSnapshot, ImportSessionState) -> Void,
             beforeUnit: @escaping (ImportUnit) -> Void = { _ in },
             afterUnit: @escaping (ImportUnit) -> Void = { _ in },
             onCardFinished: @escaping () -> Void = {}) async -> (ImportRunSummary, ImportSessionState) {
        let started = Date()
        let box = ImportRunBox(state: initial)
        let options = initial.header.options
        var unitByID = Dictionary(units.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A unit already copied off the card never needs the card: its staged copy stands in for a
        // missing listing entry, so losing the card (or a partial listing) can never turn it into
        // "still on the card".
        for (id, record) in initial.stagedRecords where unitByID[id] == nil { unitByID[id] = record.unit }
        let wanted = initial.remaining(includingFailed: includeFailed)
        let todo = wanted.compactMap { unitByID[$0] }
        // Units to do that neither the card's listing nor a staged copy provided stay on the card and
        // are said to (they were dropped silently: "0 imported." looked like a finished import).
        let changed = unlistedStayOnCard ? wanted.filter { unitByID[$0] == nil && changedOnCard.contains($0) } : []
        let unlisted = unlistedStayOnCard ? wanted.filter { unitByID[$0] == nil && !changedOnCard.contains($0) } : []
        // Changed files are not copied either: the card stage cannot say it is done (outside review R1 #25).
        let cardUnitIDs = todo.map(\.id) + unlisted + changed
        box.summary.leftOnCard = unlisted.count
        box.summary.mode = mode
        box.snapshot = ImportProgressSnapshot(unitsDone: 0, unitsTotal: todo.count,
                                              bytesDone: 0, bytesTotal: ImportPlanner.totalSize(todo), mode: mode)
        let ledgerStart = Date()
        let ledgerIndex = ledger.provider(forImportTo: options.destination)
        box.summary.timings.duplicateCheckSeconds += Date().timeIntervalSince(ledgerStart)
        let staging = stagingDirectory(for: initial.header.sessionID)
        let gauge = ImportSpaceGauge(measure: freeSpace)
        // Each unit's staging folder is named after its place in the session (stable across runs, so a
        // resumed run never clears another unit's staged files).
        let folderIndex = Dictionary(initial.unitIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let rawChecks = RAWCheckQueue()
        // Units the app was adding to Photos when it ended (identifiers journaled, outcome unknown).
        // Photos may commit that change after the relaunch, so a missing asset is looked for again
        // over a bounded window while other units go on; none of them is added before that.
        var inFlight: [String: String] = [:]
        for unit in todo {
            if case .delivering(let asset?) = initial.status(of: unit.id) { inFlight[unit.id] = asset }
        }
        var inFlightChecks: Task<Void, Never>?
        if !inFlight.isEmpty, let found = destination.existingAssets(Array(Set(inFlight.values)).sorted()) {
            box.sync { box in
                box.inFlightFound = found
                box.inFlightReadable = true
            }
            let missing = Array(Set(inFlight.values).subtracting(found)).sorted()
            if !missing.isEmpty {
                box.sync { $0.inFlightSettled = false }
                let delays = inFlightRecheckDelays
                let pause = sleep
                let destination = self.destination
                log.append("\(missing.count) of \(inFlight.count) items that were inside a Photos change when the app ended are not in Photos yet; looking again for \(ImportDurationText.short(delays.reduce(0, +))) before adding any of them")
                inFlightChecks = Task {
                    var left = missing
                    for delay in delays where !left.isEmpty {
                        await pause(delay)
                        let now = destination.existingAssets(left) ?? []
                        box.sync { $0.inFlightFound.formUnion(now) }
                        left.removeAll { now.contains($0) }
                    }
                    box.sync { $0.inFlightSettled = true }
                }
            }
        }
        // Units to do that Photos may already hold under an identifier the journal knew: asked of Photos
        // once, for all of them. One that is there is never added a second time.
        var priorAssets: [String: String] = [:]
        for unit in todo {
            if case .delivering = initial.status(of: unit.id) { continue }
            if let asset = initial.knownAssets[unit.id] { priorAssets[unit.id] = asset }
        }
        // The smallest item of this run: when not even it fits, the device is full (`stage`).
        box.sync { $0.smallestUnitSize = todo.map(\.totalSize).min() ?? 0 }
        let priorFound: Set<String> = priorAssets.isEmpty ? []
            : (destination.existingAssets(Array(Set(priorAssets.values)).sorted()) ?? [])
        let context = RunContext(sessionID: initial.header.sessionID, retryUncertain: retryUncertain, box: box, options: options, staging: staging, gauge: gauge, ledgerIndex: ledgerIndex,
                                 folderIndex: folderIndex, sessionStart: initial.header.startedAt, inFlightChecks: inFlightChecks,
                                 deferResources: mode == .pipelined && destination.defersResourceCheck,
                                 rawChecks: rawChecks, priorAssets: priorAssets, priorFound: priorFound,
                                 isCancelled: isCancelled, onProgress: onProgress, beforeUnit: beforeUnit, afterUnit: afterUnit)
        // Files that changed on the card since the import began are not this import's files any more:
        // those units fail with the reason (they stay only on the card), and the rest goes on.
        for unitID in changed {
            let reason = ImportResumeUnits.changedOnCardReason
            let index = initial.header.units.firstIndex { $0.joined(separator: "+") == unitID }
            let name = index.flatMap { initial.header.unitNames.indices.contains($0) ? initial.header.unitNames[$0] : nil } ?? unitID
            record(unitID, .failed(reason), context: context)
            box.sync { $0.summary.failed.append(ImportFailure(unitID: unitID, name: name, reason: reason,
                                                              cause: .readError(file: name), phase: .checking)) }
            log.append("\(name): \(reason)")
        }
        try? FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        var backupValues = URLResourceValues()
        backupValues.isExcludedFromBackup = true
        var stagingFolder = stagingRoot
        try? stagingFolder.setResourceValues(backupValues)

        emitProgress(context, force: true)
        // RAW checks run beside the import, never in its way; pairs left pending by an earlier run
        // (their copies kept in staging) are checked first.
        let rawWorker = Task { await self.runRAWChecks(rawChecks, context: context) }
        for id in initial.rawCheckPendingIDs + (recheckRAWUnconfirmed ? initial.rawUnconfirmedIDs : []) {
            let known: String?
            switch initial.status(of: id) {
            case .rawCheckPending(let asset), .inPhotosRAWUnconfirmed(let asset): known = asset
            default: known = nil
            }
            guard let asset = known, let record = initial.stagedRecords[id],
                  let staged = existingStaged(record, unit: unitByID[id] ?? record.unit, staging: staging) else { continue }
            box.sync { $0.snapshot.rawChecksWaiting += 1 }
            rawChecks.enqueue(RAWCheckJob(staged: staged, asset: asset,
                                          receipt: ImportReceipt(assetIdentifier: asset, files: [], check: .confirmed)))
        }
        switch mode {
        case .oneAtATime:
            for (index, unit) in todo.enumerated() {
                if shouldStopCard(context) { break }
                guard let staged = await stageHolding(unit, index: index, context: context, stagedOnly: stagedOnly) else { continue }
                await deliver([staged], context: context)
                await redeliverHeld(context)
                afterUnit(unit)
                if box.sync({ $0.stopAll }) { break }
            }
            if !shouldStopCard(context) {
                for (index, unit) in await settleInFlight(context) {
                    if shouldStopCard(context) { break }
                    guard let staged = await stageHolding(unit, index: index, context: context, stagedOnly: stagedOnly,
                                                   inFlightSettled: true) else { continue }
                    await deliver([staged], context: context)
                    await redeliverHeld(context)
                    afterUnit(unit)
                    if box.sync({ $0.stopAll }) { break }
                }
            }
            box.sync { box in
                let notCopied = ImportCardStage.notCopied(cardUnitIDs, state: box.state)
                box.snapshot.cardNotCopied = notCopied
                box.snapshot.cardStageEnded = true
                box.snapshot.cardFinished = notCopied == 0 && !box.stopCard && !box.stopAll
            }
        case .pipelined:
            let queue = StagedUnitQueue()
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    for (index, unit) in todo.enumerated() {
                        if self.shouldStopCard(context) { break }
                        // Card reading waits only when staging would eat into the reserve.
                        var waitStart: Date?
                        while ImportPipelinePlan.shouldWait(size: unit.totalSize, free: gauge.available,
                                                            reserve: reserve, queuedUnits: queue.count),
                              !self.shouldStopCard(context) {
                            if waitStart == nil { waitStart = Date() }
                            await queue.waitForDrain(timeout: 5)
                        }
                        if let waitStart {
                            box.sync { $0.summary.timings.cardWaitingSeconds += Date().timeIntervalSince(waitStart) }
                        }
                        if self.shouldStopCard(context) { break }
                        if let staged = await self.stageHolding(unit, index: index, context: context, stagedOnly: stagedOnly) {
                            queue.push(staged)
                        }
                    }
                    // Units that were inside a Photos change when the app ended: decided once the
                    // re-checks are over; only those Photos never got are added (again).
                    if !self.shouldStopCard(context) {
                        for (index, unit) in await self.settleInFlight(context) {
                            if self.shouldStopCard(context) { break }
                            if let staged = await self.stageHolding(unit, index: index, context: context, stagedOnly: stagedOnly,
                                                             inFlightSettled: true) {
                                queue.push(staged)
                            }
                        }
                    }
                    // "Off the card" only when every unit is copied, in Photos or already imported
                    // (finding 1): a read error, a checksum mismatch or a skip for space means the
                    // card still holds the only copy of something.
                    let (finished, notCopied) = box.sync { box -> (Bool, Int) in
                        let notCopied = ImportCardStage.notCopied(cardUnitIDs, state: box.state)
                        box.snapshot.cardNotCopied = notCopied
                        box.snapshot.cardStageEnded = true
                        box.snapshot.cardFinished = notCopied == 0 && !box.stopCard && !box.stopAll
                        return (box.snapshot.cardFinished, notCopied)
                    }
                    if finished && !stagedOnly {
                        self.log.append("All files of this import are off the card; adding to Photos continues")
                        onCardFinished()
                    } else if notCopied > 0 && !stagedOnly {
                        self.log.append("Card reading ended with \(notCopied) items not copied off the card")
                    }
                    self.emitProgress(context, force: true)
                    queue.finish()
                }
                group.addTask {
                    while true {
                        if box.sync({ $0.stopAll }) || isCancelled() { break }
                        let waitStart = Date()
                        let batch = await queue.take(maxUnits: self.batchUnits, maxBytes: self.batchBytes)
                        let waited = Date().timeIntervalSince(waitStart)
                        box.sync { $0.summary.timings.photosWaitingSeconds += waited }
                        if batch.isEmpty { break }
                        if box.sync({ $0.stopAll }) || isCancelled() {
                            // Stays staged; Resume adds it.
                            break
                        }
                        await self.deliver(batch, context: context)
                        await self.redeliverHeld(context)
                        for staged in batch { afterUnit(staged.unit) }
                    }
                    // Wake the card stage if it waits for space.
                    queue.finish()
                }
            }
        }

        // The RAW checks still running: at most one watched read (bounded); what is left stays
        // "RAW check pending" for later.
        rawChecks.finish()
        await rawWorker.value
        box.sync { box in
            box.summary.rawCheckPending = box.state.rawCheckPendingIDs.count
            box.summary.rawUnconfirmed = box.state.rawUnconfirmedIDs.count
            box.snapshot.rawChecksWaiting = box.summary.rawCheckPending
        }
        // A record that could not be written earlier in the run and was written with a later one is not
        // "not recorded" any more.
        if box.sync({ $0.summary.notRecorded > 0 }), !ledger.hasUnsaved {
            box.sync { $0.summary.notRecorded = 0 }
        }
        // Clean up: the session's staging folder goes once nothing staged is left in it.
        let leftStaged = box.sync { !$0.state.stagedRecords.isEmpty }
        if !leftStaged { try? FileManager.default.removeItem(at: staging) }

        // Only the copies already here were added: what is still on the card waits for the card. That
        // is "the card is not here", never "not found on the card" (the card was not read at all), and
        // the import continues by itself when the card is back.
        if stagedOnly, box.sync({ $0.summary.leftOnCard > 0 || !unlisted.isEmpty }) {
            box.sync { box in
                if box.summary.stopCause == nil { box.summary.stopCause = .sourceDisconnected }
            }
            log.append("Added the copies already here; the rest waits for \(source.displayName)")
        }
        if !unlisted.isEmpty {
            log.append("\(unlisted.count) items of this import were not in the card's listing; they stay to do")
            // With the card: the card did not provide them, so the run did not finish.
            if !stagedOnly {
                box.sync { box in
                    if box.summary.stopCause == nil { box.summary.stopCause = .sourceDisconnected }
                }
            }
        }

        let request = stopRequest()
        let endFacts = stopFacts(context, file: box.sync { $0.lastReadFile }, error: box.sync { $0.lastReadError },
                                 attempts: box.sync { $0.lastReadAttempts })
        box.sync { box in
            // Stopped with work left (a Stop after the last item is not a stop).
            if isCancelled() && !box.state.remaining(includingFailed: false).isEmpty { box.summary.cancelled = true }
            box.summary.stopReason = ImportStopReason.resolve(cancelled: box.summary.cancelled,
                                                              request: box.summary.cancelled ? (request ?? .user) : nil,
                                                              stopCause: box.summary.stopCause)
            if let reason = box.summary.stopReason, reason != .userStopped, box.summary.stopDiagnostics == nil {
                box.summary.stopDiagnostics = endFacts
                self.log.append(endFacts.line)
            }
            box.summary.cardFinished = box.snapshot.cardFinished
            box.summary.cardNotCopied = box.snapshot.cardStageEnded
                ? box.snapshot.cardNotCopied
                : ImportCardStage.notCopied(cardUnitIDs, state: box.state)
            box.summary.timings.wallSeconds += Date().timeIntervalSince(started)
            box.snapshot.currentName = ""
        }
        emitProgress(context, force: true)
        let (summary, state) = box.sync { ($0.summary, $0.state) }
        log.append("Import \(summary.stopReason == nil ? "finished" : "stopped") (\(mode.rawValue)): \(summary.line)")
        log.append(summary.timings.logLine)
        return (summary, state)
    }

    // MARK: Run internals

    private struct RunContext {
        let sessionID: String
        let retryUncertain: Bool
        let box: ImportRunBox
        let options: ImportOptions
        let staging: URL
        let gauge: ImportSpaceGauge
        let ledgerIndex: LedgerProvider
        let folderIndex: [String: Int]
        /// When the session began (items it added to Photos were created after this).
        let sessionStart: Date
        /// The re-checks of a change the app was inside when it ended (nil: none needed).
        let inFlightChecks: Task<Void, Never>?
        /// Pairs' RAW checks are deferred (pipelined Photos stage only).
        let deferResources: Bool
        /// Where deferred RAW checks wait for the worker.
        let rawChecks: RAWCheckQueue
        /// Unit id -> an asset identifier journaled for it earlier, and which of those Photos holds now.
        let priorAssets: [String: String]
        let priorFound: Set<String>
        let isCancelled: () -> Bool
        let onProgress: (ImportProgressSnapshot, ImportSessionState) -> Void
        let beforeUnit: (ImportUnit) -> Void
        let afterUnit: (ImportUnit) -> Void
    }

    private func shouldStopCard(_ context: RunContext) -> Bool {
        if context.isCancelled() { return true }
        return context.box.sync { $0.stopCard || $0.stopAll }
    }

    private func emitProgress(_ context: RunContext, force: Bool = false) {
        let now = Date()
        let payload: (ImportProgressSnapshot, ImportSessionState)? = context.box.sync { box in
            guard force || now.timeIntervalSince(box.lastProgress) >= progressInterval else { return nil }
            box.lastProgress = now
            box.sequence += 1
            box.snapshot.sequence = box.sequence
            return (box.snapshot, box.state)
        }
        if let payload { context.onProgress(payload.0, payload.1) }
    }

    private func record(_ unitID: String, _ status: ImportUnitStatus, context: RunContext) {
        let event = ImportSessionState.Event(unitID: unitID, status: status)
        context.box.sync { $0.state.apply(event) }
        do {
            try journal.record(event, sessionID: context.sessionID)
        } catch {
            // Without its record a resume could add the item again: stop here (finding 12).
            let cause = ImportEngine.journalFailureCause(error)
            context.box.sync { box in
                box.stopAll = true
                box.stopCard = true
                if box.summary.stopCause == nil { box.summary.stopCause = cause }
            }
            log.append("Could not write the import journal: \(error.localizedDescription); stopping so nothing is added twice")
        }
    }

    /// Marks a unit finished for progress (done, skipped or failed).
    private func finishProgress(_ unit: ImportUnit, delivered: Bool, context: RunContext, skipped: Bool = false) {
        context.box.sync { box in
            box.snapshot.unitsDone += 1
            box.snapshot.bytesDone += unit.totalSize
            if skipped { box.snapshot.bytesSkipped += unit.totalSize }
            if delivered {
                box.snapshot.deliveredUnits += 1
                box.snapshot.deliveredBytes += unit.totalSize
            }
        }
        emitProgress(context, force: true)
    }

    /// The card stage finished a unit (copied, skipped or failed).
    private func finishCard(_ unit: ImportUnit, bytesBefore: Int64, context: RunContext, skipped: Bool = false) {
        context.box.sync { box in
            box.snapshot.cardUnitsDone += 1
            box.snapshot.cardFilesDone += unit.items.count
            box.snapshot.cardBytesDone = bytesBefore + unit.totalSize
            if skipped { box.snapshot.cardBytesSkipped += unit.totalSize }
        }
    }

    /// Staged files of `record` if they are all still there with the right sizes.
    /// Moves the files of `record` still in staging to `Recovered imports/<session folder>/` (never
    /// overwriting). Returns how many were moved and how many could not be.
    @discardableResult
    func recoverStagedFiles(_ record: StagedUnitRecord, staging: URL) -> (moved: Int, failed: Int) {
        let fileManager = FileManager.default
        let target = recoveredRoot
            .appendingPathComponent(ImportStagingJanitor.recoveredFolderName, isDirectory: true)
            .appendingPathComponent(staging.lastPathComponent, isDirectory: true)
        var moved = 0
        var failed = 0
        for file in record.files {
            let url = staging.appendingPathComponent(file.stagedPath)
            guard fileManager.fileExists(atPath: url.path) else { continue }
            do {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                try fileManager.moveItem(at: url, to: ImportStagingJanitor.uniqueURL(for: url.lastPathComponent, in: target))
                moved += 1
            } catch {
                failed += 1
                log.append("\(file.filename): could not be moved to \(ImportStagingJanitor.recoveredFolderName): \(error.localizedDescription)")
            }
        }
        return (moved, failed)
    }

    private func existingStaged(_ record: StagedUnitRecord, unit: ImportUnit, staging: URL) -> StagedImportUnit? {
        let fileManager = FileManager.default
        // A swap the app ended in the middle of leaves the recorded copy in "<folder>.old".
        for folder in Set(record.files.compactMap { $0.stagedPath.split(separator: "/").first.map(String.init) }) {
            if ImportStagingSwap.finishInterrupted(staging.appendingPathComponent(folder, isDirectory: true)) {
                log.append("\(unit.name): its copy on this device was put back after the app ended while replacing it")
            }
        }
        var files: [URL] = []
        for file in record.files {
            let url = staging.appendingPathComponent(file.stagedPath)
            let size = (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
            guard size == file.size || (file.size <= 0 && size != nil) else { return nil }
            files.append(url)
        }
        let directory = files.first?.deletingLastPathComponent() ?? staging
        return StagedImportUnit(unit: unit, files: files, record: record, directory: directory)
    }

    /// Stage A for one unit: skips what is already imported or does not fit, else copies every file
    /// off the card into staging (size-verified; checksum-verified against a second read when the
    /// session deletes from the card) and records it as staged. Returns nil when there is nothing to
    /// hand to the Photos stage.
    private func stage(_ unit: ImportUnit, index: Int, context: RunContext, stagedOnly: Bool,
                       inFlightSettled: Bool = false) async -> StagedImportUnit? {
        let box = context.box
        let fileManager = FileManager.default
        let bytesBefore = box.sync { box -> Int64 in
            box.snapshot.currentName = unit.name
            box.snapshot.currentIsBatch = false
            return box.snapshot.cardBytesDone
        }
        emitProgress(context)

        // Already recorded by this importer (for example by a run that was killed after writing the
        // ledger but before the journal line).
        let checkStart = Date()
        let doneThisRun = box.sync { $0.doneThisRun }
        let alreadyImported = unit.items.allSatisfy {
            context.ledgerIndex.importedReason(for: $0) != nil || doneThisRun.importedReason(for: $0) != nil
        }
        box.sync { $0.summary.timings.duplicateCheckSeconds += Date().timeIntervalSince(checkStart) }
        if alreadyImported {
            record(unit.id, .alreadyImported, context: context)
            box.sync { $0.summary.skippedAlreadyImported += 1 }
            finishCard(unit, bytesBefore: bytesBefore, context: context, skipped: true)
            finishProgress(unit, delivered: false, context: context, skipped: true)
            return nil
        }

        let status = box.sync { $0.state.status(of: unit.id) }
        // In Photos with its RAW unconfirmed: nothing here ever adds it again.
        if case .inPhotosRAWUnconfirmed = status { return nil }
        // Photos holds this unit under an identifier the journal knew (for example a pair whose RAW check
        // was wrongly counted as a failure): it is never added a second time.
        if let asset = context.priorAssets[unit.id], context.priorFound.contains(asset) {
            log.append("\(unit.name) is already in Photos (the asset the journal knew still exists); not adding it again")
            completeFoundInPhotos(unit, asset: asset, bytesBefore: bytesBefore, context: context)
            return nil
        }
        // An earlier run could not tell whether this went in (the app ended inside the Photos change,
        // and this app cannot read Photos): Try Again never adds it a second time on its own.
        if case .failed = status, !context.retryUncertain,
           box.sync({ $0.state.mayAlreadyBeInDestination.contains(unit.id) }) {
            let reason = ImportDuplicateGuard.notRetriedReason
            box.sync { $0.summary.failed.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                              cause: .photosBusy, phase: .delivering)) }
            log.append("\(unit.name): not added again, it may already be in Photos")
            finishCard(unit, bytesBefore: bytesBefore, context: context, skipped: true)
            finishProgress(unit, delivered: false, context: context, skipped: true)
            return nil
        }
        // Added in a Photos change that may have been committed before the app ended: never add twice.
        if case .delivering(let asset?) = status, !inFlightSettled {
            let (found, readable) = box.sync { ($0.inFlightFound.contains(asset), $0.inFlightReadable) }
            if found {
                log.append("\(unit.name) was already added before the app ended; not adding it again")
                completeFoundInPhotos(unit, asset: asset, bytesBefore: bytesBefore, context: context)
                return nil
            }
            if readable {
                // Not there yet: decided after the re-checks (`settleInFlight`).
                box.sync { $0.deferredInFlight.append((index: index, unit: unit)) }
                return nil
            }
            switch destination.assetExists(asset) {
            case true?:
                log.append("\(unit.name) was already added before the app ended; not adding it again")
                completeFoundInPhotos(unit, asset: asset, bytesBefore: bytesBefore, context: context)
                return nil
            case nil:
                let reason = "It may already be in Photos: the app ended while adding it. Check Photos before trying it again."
                record(unit.id, .failed(reason), context: context)
                box.sync { $0.summary.failed.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                                  cause: .photosBusy, phase: .delivering)) }
                log.append("\(unit.name): \(reason)")
                finishCard(unit, bytesBefore: bytesBefore, context: context, skipped: true)
                finishProgress(unit, delivered: false, context: context, skipped: true)
                return nil
            case false?:
                // Not there yet: Photos may still commit the change the app ended in. Decided after
                // the re-checks (`settleInFlight`); never added again before that.
                box.sync { $0.deferredInFlight.append((index: index, unit: unit)) }
                return nil
            }
        }

        // Copied in an earlier run: reuse the staged files (no card needed).
        let priorStaged = box.sync { $0.state.stagedRecords[unit.id] }
        let priorIntact = priorStaged.flatMap { existingStaged($0, unit: unit, staging: context.staging) }
        if let staged = priorStaged, !context.options.deleteAfterImport || staged.isVerified, let existing = priorIntact {
            finishCard(unit, bytesBefore: bytesBefore, context: context, skipped: true)
            return existing
        }
        // A staged record whose files are no longer all there (one missing, a size off) is no copy:
        // the unit is only on the card again (audit finding 4), so no "off the card" claim rests on it.
        if let staged = priorStaged, priorIntact == nil {
            // The files of that copy that are still here may be the only ones left (the card can have
            // been formatted since): they are moved to "Recovered imports" before the record goes, so
            // the end of the run never deletes them with the staging folder.
            let recovered = recoverStagedFiles(staged, staging: context.staging)
            if recovered.failed == 0 {
                log.append("\(unit.name): its copy on this device is incomplete; it counts as only on the card until copied again"
                           + (recovered.moved > 0 ? " (\(recovered.moved) files of it moved to \(ImportStagingJanitor.recoveredFolderName))" : ""))
                recordAll([ImportSessionState.Event(unitID: unit.id, status: .pending, dropsStagedCopy: true)],
                          fullSync: false, context: context)
            } else {
                // A file could not be moved: the record stays, so its files are never deleted with the
                // staging folder.
                log.append("\(unit.name): its copy on this device is incomplete and could not be moved; it is kept")
            }
        }
        if stagedOnly {
            box.sync { $0.summary.leftOnCard += 1 }
            return nil
        }

        let decision = ImportSpace.decide(size: unit.totalSize, available: context.gauge.available,
                                          destination: context.options.destination,
                                          keepCopy: context.options.alsoKeepCopy && keepCopyRoot != nil)
        if case .doesNotFit(let needed, let available) = decision,
           ImportSpace.isFull(available: available, smallestItem: box.sync { $0.smallestUnitSize },
                              destination: context.options.destination,
                              keepCopy: context.options.alsoKeepCopy && keepCopyRoot != nil) {
            // The device is full: not even the smallest item of the import fits. Every photo would be "skipped"
            // in turn and the import would end as if it had finished (and Resume would not take the
            // skipped ones). It stops here instead, with everything left to do, and says so; Resume
            // carries on once space is free.
            box.sync { box in
                if box.summary.stopCause == nil { box.summary.stopCause = .storageFull(needed: needed, free: available) }
                box.stopAll = true
                box.stopCard = true
            }
            log.append("Stopping before \(unit.name): this device is full (\(ImportFormat.bytes(available)) free, \(ImportFormat.bytes(needed)) needed); what is left stays to do")
            return nil
        }
        if case .doesNotFit(let needed, let available) = decision {
            let reason = "needs \(ImportFormat.bytes(needed)) free, \(ImportFormat.bytes(available)) available"
            record(unit.id, .skippedForSpace(reason), context: context)
            box.sync { $0.summary.skippedForSpace.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                                         cause: .storageFull(needed: needed, free: available),
                                                                         phase: .checking)) }
            log.append("Skipped \(unit.name): \(reason)")
            finishCard(unit, bytesBefore: bytesBefore, context: context, skipped: true)
            finishProgress(unit, delivered: false, context: context, skipped: true)
            return nil
        }

        context.beforeUnit(unit)
        let folder = context.folderIndex[unit.id] ?? index
        let unitDirectory = context.staging.appendingPathComponent("\(folder)", isDirectory: true)
        // Copied into a new folder first: a copy kept from an earlier run stays until this one is
        // complete, and a copy that fails never takes it away (audit finding 4).
        let newDirectory = context.staging.appendingPathComponent("\(folder).new", isDirectory: true)
        try? fileManager.removeItem(at: newDirectory)
        var currentFile = unit.primary.relativePath
        var phase = ImportPhase.copying
        do {
            var files: [URL] = []
            var records: [StagedFileRecord] = []
            var copiedBefore: Int64 = 0
            for item in unit.items {
                currentFile = item.relativePath
                phase = .copying
                let name = LibraryStore.sanitize(item.filename, fallback: "file")
                let target = newDirectory.appendingPathComponent(name)
                let base = bytesBefore + copiedBefore
                let readStart = Date()
                // Pauses between tries and waits for the card's folder are not reading time (summary only).
                let waited = ReadWaitTime()
                // A RAW's checksum is computed from the bytes as they are written (no second read of
                // the copy); sources that cannot do that hash the copy afterwards, as before.
                let onProgress: (Int64) -> Void = { bytes in
                    box.sync { $0.snapshot.cardBytesDone = base + bytes }
                    self.emitProgress(context)
                }
                var streamedHash: String?
                if item.kind == .raw {
                    streamedHash = try await readingWithRetry(item, context: context, waited: waited) {
                        try await source.copyOriginalHashing(item, to: target, progress: onProgress)
                    }
                } else {
                    try await readingWithRetry(item, context: context, waited: waited) {
                        try await source.copyOriginal(item, to: target, progress: onProgress)
                    }
                }
                let actual = (try fileManager.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? -1
                if item.size > 0 && actual != item.size {
                    throw ImportSourceError.sizeMismatch(expected: item.size, actual: actual)
                }
                // A file listed with no size has nothing to check the copy against: an empty copy is
                // never taken as the photo (audit finding 16).
                if item.size <= 0 {
                    guard actual > 0 else { throw ImportSourceError.sizeMismatch(expected: item.size, actual: max(0, actual)) }
                    log.append("\(item.relativePath) was listed with no size; its copy (\(actual) bytes) could not be checked against the card")
                }
                box.sync { $0.summary.timings.addCardRead(bytes: max(actual, 0), seconds: max(0, Date().timeIntervalSince(readStart) - waited.seconds)) }
                context.gauge.used(max(actual, 0))
                var checksum: String?
                if context.options.deleteAfterImport && context.options.allowsDelete {
                    // Kept: the copy may later be the only one once the card is erased, so it must
                    // match a second, independent read of the card byte for byte (SHA-256).
                    phase = .checking
                    checksum = try await verifyAgainstSecondRead(item, staged: target, context: context)
                }
                copiedBefore += item.size
                files.append(unitDirectory.appendingPathComponent(name))
                // RAW files of some cameras all have one size, so the ledger keeps their checksum
                // ("Safe to format?" then compares contents, not only name and size; finding 11).
                var copyHash = checksum ?? streamedHash
                if copyHash == nil && item.kind == .raw {
                    let hashStart = Date()
                    copyHash = try? ImportChecksum.sha256(of: target)
                    box.sync { $0.summary.timings.addFingerprint(seconds: Date().timeIntervalSince(hashStart)) }
                }
                records.append(StagedFileRecord(item: item, stagedPath: "\(folder)/\(name)", sha256: checksum, copySHA256: copyHash))
            }
            if shouldStopCard(context) && context.isCancelled() { throw CancellationError() }
            try ImportStagingSwap.replace(unitDirectory, with: newDirectory)
            let record = StagedUnitRecord(files: records)
            self.record(unit.id, .staged(record), context: context)
            box.sync { $0.disconnectsInARow = 0 }
            finishCard(unit, bytesBefore: bytesBefore, context: context)
            emitProgress(context)
            return StagedImportUnit(unit: unit, files: files, record: record, directory: unitDirectory)
        } catch {
            // Only the new copy goes; a complete copy from an earlier run stays with its record.
            try? fileManager.removeItem(at: newDirectory)
            if !context.isCancelled(), holdsForAway(error, phase: phase, file: currentFile) {
                // The card went out of reach while the app was away (or just after it came back): the
                // photo stays to do and is read again once the app is in front. Card reading does not end.
                let first = box.sync { box -> Bool in
                    box.heldUnit = unit.id
                    box.snapshot.cardBytesDone = bytesBefore
                    defer { box.awayLogged = true }
                    return !box.awayLogged
                }
                if first {
                    log.append("Card reading waits: \(source.displayName) did not answer while the app was not in front "
                               + "(\(ImportErrorDetail(error).line)); \(unit.name) is read again when the app is back")
                }
                context.afterUnit(unit)
                return nil
            }
            handleStageFailure(unit, error: error, phase: phase, file: currentFile, bytesBefore: bytesBefore, context: context)
            return nil
        }
    }

    /// Decides the units deferred by `stage` (journaled inside a Photos change, asset not found):
    /// waits for the bounded re-checks, then takes as added every unit whose asset appeared, or,
    /// second line of defence, whose file Photos holds under the same name and capture time since
    /// the session began. Returns the units Photos never got, to be added now.
    private func settleInFlight(_ context: RunContext) async -> [(index: Int, unit: ImportUnit)] {
        let box = context.box
        let deferred = box.sync { box -> [(index: Int, unit: ImportUnit)] in
            let deferred = box.deferredInFlight
            box.deferredInFlight = []
            return deferred
        }
        guard !deferred.isEmpty else { return [] }
        await context.inFlightChecks?.value
        let found = box.sync { $0.inFlightFound }
        var unresolved: [(index: Int, unit: ImportUnit)] = []
        for entry in deferred {
            let bytesBefore = box.sync { $0.snapshot.cardBytesDone }
            if case .delivering(let asset?) = box.sync({ $0.state.status(of: entry.unit.id) }), found.contains(asset) {
                log.append("\(entry.unit.name) was already added before the app ended; not adding it again")
                completeFoundInPhotos(entry.unit, asset: asset, bytesBefore: bytesBefore, context: context)
            } else {
                unresolved.append(entry)
            }
        }
        guard !unresolved.isEmpty else { return [] }
        // One read for all of them: the same file (name and capture time) added since the session
        // began is the item the ended app added, under an identifier the journal does not hold.
        let since = context.sessionStart.addingTimeInterval(-60)
        // Assets this import already recorded for other items (a card can hold the same file name
        // in two folders) are never taken for these.
        let recorded = box.sync { box -> Set<String> in
            Set(box.state.statuses.values.compactMap { status -> String? in
                if case .done(let asset?) = status { return asset }
                return nil
            })
        }
        let matches = destination.findAdded(unresolved.map(\.unit), since: since, excluding: recorded) ?? [:]
        var reAdd: [(index: Int, unit: ImportUnit)] = []
        for entry in unresolved {
            let bytesBefore = box.sync { $0.snapshot.cardBytesDone }
            if let asset = matches[entry.unit.id] {
                log.append("\(entry.unit.name) was already added before the app ended (matched by name and time); not adding it again")
                completeFoundInPhotos(entry.unit, asset: asset, bytesBefore: bytesBefore, context: context)
            } else {
                log.append("\(entry.unit.name) is not in Photos after the app ended inside its change; adding it now")
                reAdd.append(entry)
            }
        }
        return reAdd
    }

    /// Journals a change block's identifiers before Photos commits it: every unit of the block in
    /// one write, flushed to storage before the change goes on.
    private func recordDelivering(_ identifiers: [String: String], context: RunContext) {
        recordAll(identifiers.sorted { $0.key < $1.key }.map {
            ImportSessionState.Event(unitID: $0.key, status: .delivering(assetIdentifier: $0.value))
        }, fullSync: true, context: context)
    }

    /// Several units' statuses in one journal write (synced; `fullSync`: also the storage's cache).
    private func recordAll(_ events: [ImportSessionState.Event], fullSync: Bool, context: RunContext) {
        guard !events.isEmpty else { return }
        context.box.sync { box in for event in events { box.state.apply(event) } }
        do {
            try journal.record(events: events, sessionID: context.sessionID, fullSync: fullSync)
        } catch {
            let cause = ImportEngine.journalFailureCause(error)
            context.box.sync { box in
                box.stopAll = true
                box.stopCard = true
                if box.summary.stopCause == nil { box.summary.stopCause = cause }
            }
            log.append("Could not write the import journal: \(error.localizedDescription); stopping so nothing is added twice")
        }
    }

    /// Reads the card file a second time and compares its SHA-256 with the staged copy's. The second read is
    /// hashed as it is read, with nothing written, where the source can; otherwise (a camera) it is copied to a
    /// scratch file that is hashed and removed.
    private func verifyAgainstSecondRead(_ item: ImportItem, staged: URL, context: RunContext) async throws -> String {
        let start = Date()
        let scratch = staged.deletingLastPathComponent().appendingPathComponent(".verify-" + staged.lastPathComponent)
        defer { try? FileManager.default.removeItem(at: scratch) }
        // The staged copy is read back from storage and hashed (what will go to Photos must match the card byte
        // for byte).
        let streamed = try await readingWithRetry(item, context: context) { () async throws -> String? in
            if let hash = try await source.readOriginalHash(item) { return hash }
            return try await source.copyOriginalHashing(item, to: scratch) { _ in }
        }
        let stagedHash = try ImportChecksum.sha256(of: staged)
        let secondHash = try streamed ?? ImportChecksum.sha256(of: scratch)
        context.box.sync { $0.summary.timings.addVerify(bytes: item.size, seconds: Date().timeIntervalSince(start)) }
        guard stagedHash == secondHash else { throw ImportVerificationError.checksumMismatch(item.filename) }
        return stagedHash
    }

    /// One read of one file from the card. When the source can check its root, a failed read is tried
    /// again a few times (short pauses), and a root that is out of reach is waited for; only a root
    /// that stays away for the whole grace period is "disconnected". Nothing is marked or recorded
    /// here: a read that works hands back exactly what the plain read would have.
    private func readingWithRetry<T>(_ item: ImportItem, context: RunContext, waited: ReadWaitTime? = nil,
                                     _ read: () async throws -> T) async throws -> T {
        let box = context.box
        var failures = 0
        var attempts = 0
        var returns = 0
        while true {
            do {
                attempts += 1
                let result = try await read()
                box.sync { $0.lastGoodRead = Date() }
                if attempts > 1 { log.append("Reading \(item.relativePath) worked on try \(attempts)") }
                return result
            } catch {
                guard source.supportsReadRetry, ImportReadRetryPolicy.isRetryable(error),
                      !context.isCancelled(), !Task.isCancelled else { throw error }
                let detail = ImportErrorDetail(error)
                failures += 1
                box.sync { box in
                    box.lastReadError = detail
                    box.lastReadFile = item.relativePath
                    box.lastReadAttempts = attempts
                }
                log.append("Reading \(item.relativePath) failed (try \(attempts)): \(detail.domain) \(detail.code)")
                if !source.isReachable {
                    let waitStart = Date()
                    let rootWait = await waitForRoot(context)
                    waited?.add(Date().timeIntervalSince(waitStart))
                    switch rootWait {
                    case .back(let seconds):
                        returns += 1
                        log.append("The card\u{2019}s folder was out of reach for \(Int(seconds)) s and is back")
                        if returns > readRetry.maxReturns {
                            throw ImportReadFailure(underlying: error, attempts: attempts, rootReachable: true, sustainedLoss: false)
                        }
                        // A card that was away is not a file that fails: this try does not count.
                        failures = max(0, failures - 1)
                        continue
                    case .lost(let seconds):
                        log.append("The card\u{2019}s folder stayed out of reach for \(Int(seconds)) s: disconnected")
                        throw ImportReadFailure(underlying: error, attempts: attempts, rootReachable: false, sustainedLoss: true)
                    case .stopped:
                        throw error
                    }
                }
                switch readRetry.decide(failures: failures) {
                case .retry(let pause):
                    let pauseStart = Date()
                    await readSleep(pause)
                    waited?.add(Date().timeIntervalSince(pauseStart))
                    if context.isCancelled() || Task.isCancelled { throw error }
                case .giveUp:
                    throw ImportReadFailure(underlying: error, attempts: attempts, rootReachable: true, sustainedLoss: false)
                }
            }
        }
    }

    /// Seconds a read spent waiting (retry pauses, the card's folder out of reach), not reading.
    final class ReadWaitTime: @unchecked Sendable {
        private let lock = NSLock()
        private var total: TimeInterval = 0
        var seconds: TimeInterval { lock.withLock { total } }
        func add(_ seconds: TimeInterval) { lock.withLock { total += max(0, seconds) } }
    }

    private enum RootWait {
        case back(TimeInterval)
        case lost(TimeInterval)
        case stopped
    }

    /// Waits while the source's root is out of reach, looking at it every poll interval.
    private func waitForRoot(_ context: RunContext) async -> RootWait {
        let started = Date()
        var counted: TimeInterval = 0
        while true {
            let waited = max(counted, Date().timeIntervalSince(started))
            if source.isReachable { return .back(waited) }
            if context.isCancelled() || Task.isCancelled { return .stopped }
            if readRetry.rootDecision(unreachableFor: waited) == .disconnected { return .lost(waited) }
            let pause = max(readRetry.pollInterval, 0.01)
            await readSleep(pause)
            counted += pause
        }
    }

    /// The facts about a stop, from the run's own record and the app's state right now.
    private func stopFacts(_ context: RunContext, file: String?, error: ImportErrorDetail?, attempts: Int?) -> ImportStopDiagnostics {
        let reachable: Bool? = (source is StagedOnlyImportSource || !source.supportsReadRetry) ? nil : source.isReachable
        let lastRead = context.box.sync { $0.lastGoodRead }
        return ImportStopDiagnostics.make(lastFile: file, error: error, readAttempts: attempts, lastRead: lastRead,
                                          now: Date(), app: appFacts(), sourceReachable: reachable)
    }

    /// Keeps the first account of why the run stopped, and writes it to the log.
    private func keepStopFacts(_ facts: ImportStopDiagnostics, context: RunContext) {
        let first = context.box.sync { box -> Bool in
            guard box.summary.stopDiagnostics == nil else { return false }
            box.summary.stopDiagnostics = facts
            return true
        }
        if first { log.append(facts.line) }
    }

    /// Whether a failed read is the source being out of reach while the app is away (`ImportAwayPolicy`).
    private func holdsForAway(_ error: Error, phase: ImportPhase, file: String) -> Bool {
        guard !(source is StagedOnlyImportSource) else { return false }
        var underlying = error
        if let wrapped = error as? ImportReadFailure { underlying = wrapped.underlying }
        if underlying is ImportVerificationError { return false }
        let cause: ImportFailureCause = underlying is CancellationError
            ? .sourceDisconnected
            : ImportFailureClassifier.classify(underlying, phase: phase, file: file)
        var unknownItem = false
        if let sourceError = underlying as? ImportSourceError, case .unknownItem = sourceError { unknownItem = true }
        return ImportAwayPolicy.holdsCardRead(cause, unknownItem: unknownItem, facts: appFacts(), now: Date())
    }

    /// `stage`, and while the source is out of reach because the app is away: wait for the app to be
    /// in front and read the same unit again. Stopping (you, or iOS ending background time) leaves it
    /// to do.
    private func stageHolding(_ unit: ImportUnit, index: Int, context: RunContext, stagedOnly: Bool,
                              inFlightSettled: Bool = false) async -> StagedImportUnit? {
        while true {
            let staged = await stage(unit, index: index, context: context, stagedOnly: stagedOnly, inFlightSettled: inFlightSettled)
            let held = context.box.sync { box -> Bool in
                guard box.heldUnit == unit.id else { return false }
                box.heldUnit = nil
                return true
            }
            guard held else {
                if staged != nil { context.box.sync { $0.awayLogged = false } }
                return staged
            }
            await waitUntilInFront(context)
            if shouldStopCard(context) {
                log.append("Stopped while card reading waited for the app; \(unit.name) stays to do")
                return nil
            }
        }
    }

    /// Waits while the app is away, then the short pause the source needs to come back.
    private func waitUntilInFront(_ context: RunContext) async {
        while !shouldStopCard(context) && !Task.isCancelled {
            switch ImportAwayPolicy.waitDecision(appFacts()) {
            case .keepWaiting:
                await readSleep(ImportAwayPolicy.pollInterval)
            case .tryAgain(let pause):
                await readSleep(pause)
                return
            }
        }
    }

    /// Adds again the Photos changes refused while the phone was locked, once it is unlocked. A stop
    /// leaves them staged and to do.
    private func redeliverHeld(_ context: RunContext) async {
        let box = context.box
        var rounds = 0
        while rounds < 50 {
            let held = box.sync { box -> [StagedImportUnit] in
                let held = box.heldDeliveries
                box.heldDeliveries = []
                return held
            }
            guard !held.isEmpty else { return }
            rounds += 1
            while !ImportAwayPolicy.deliveryMayTryAgain(appFacts()) {
                if context.isCancelled() || Task.isCancelled || box.sync({ $0.stopAll }) {
                    box.sync { $0.heldDeliveries.append(contentsOf: held) }
                    return
                }
                await readSleep(ImportAwayPolicy.pollInterval)
            }
            if context.isCancelled() || box.sync({ $0.stopAll }) {
                box.sync { $0.heldDeliveries.append(contentsOf: held) }
                return
            }
            // What Photos refused after the change was handed to it may be there all the same: the same
            // rule as an error after handing over in front (`failDelivery`). Found: added. Not there: added
            // again. Cannot look (add-only access): "may already be in Photos", never a blind second add.
            var again: [StagedImportUnit] = []
            for staged in held {
                guard let handed = box.sync({ $0.heldHanded.removeValue(forKey: staged.unit.id) }) else {
                    again.append(staged)
                    continue
                }
                switch destination.assetExists(handed.asset) {
                case true?:
                    log.append("\(staged.unit.name): Photos has it after all (refused while locked); not added again")
                    completeAll([(unit: staged.unit, receipt: ImportReceipt(assetIdentifier: handed.asset, files: [], existenceOnly: true),
                                  staged: Optional(staged))], context: context)
                case false?:
                    record(staged.unit.id, .staged(staged.record), context: context)
                    again.append(staged)
                case nil:
                    markMaybeInPhotos(staged, error: handed.error, phase: .delivering, progressCounted: false, context: context)
                }
            }
            guard !again.isEmpty else { continue }
            log.append("The phone is unlocked: adding \(again.count) waiting \(again.count == 1 ? "item" : "items") to Photos again")
            await deliver(again, context: context)
        }
    }

    private func handleStageFailure(_ unit: ImportUnit, error: Error, phase: ImportPhase, file: String,
                                    bytesBefore: Int64, context: RunContext) {
        let box = context.box
        // A read that was retried says so: the error is the system's, the verdict is ours.
        var error = error
        var readFailure: ImportReadFailure?
        if let wrapped = error as? ImportReadFailure {
            readFailure = wrapped
            error = wrapped.underlying
        }
        defer {
            context.afterUnit(unit)
            finishCard(unit, bytesBefore: bytesBefore, context: context)
        }
        if context.isCancelled() {
            // Stopped (by you or by iOS): the unit stays to do.
            box.sync { $0.summary.cancelled = true }
            log.append("Stopped while copying \(unit.name); it stays to do")
            return
        }
        let free = context.gauge.available
        var cause: ImportFailureCause
        if error is CancellationError {
            // A cancellation nobody asked for (the system cancelled the read): the card or its
            // connection went away. Never reported as "you stopped it".
            cause = .sourceDisconnected
        } else if error is ImportVerificationError {
            cause = .readError(file: file)
        } else {
            cause = ImportFailureClassifier.classify(error, phase: phase, file: file, needed: unit.totalSize, free: free)
        }
        if cause == .cancelled { cause = .sourceDisconnected }
        if let readFailure {
            if readFailure.sustainedLoss {
                cause = .sourceDisconnected
            } else {
                // Out of retries with the card still there: this file failed; the card did not leave.
                cause = ImportReadRetryPolicy.finalCause(cause, rootReachable: readFailure.rootReachable, file: file)
            }
        }
        let detail = ImportErrorDetail(error)
        let reason = detail.description
        log.append("Failed \(unit.name) while \(phase.rawValue): \(cause.title). File \(file), "
                   + "\(ImportFormat.bytes(unit.totalSize)); \(detail.line); free space "
                   + (free.map(ImportFormat.bytes) ?? "unknown"))
        if cause == .sourceDisconnected {
            // Left to do (not marked failed), so Resume picks it up when the source is back.
            let sustained = readFailure?.sustainedLoss == true
            let stop = box.sync { box -> Bool in
                box.disconnectsInARow += 1
                box.summary.leftByDisconnect.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                                  cause: cause, detail: detail, phase: phase))
                // A card out of reach for the whole grace period is gone: no point trying the next file.
                if box.disconnectsInARow >= 3 || sustained {
                    box.summary.stopCause = .sourceDisconnected
                    box.stopCard = true
                    return true
                }
                return false
            }
            if stop {
                log.append("Stopping card reading: the source seems to be gone; what is already copied still goes to Photos")
                keepStopFacts(stopFacts(context, file: file, error: detail, attempts: readFailure?.attempts ?? 1), context: context)
            }
        } else if cause.stopsImport {
            // Storage full or folder access lost: the rest would fail the same way. Card reading
            // stops; what is already staged still goes to Photos.
            box.sync { box in
                box.summary.stopCause = cause
                box.stopCard = true
                box.summary.failed.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                        cause: cause, detail: detail, phase: phase))
            }
            log.append("Stopping card reading: \(cause.title)")
            keepStopFacts(stopFacts(context, file: file, error: detail, attempts: readFailure?.attempts ?? 1), context: context)
        } else {
            box.sync { box in
                box.disconnectsInARow = 0
                box.summary.failed.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                        cause: cause, detail: detail, phase: phase))
            }
            record(unit.id, .failed(reason), context: context)
            // Photos has nothing to do for it: no time of that stage went into it.
            finishProgress(unit, delivered: false, context: context, skipped: true)
        }
    }

    /// Records a confirmed delivery: ledger, journal, staged files removed.
    private func complete(_ unit: ImportUnit, receipt: ImportReceipt, staged: StagedImportUnit?, context: RunContext) {
        completeAll([(unit: unit, receipt: receipt, staged: staged)], context: context)
    }

    /// Records delivered units: the ledger entries of all of them in one write, then their "done"
    /// lines in one journal write (each synced to storage, as one per unit was before), then the
    /// staged copies go. Same order and guarantees as one unit at a time, two syncs per block
    /// instead of two per unit.
    private func completeAll(_ done: [(unit: ImportUnit, receipt: ImportReceipt, staged: StagedImportUnit?)], context: RunContext,
                             progressCounted: Bool = false) {
        guard !done.isEmpty else { return }
        let box = context.box
        let now = Date()
        defer { box.sync { $0.summary.timings.addRecording(seconds: Date().timeIntervalSince(now)) } }
        // Units whose files the journal does not describe (found in Photos by their asset alone, with no
        // copy here): when their record cannot be written, the journal is given their file details in
        // the same write as "done", so the record can be rebuilt from it after a relaunch.
        var describe: [ImportSessionState.Event] = []
        // Share is not an import: nothing is recorded, so those items are never hidden later.
        if context.options.destination != .share {
            var entries: [ImportLedger.Entry] = []
            for (unit, receipt, staged) in done {
                let hashes = Dictionary((staged?.record.files ?? []).map { ($0.id, $0.copySHA256) }, uniquingKeysWith: { first, _ in first })
                entries += unit.items.map {
                    ImportLedger.Entry(identity: $0.identity, importedAt: now,
                                       destination: context.options.destination, assetIdentifier: receipt.assetIdentifier,
                                       sha256: hashes[$0.id] ?? nil,
                                       confirmed: context.options.destination == .photos
                                           ? receipt.isConfirmed(for: .photos) : receipt.check.map { $0 == .confirmed })
                }
            }
            do {
                try ledger.append(entries)
            } catch {
                // The items ARE imported (never "failed": Try Again would have nothing to do, and the
                // screen would say they are not in Photos). Only the "already imported" record could not
                // be written: it is kept in memory (so nothing is added twice in this launch) and tried
                // again; the journal keeps what is needed to write it after a relaunch.
                let saved = (try? ledger.saveUnsaved()) != nil
                if !saved {
                    let detail = ImportErrorDetail(error)
                    box.sync { $0.summary.notRecorded += done.count }
                    for (unit, _, _) in done {
                        log.append("Imported \(unit.name) but could not record it as imported yet: \(detail.line)")
                    }
                    describe = box.sync { box in
                        done.compactMap { entry -> ImportSessionState.Event? in
                            let unit = entry.unit
                            guard box.state.stagedRecords[unit.id] == nil,
                                  !unit.items.allSatisfy({ box.state.doneFileRecords[$0.id] != nil }) else { return nil }
                            let files = unit.items.map { StagedFileRecord(item: $0, stagedPath: "", sha256: nil) }
                            return ImportSessionState.Event(unitID: unit.id, status: .staged(StagedUnitRecord(files: files)))
                        }
                    }
                }
            }
        }
        recordAll(describe + done.map {
            ImportSessionState.Event(unitID: $0.unit.id, status: .done(assetIdentifier: $0.receipt.assetIdentifier),
                                     confirmed: $0.receipt.isConfirmed(for: destination.kind),
                                     deliveredFiles: ImportEngine.deliveredFiles($0.unit, $0.receipt, destination: destination))
        }, fullSync: false, context: context)
        if context.options.destination != .share {
            box.sync { box in box.doneThisRun.add(done.flatMap { $0.unit.items.map(\.identity) }) }
        }
        var importedLines: [String] = []
        defer { log.append(lines: importedLines) }
        for (unit, receipt, staged) in done {
            box.sync { box in
                box.summary.imported += 1
                box.summary.importedFiles += unit.items.count
                if unit.isVideo { box.summary.importedVideos += 1 }
                if unit.items.count > 1 && !unit.isVideo { box.summary.importedPairs += 1 }
                if receipt.check == .unconfirmed { box.summary.unconfirmed += 1 }
                if let album = receipt.album { box.summary.albumTitle = album }
                if let id = receipt.albumID { box.summary.albumID = id }
                if receipt.notInAlbum {
                    if let asset = receipt.assetIdentifier { box.summary.notInAlbumAssets.append(asset) }
                    if let problem = receipt.albumProblem { box.summary.albumProblem = problem }
                }
                if destination.kind == .share { box.summary.sharedFiles.append(contentsOf: receipt.files) }
            }
            if let staged {
                // Only now, with the destination's confirmation, do staged copies go. (Free space does not
                // grow: Photos now holds its own copy.)
                try? FileManager.default.removeItem(at: staged.directory)
            }
            // Found already in Photos (no Photos work): not counted as speed.
            if !progressCounted { finishProgress(unit, delivered: true, context: context, skipped: receipt.existenceOnly) }
            let camera = ImportEngine.camera(for: unit)
            let how = receipt.check == .unconfirmed ? " (\(PhotosWording.addOnlyNote))" : (receipt.check == .confirmed ? " (read back from Photos)" : "")
            importedLines.append("Imported \(unit.name)\(camera.map { " (\($0.shortName))" } ?? "")\(how)")
        }
    }

    /// Stage B: adds staged units to the destination, several per change block when it can, falling
    /// back to one at a time when a block fails so each failure is attributed to its own item.
    ///
    /// The same file listed twice (a camera that writes every photo to both card slots) is added once:
    /// the card stage can copy both before Photos has the first, so a unit whose files this run already
    /// put in the destination is recorded as already imported here, and a second copy in the same block
    /// waits for the block before it (it is added only if the first did not go in).
    private func deliver(_ batch: [StagedImportUnit], context: RunContext) async {
        var pending = batch
        while !pending.isEmpty {
            var now: [StagedImportUnit] = []
            var later: [StagedImportUnit] = []
            if context.options.destination == .share {
                now = pending
            } else {
                let doneThisRun = context.box.sync { $0.doneThisRun }
                var inBlock = LedgerProvider(identities: [])
                for staged in pending {
                    if staged.unit.items.allSatisfy({ doneThisRun.importedReason(for: $0) != nil }) {
                        record(staged.unit.id, .alreadyImported, context: context)
                        context.box.sync { $0.summary.skippedAlreadyImported += 1 }
                        try? FileManager.default.removeItem(at: staged.directory)
                        log.append("\(staged.unit.name) is the same file as one this import just added; not adding it again")
                        finishProgress(staged.unit, delivered: false, context: context, skipped: true)
                    } else if staged.unit.items.allSatisfy({ inBlock.importedReason(for: $0) != nil }) {
                        later.append(staged)
                    } else {
                        inBlock.add(staged.unit.items.map(\.identity))
                        now.append(staged)
                    }
                }
            }
            await deliverBlock(now, context: context)
            pending = later
        }
    }

    private func deliverBlock(_ batch: [StagedImportUnit], context: RunContext) async {
        guard !batch.isEmpty else { return }
        let box = context.box
        box.sync { box in
            box.snapshot.currentName = batch.count == 1 ? batch[0].unit.name : "\(batch.count) items"
            box.snapshot.currentIsBatch = batch.count > 1
        }
        emitProgress(context)

        // Also keep a copy in the app folder (Photos destination).
        var ready: [StagedImportUnit] = []
        for staged in batch {
            if context.options.alsoKeepCopy, context.options.destination == .photos, let keepCopyRoot {
                do {
                    try keepCopy(staged, root: keepCopyRoot)
                } catch {
                    failDelivery(staged, error: error, phase: .keepingCopy, context: context)
                    continue
                }
            }
            ready.append(staged)
        }
        guard !ready.isEmpty else { return }

        if destination.supportsBatch && ready.count > 1 {
            let start = Date()
            let handed = HandedIdentifiers()
            do {
                let receipts = try await destination.deliverBatch(requests(ready), willCommit: { identifiers in
                    handed.set(identifiers)
                    self.recordDelivering(identifiers, context: context)
                }, deferringResourceCheck: context.deferResources)
                box.sync { $0.summary.timings.addPhotosBlock(items: ready.count, seconds: Date().timeIntervalSince(start)) }
                recordReadBack(receipts, items: ready.count, context: context)
                var delivered: [(unit: ImportUnit, receipt: ImportReceipt, staged: StagedImportUnit?)] = []
                for staged in ready {
                    if let receipt = receipts[staged.unit.id], case .notKept(let reason)? = receipt.check {
                        failDelivery(staged, error: ImportDeliveryError.notKept(reason), phase: .delivering, context: context)
                    } else if let receipt = receipts[staged.unit.id], receipt.resourcesPending, receipt.assetIdentifier != nil {
                        deferRAWCheck(staged, receipt: receipt, context: context)
                    } else if let receipt = receipts[staged.unit.id],
                       !(destination.kind == .photos && receipt.assetIdentifier == nil) {
                        delivered.append((unit: staged.unit, receipt: receipt, staged: Optional(staged)))
                    } else {
                        failDelivery(staged, error: ImportDeliveryError.noAsset, phase: .delivering, context: context)
                    }
                }
                completeAll(delivered, context: context)
                return
            } catch {
                box.sync { $0.summary.timings.photosSeconds += Date().timeIntervalSince(start) }
                // Photos reported an error. Normally nothing of the change was committed, but a change
                // can be committed and still reported as failed (the app suspended inside it): what
                // landed is taken as added, never added a second time; the rest goes item by item.
                let landed = landedAfterError(handed.value, units: ready.map(\.unit), context: context)
                if !landed.isEmpty {
                    completeAll(ready.compactMap { staged in
                        landed[staged.unit.id].map { (unit: staged.unit, receipt: ImportReceipt(assetIdentifier: $0, files: [], existenceOnly: true), staged: Optional(staged)) }
                    }, context: context)
                    ready.removeAll { landed[$0.unit.id] != nil }
                }
                if context.isCancelled(), let handedIDs = handed.value, !handedIDs.isEmpty,
                   destination.existingAssets(Array(Set(handedIDs.values)).sorted()) == nil {
                    // The app was being stopped or suspended inside the change and cannot look into Photos
                    // (add-only access): Photos may have committed it all the same. The units stay "inside a
                    // Photos change", so the next run reports them as maybe in Photos instead of adding a
                    // second copy. (With full access the next run looks for their journaled assets when it
                    // starts, so putting them back to "to do" is safe there and costs no waiting.)
                    let uncertain = ready.filter { handedIDs[$0.unit.id] != nil }
                    ready.removeAll { handedIDs[$0.unit.id] != nil }
                    box.sync { $0.summary.cancelled = true }
                    log.append("Stopped inside a Photos change: \(uncertain.count) items may still be added by Photos; the next run checks before adding them")
                }
                if !context.isCancelled(), let handedIDs = handed.value, !handedIDs.isEmpty,
                   !ImportEngine.photosRefusedBeforeCommit(error),
                   destination.existingAssets(Array(Set(handedIDs.values)).sorted()) == nil {
                    // Photos reported an error for a change it had already started to commit, and this
                    // app cannot look into Photos (add-only access): it may hold them all the same. Adding
                    // them again one by one could make a second copy, so they are reported as maybe in
                    // Photos instead (Add Anyway is the person's choice).
                    let uncertain = ready.filter { handedIDs[$0.unit.id] != nil }
                    ready.removeAll { handedIDs[$0.unit.id] != nil }
                    log.append("A Photos block of \(uncertain.count) items reported an error after it was handed to Photos; this app can\u{2019}t read Photos, so they may be there: not adding them again")
                    for staged in uncertain { failDelivery(staged, error: error, phase: .delivering, context: context) }
                }
                for staged in ready { record(staged.unit.id, .staged(staged.record), context: context) }
                log.append("A Photos block of \(ready.count + landed.count) items failed (\(ImportErrorDetail(error).line))"
                           + (landed.isEmpty ? "" : "; \(landed.count) of them are in Photos all the same")
                           + (ready.isEmpty ? "" : "; adding \(ready.count == 1 ? "it" : "them") one at a time"))
            }
        }
        for staged in ready {
            // Stopped (by you, or iOS ending background time, which can also be why a block just failed):
            // what is left stays copied and to do. A Photos change started now could be cut off by the
            // suspension and leave an item whose fate is unknown.
            if box.sync({ $0.stopAll }) || context.isCancelled() { break }
            let start = Date()
            let handed = HandedIdentifiers()
            // The change's time is counted once: as a block when Photos answered, else in the catch below.
            var timed = false
            do {
                let receipts: [String: ImportReceipt]
                do {
                    receipts = try await destination.deliverBatch(requests([staged]), willCommit: { identifiers in
                        handed.set(identifiers)
                        self.recordDelivering(identifiers, context: context)
                    }, deferringResourceCheck: context.deferResources)
                } catch {
                    // Reported as failed, yet committed: it is in Photos, not to be added again.
                    if let asset = landedAfterError(handed.value, units: [staged.unit], context: context)[staged.unit.id] {
                        box.sync { $0.summary.timings.photosSeconds += Date().timeIntervalSince(start) }
                        log.append("\(staged.unit.name): Photos reported an error but has it; not adding it again")
                        complete(staged.unit, receipt: ImportReceipt(assetIdentifier: asset, files: [], existenceOnly: true), staged: staged, context: context)
                        continue
                    }
                    throw error
                }
                box.sync { $0.summary.timings.addPhotosBlock(items: 1, seconds: Date().timeIntervalSince(start)) }
                timed = true
                recordReadBack(receipts, items: 1, context: context)
                guard let receipt = receipts[staged.unit.id],
                      !(destination.kind == .photos && receipt.assetIdentifier == nil) else {
                    throw ImportDeliveryError.noAsset
                }
                if case .notKept(let reason)? = receipt.check { throw ImportDeliveryError.notKept(reason) }
                if receipt.resourcesPending {
                    // Its RAW is checked later, like a block's (a single new pair's resources read
                    // at once stalled for 9.5 minutes in the simulator).
                    deferRAWCheck(staged, receipt: receipt, context: context)
                    continue
                }
                complete(staged.unit, receipt: receipt, staged: staged, context: context)
            } catch {
                if !timed { box.sync { $0.summary.timings.photosSeconds += Date().timeIntervalSince(start) } }
                failDelivery(staged, error: error, phase: .delivering, context: context)
            }
        }
    }

    /// A unit an earlier run added that Photos holds (found by its asset, or by name and time) and that
    /// is not added again. Only its existence is known: a RAW+JPEG pair has its RAW checked (with its copy
    /// here) or is "in Photos, RAW not confirmed" (never done without that check: outside review R1 #4);
    /// a single file is done.
    private func completeFoundInPhotos(_ unit: ImportUnit, asset: String, bytesBefore: Int64, context: RunContext) {
        if unit.items.count > 1 && !unit.isVideo {
            // Its copy is still here: the RAW is checked now, like any pair's (the RAW-check worker), and
            // the pair is done only if Photos has it. Without a copy there is nothing to check it against.
            if let record = context.box.sync({ $0.state.stagedRecords[unit.id] }),
               let staged = existingStaged(record, unit: unit, staging: context.staging) {
                finishCard(unit, bytesBefore: bytesBefore, context: context, skipped: true)
                deferRAWCheck(staged, receipt: ImportReceipt(assetIdentifier: asset, files: [], resourcesPending: true, existenceOnly: true),
                              context: context)
                return
            }
            recordAll([ImportSessionState.Event(unitID: unit.id, status: .inPhotosRAWUnconfirmed(assetIdentifier: asset))],
                      fullSync: false, context: context)
            finishCard(unit, bytesBefore: bytesBefore, context: context, skipped: true)
            finishProgress(unit, delivered: true, context: context, skipped: true)
        } else {
            complete(unit, receipt: ImportReceipt(assetIdentifier: asset, files: [], existenceOnly: true), staged: nil, context: context)
            finishCard(unit, bytesBefore: bytesBefore, context: context, skipped: true)
        }
    }

    /// A pair found in Photos whose RAW is still to be checked: recorded as such (never added
    /// again, not imported), counted for progress (the import never waits for the check), and
    /// handed to the RAW-check worker.
    private func deferRAWCheck(_ staged: StagedImportUnit, receipt: ImportReceipt, context: RunContext) {
        guard let asset = receipt.assetIdentifier else { return }
        recordAll([ImportSessionState.Event(unitID: staged.unit.id, status: .rawCheckPending(assetIdentifier: asset))],
                  fullSync: false, context: context)
        finishProgress(staged.unit, delivered: true, context: context)
        context.box.sync { $0.snapshot.rawChecksWaiting += 1 }
        context.rawChecks.enqueue(RAWCheckJob(staged: staged, asset: asset, receipt: receipt))
    }

    /// Asks Photos about the RAWs of `jobs` (one watched read). nil: Photos did not answer (it may still be
    /// stuck in an earlier check); the pairs then stay "RAW check pending" and are checked later.
    private func askPhotosAboutRAWs(_ jobs: [RAWCheckJob]) async -> (checks: [String: PhotosCheck], seconds: Double)? {
        if destination.kind == .photos && PhotoExporter.rawCheckBusy.isSet {
            log.append("An earlier RAW check is still waiting for Photos; \(jobs.count) items stay \"RAW check pending\"")
            return nil
        }
        let pending = jobs.map { (request: requests([$0.staged])[0], asset: $0.asset) }
        let destination = self.destination
        let answer = await PhotosWatchdog.run(seconds: rawCheckTimeout, {
            await destination.confirmResources(pending)
        })
        if answer == nil {
            log.append("Photos did not answer the RAW check of \(jobs.count) items in \(Int(rawCheckTimeout)) s; "
                       + "they stay \"RAW check pending\" and are checked again later")
        }
        return answer
    }

    /// The RAW-check worker: one read for whatever is waiting, one read at a time, off the import's
    /// path. Each read is watched: one that has not answered in `rawCheckTimeout` seconds is left
    /// (Photos may be stuck in it); its pairs and all later ones stay "RAW check pending", with
    /// their staged copies, and are checked again later (after the import, at the next launch).
    ///
    /// What a verdict may change:
    /// - No answer for a pair: it stays "RAW check pending". Never a failure.
    /// - "Not kept": asked again after `rawRecheckDelay` (Photos may still be taking the file in), and once
    ///   more at the end of the run. Only a repeated "not kept" changes anything, and then only to
    ///   "in Photos, RAW not confirmed" when the asset exists in Photos; never to a failure that Try Again
    ///   would answer with a second copy.
    private func runRAWChecks(_ queue: RAWCheckQueue, context: RunContext) async {
        let box = context.box
        var stalled = false
        var suspects: [RAWCheckJob] = []

        func stopped() -> Bool { stalled || context.isCancelled() || box.sync({ $0.stopAll }) }

        /// Applies one answer; returns the jobs Photos said "not kept" for.
        func apply(_ answer: (checks: [String: PhotosCheck], seconds: Double), to jobs: [RAWCheckJob]) -> [RAWCheckJob] {
            box.sync { $0.summary.timings.addReadBack(items: 0, seconds: answer.seconds) }
            var delivered: [(unit: ImportUnit, receipt: ImportReceipt, staged: StagedImportUnit?)] = []
            var notKept: [RAWCheckJob] = []
            var unanswered = 0
            for job in jobs {
                switch answer.checks[job.staged.unit.id] {
                case nil:
                    unanswered += 1
                case .notKept?:
                    notKept.append(job)
                case let check?:
                    var confirmed = job.receipt
                    confirmed.check = check
                    confirmed.resourcesPending = false
                    delivered.append((unit: job.staged.unit, receipt: confirmed, staged: Optional(job.staged)))
                }
            }
            if unanswered > 0 {
                log.append("Photos gave no answer for the RAW of \(unanswered) items; they stay \"RAW check pending\"")
            }
            box.sync { $0.snapshot.rawChecksWaiting = max(0, $0.snapshot.rawChecksWaiting - delivered.count) }
            completeAll(delivered, context: context, progressCounted: true)
            emitProgress(context, force: true)
            return notKept
        }

        while let jobs = await queue.next() {
            if stopped() { continue }
            guard let answer = await askPhotosAboutRAWs(jobs) else { stalled = true; continue }
            let again = apply(answer, to: jobs)
            if again.isEmpty { continue }
            // Photos may still be taking the files in: look again shortly, before concluding anything.
            log.append("Photos said \(again.count) RAW files were not kept; asking again in \(Int(rawRecheckDelay)) s")
            await self.sleep(rawRecheckDelay)
            if stopped() { continue }
            guard let second = await askPhotosAboutRAWs(again) else { stalled = true; continue }
            suspects.append(contentsOf: apply(second, to: again))
        }
        // End of the run: one more look at what is still "not kept", then conclude.
        if !suspects.isEmpty, !stopped() {
            await self.sleep(rawRecheckDelay)
            if !stopped(), let third = await askPhotosAboutRAWs(suspects) {
                for job in apply(third, to: suspects) { settleUnconfirmed(job, context: context) }
            }
        }
    }

    /// A pair Photos repeatedly said it did not fully keep. If its asset exists, it is in Photos (its JPEG
    /// is there): recorded as such, its copies kept, never added again. If Photos holds no such asset it
    /// is a real failure (the copies are kept; Try Again adds it). If Photos cannot be asked, it stays
    /// "RAW check pending".
    private func settleUnconfirmed(_ job: RAWCheckJob, context: RunContext) {
        let box = context.box
        let unit = job.staged.unit
        guard let found = destination.existingAssets([job.asset]) else {
            log.append("\(unit.name): the RAW is not confirmed and Photos cannot be asked whether the item exists; it stays \"RAW check pending\"")
            return
        }
        if found.contains(job.asset) {
            recordAll([ImportSessionState.Event(unitID: unit.id, status: .inPhotosRAWUnconfirmed(assetIdentifier: job.asset))],
                      fullSync: false, context: context)
            box.sync { box in
                box.snapshot.rawChecksWaiting = max(0, box.snapshot.rawChecksWaiting - 1)
            }
            log.append("\(unit.name) is in Photos but its RAW could not be confirmed after repeated checks; its copies are kept and it is not added again")
        } else {
            box.sync { box in
                box.snapshot.rawChecksWaiting = max(0, box.snapshot.rawChecksWaiting - 1)
            }
            // Its progress was counted when its RAW check was deferred: not counted twice (audit finding 11).
            failDelivery(job.staged, error: ImportDeliveryError.notKept(PhotosVerifier.notKeptReason), phase: .delivering,
                         context: context, progressCounted: true)
        }
        emitProgress(context, force: true)
    }

    /// After a change reported an error: which units' journaled assets exist after all (one read;
    /// empty when nothing was handed to Photos or this app cannot read Photos).
    private func landedAfterError(_ identifiers: [String: String]?, units: [ImportUnit], context: RunContext) -> [String: String] {
        guard let identifiers, !identifiers.isEmpty,
              let found = destination.existingAssets(Array(Set(identifiers.values)).sorted()), !found.isEmpty else { return [:] }
        var landed: [String: String] = [:]
        for unit in units {
            if let asset = identifiers[unit.id], found.contains(asset) { landed[unit.id] = asset }
        }
        return landed
    }

    /// Adds a block's read-back time (once per block) to the timings.
    private func recordReadBack(_ receipts: [String: ImportReceipt], items: Int, context: RunContext) {
        guard let seconds = receipts.values.compactMap(\.blockReadBackSeconds).max() else { return }
        context.box.sync { $0.summary.timings.addReadBack(items: items, seconds: seconds) }
    }

    private func requests(_ staged: [StagedImportUnit]) -> [ImportDeliveryRequest] {
        staged.map { ImportDeliveryRequest(unit: $0.unit, stagedFiles: $0.files, camera: ImportEngine.camera(for: $0.unit)) }
    }

    /// Whether `file` is already in `folder` as "name-2", "name-3"… (the names `uniqueURL` gives).
    static func keptUnderAnotherName(_ name: String, file: URL, in folder: URL) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var counter = 2
        while true {
            let candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)")
            guard FileManager.default.fileExists(atPath: candidate.path) else { return false }
            if FolderImportDestination.sameContents(candidate, file) { return true }
            counter += 1
        }
    }

    private func keepCopy(_ staged: StagedImportUnit, root: URL) throws {
        let fileManager = FileManager.default
        let folder = FolderImportDestination.folder(root: root, camera: ImportEngine.camera(for: staged.unit), date: staged.unit.sortDate)
        for (file, item) in zip(staged.files, staged.unit.items) {
            let name = LibraryStore.sanitize(item.filename, fallback: "file")
            let target = folder.appendingPathComponent(name)
            // Already kept (same bytes): nothing to do. A different file of the same name is never
            // taken as the copy; this one is kept under a new name (finding 14).
            if fileManager.fileExists(atPath: target.path) && FolderImportDestination.sameContents(target, file) { continue }
            // Kept under a new name by an earlier try (a retry after a name clash): not copied again
            // (outside review #17: every retry added IMG_0001-2, -3…).
            if Self.keptUnderAnotherName(name, file: file, in: folder) { continue }
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try fileManager.copyItem(at: file, to: ImportStagingJanitor.uniqueURL(for: name, in: folder))
        }
    }

    /// A failed delivery: the staged files stay (Try Again does not need the card), and it is
    /// reported. Causes that stop the import (Photos access lost, storage full) stop both stages.
    private func failDelivery(_ staged: StagedImportUnit, error: Error, phase: ImportPhase, context: RunContext,
                              progressCounted: Bool = false) {
        let box = context.box
        let unit = staged.unit
        if context.isCancelled(), !(error is ImportDeliveryError) {
            // Stopped (by you, or by iOS when the app was suspended) while Photos was adding it: the
            // copy stays to do, so Resume adds it; it is not reported as failed (it was, and then Resume
            // skipped it). When the change had reached Photos (identifier journaled) and this app cannot
            // look into Photos, Photos may have committed it all the same: it stays "inside a Photos
            // change", and the next run reports it as maybe in Photos rather than adding it again.
            if case .delivering(let asset?)? = box.sync({ $0.state.statuses[unit.id] }), destination.assetExists(asset) == nil {
                box.sync { $0.summary.cancelled = true }
                log.append("Stopped inside the Photos change of \(unit.name) (\(ImportErrorDetail(error).line)); the next run checks whether Photos has it before adding it")
                return
            }
            record(unit.id, .staged(staged.record), context: context)
            box.sync { $0.summary.cancelled = true }
            log.append("Stopped while adding \(unit.name) to Photos (\(ImportErrorDetail(error).line)); its copy is kept and it stays to do")
            return
        }
        let free = context.gauge.available
        var cause = ImportFailureClassifier.classify(error, phase: phase, file: unit.primary.relativePath,
                                                     needed: unit.totalSize, free: free)
        if cause == .cancelled || cause == .sourceDisconnected { cause = .photosBusy }
        let detail = ImportErrorDetail(error)
        if phase == .delivering, !progressCounted, !(error is ImportDeliveryError),
           ImportAwayPolicy.holdsDelivery(cause, facts: appFacts()) {
            // Photos refused the change while the phone was locked: not a failed photo. Its copy stays
            // here and to do, and it is added again once the phone is unlocked (`redeliverHeld`).
            if case .delivering(let asset?)? = box.sync({ $0.state.statuses[unit.id] }),
               !ImportEngine.photosRefusedBeforeCommit(error) {
                // Handed to Photos before it refused: it stays "inside a Photos change" (so a kill while
                // held never adds it blind), and after unlock it is looked for before it is added again.
                box.sync { $0.heldHanded[unit.id] = (asset, error) }
            } else {
                record(unit.id, .staged(staged.record), context: context)
            }
            box.sync { $0.heldDeliveries.append(staged) }
            log.append("\(unit.name): Photos did not take it while the phone was locked (\(detail.line)); it is added again after unlock")
            return
        }
        if phase == .delivering, !(error is ImportDeliveryError), !ImportEngine.photosRefusedBeforeCommit(error),
           case .delivering(let asset?)? = box.sync({ $0.state.statuses[unit.id] }), destination.assetExists(asset) == nil {
            // Photos reported an error after the change was handed to it, and this app cannot look into
            // Photos (add-only access): it may have committed the item all the same.
            markMaybeInPhotos(staged, error: error, phase: phase, progressCounted: progressCounted, context: context)
            return
        }
        failDeliveryPlainly(staged, error: error, phase: phase, cause: cause, detail: detail,
                            progressCounted: progressCounted, context: context)
    }

    /// It stays "may already be in Photos", so Try Again never adds a second copy on its own (Add Anyway can).
    private func markMaybeInPhotos(_ staged: StagedImportUnit, error: Error, phase: ImportPhase, progressCounted: Bool,
                                   context: RunContext) {
        let box = context.box
        let unit = staged.unit
        let detail = ImportErrorDetail(error)
        let reason = ImportDuplicateGuard.notRetriedReason
        record(unit.id, .failed(reason), context: context)
        box.sync { $0.summary.failed.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                          cause: .photosBusy, detail: detail, phase: phase)) }
        log.append("\(unit.name): Photos reported an error (\(detail.line)) after the change was handed to it; it may be in Photos, so it is not added again on its own")
        if progressCounted {
            box.sync { box in
                box.snapshot.deliveredUnits = max(0, box.snapshot.deliveredUnits - 1)
                box.snapshot.deliveredBytes = max(0, box.snapshot.deliveredBytes - unit.totalSize)
            }
            emitProgress(context, force: true)
        } else {
            finishProgress(unit, delivered: false, context: context)
        }
    }

    private func failDeliveryPlainly(_ staged: StagedImportUnit, error: Error, phase: ImportPhase, cause: ImportFailureCause,
                                     detail: ImportErrorDetail, progressCounted: Bool, context: RunContext) {
        let box = context.box
        let unit = staged.unit
        let reason = detail.description
        log.append("Failed \(unit.name) while \(phase.rawValue): \(cause.title); \(detail.line); the copied file is kept")
        if cause.stopsImport {
            box.sync { box in
                box.summary.stopCause = cause
                box.stopAll = true
                box.summary.failed.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                        cause: cause, detail: detail, phase: phase))
            }
            log.append("Stopping: \(cause.title)")
            // Stays staged and to do (the change was not committed): Resume adds it once the cause is fixed.
            record(unit.id, .staged(staged.record), context: context)
            return
        }
        // The change threw, so nothing of it was committed: not "may already be in Photos".
        record(unit.id, .staged(staged.record), context: context)
        record(unit.id, .failed(reason), context: context)
        box.sync { $0.summary.failed.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                          cause: cause, detail: detail, phase: phase)) }
        if progressCounted {
            // Counted as added when its RAW check was deferred; it was not.
            box.sync { box in
                box.snapshot.deliveredUnits = max(0, box.snapshot.deliveredUnits - 1)
                box.snapshot.deliveredBytes = max(0, box.snapshot.deliveredBytes - unit.totalSize)
            }
            emitProgress(context, force: true)
        } else {
            finishProgress(unit, delivered: false, context: context)
        }
    }

    /// Why a run stopped when its journal could not be written: a full device says so (the screen then
    /// asks for space, not "the app was closed"); anything else stays the error itself.
    static func journalFailureCause(_ error: Error) -> ImportFailureCause {
        if case .storageFull = ImportFailureClassifier.classify(error, phase: .recording, file: "") {
            return .storageFull(needed: nil, free: nil)
        }
        return .unknown(ImportErrorDetail(error))
    }

    /// Photos refused the change itself (the file, space or access), so nothing of it was committed.
    /// Any other error after the change was handed to Photos (interrupted, internal, unknown) leaves its
    /// outcome open.
    static func photosRefusedBeforeCommit(_ error: Error) -> Bool {
        if error is PhotoExportError { return true }
        switch ImportFailureClassifier.classify(error, phase: .delivering, file: "") {
        case .photosUnsupported, .photosPermission, .storageFull: return true
        default: return false
        }
    }

    /// Moves the kept copies of units Photos did not take (failed, still staged) into the app's own
    /// folder, so they are safe without Photos (finding 2). Each moved unit is recorded as done with
    /// no Photos asset, so it is never offered for deletion from the card when the session went to
    /// Photos. Returns the updated state, how many units moved, and the names that could not be moved.
    func keepStagedInFolder(state initial: ImportSessionState, unitIDs: [String], root: URL) async
        -> (ImportSessionState, Int, [String]) {
        var state = initial
        let staging = stagingDirectory(for: state.header.sessionID)
        let folder = FolderImportDestination(kind: .appFolder, root: root)
        var kept = 0
        var failures: [String] = []
        for unitID in unitIDs {
            guard let record = state.stagedRecords[unitID] else { continue }
            let unit = record.unit
            guard let staged = existingStaged(record, unit: unit, staging: staging) else {
                failures.append(unit.name)
                continue
            }
            do {
                let receipt = try await folder.deliver(unit, stagedFiles: staged.files, camera: ImportEngine.camera(for: unit))
                try? ledger.append(unit.items.map {
                    ImportLedger.Entry(identity: $0.identity, importedAt: Date(), destination: .appFolder, assetIdentifier: nil)
                })
                let event = ImportSessionState.Event(unitID: unitID, status: .done(assetIdentifier: nil))
                state.apply(event)
                try? journal.record(event, sessionID: state.header.sessionID)
                try? FileManager.default.removeItem(at: staged.directory)
                kept += 1
                log.append("Kept \(unit.name) in the app's folder (\(receipt.files.count) files); not in Photos")
            } catch {
                failures.append(unit.name)
                log.append("Could not move \(unit.name) to the app's folder: \(ImportErrorDetail(error).line)")
            }
        }
        if state.stagedRecords.isEmpty { try? FileManager.default.removeItem(at: staging) }
        return (state, kept, failures)
    }

    static let goneFromPhotosReason = "Not in Photos any more, so the copy on the card is kept."
    static let folderCopyMissingReason = "Its copy in this app's folder is missing or changed, so the file on the card is kept."

    /// App's folder: each file's copy as a path below the folder's root (nil for other destinations).
    static func deliveredFiles(_ unit: ImportUnit, _ receipt: ImportReceipt, destination: ImportDestination) -> [String: String]? {
        guard let folder = destination as? FolderImportDestination, folder.kind == .appFolder,
              receipt.files.count == unit.items.count else { return nil }
        let rootPath = folder.root.standardizedFileURL.path + "/"
        var result: [String: String] = [:]
        for (item, url) in zip(unit.items, receipt.files) {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath) else { return nil }
            result[item.id] = String(path.dropFirst(rootPath.count))
        }
        return result
    }

    /// Of `candidates`, the files whose imported copy is gone or changed now (file id -> reason): such a
    /// file is the only copy left and is never deleted from the card. Photos: the item was deleted since
    /// (only when Photos can be read). App's folder: the copy is missing, or its size or bytes differ
    /// from what was copied; a record without the copy's path (older versions) keeps the file too.
    static func copiesMissing(_ candidates: [ImportItem], state: ImportSessionState,
                              destination: ImportDestination) -> [String: String] {
        var result: [String: String] = [:]
        for id in goneFromPhotos(candidates, state: state, destination: destination) { result[id] = goneFromPhotosReason }
        guard state.header.options.destination == .appFolder else { return result }
        let folder = destination as? FolderImportDestination
        for item in candidates {
            guard let folder, folder.kind == .appFolder, let relative = state.deliveredFiles[item.id],
                  !relative.split(separator: "/").contains("..") else {
                result[item.id] = folderCopyMissingReason
                continue
            }
            let url = folder.root.appendingPathComponent(relative)
            let record = state.doneFileRecords[item.id]
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
            guard let size, size.int64Value == (record?.size ?? item.size) else {
                result[item.id] = folderCopyMissingReason
                continue
            }
            if let expected = record?.sha256 ?? record?.copySHA256, (try? ImportChecksum.sha256(of: url)) != expected {
                result[item.id] = folderCopyMissingReason
            }
        }
        return result
    }

    /// Of `candidates`, the files whose item in Photos is gone now (deleted since the import, in Photos
    /// or by Cull): the card holds the only copy left, so they are never deleted. Empty when the app
    /// cannot read Photos (add-only access) or the destination is not Photos.
    static func goneFromPhotos(_ candidates: [ImportItem], state: ImportSessionState,
                               destination: ImportDestination) -> Set<String> {
        guard state.header.options.destination == .photos, destination.kind == .photos else { return [] }
        var assetOf: [String: String] = [:]
        let wanted = Set(candidates.map(\.id))
        for unit in state.header.units where unit.contains(where: wanted.contains) {
            guard case .done(let asset?) = state.status(of: unit.joined(separator: "+")) else { continue }
            for file in unit { assetOf[file] = asset }
        }
        guard !assetOf.isEmpty, let found = destination.existingAssets(Array(Set(assetOf.values)).sorted()) else { return [] }
        return Set(assetOf.filter { !found.contains($0.value) }.keys)
    }

    /// Deletes verified files from the source. Never touches anything not verified in `state`, and
    /// re-establishes right before deleting that each file is the very one that was imported (finding
    /// 4): the same card (volume identity), the same size and dates as when it was copied, and, when
    /// a checksum was taken, the same bytes (the file is read again and hashed). Anything that cannot
    /// be confirmed is left on the card and reported.
    func deleteVerified(state: ImportSessionState, items: [ImportItem],
                        progress: @escaping (Int, Int) -> Void = { _, _ in }) async -> ImportDeleteReport {
        let candidates = ImportDeletePolicy.eligible(items, verifiedIDs: state.verifiedFileIDs,
                                                     destination: state.header.options.destination)
        guard !candidates.isEmpty else { return ImportDeleteReport() }
        guard source.supportsDelete else {
            return ImportDeleteReport(deleted: [], failed: candidates.map { ($0.filename, ImportSourceError.deleteNotSupported.localizedDescription) })
        }
        var report = ImportDeleteReport()
        if case .different = ImportDeleteIdentity.sameCard(recorded: state.header.sourceVolume, current: source.volumeIdentity) {
            report.failed = candidates.map { ($0.filename, ImportDeleteIdentity.differentCardReason) }
            log.append("Delete from card refused: the card is not the one imported from")
            return report
        }
        let gone = ImportEngine.copiesMissing(candidates, state: state, destination: destination)
        var confirmed: [ImportItem] = []
        let scratchFolder = stagingRoot.appendingPathComponent(".delete-check-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratchFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratchFolder) }
        for (index, item) in candidates.enumerated() {
            progress(index, candidates.count)
            if let reason = gone[item.id] {
                report.failed.append((item.filename, reason))
                continue
            }
            guard let record = state.doneFileRecords[item.id],
                  ImportDeleteIdentity.metadataMatches(record: record, current: item) else {
                report.failed.append((item.filename, ImportDeleteIdentity.notSameFileReason))
                continue
            }
            if let expected = record.sha256 {
                let scratch = scratchFolder.appendingPathComponent(LibraryStore.sanitize(item.filename, fallback: "file"))
                do {
                    // Hashed as it is read, nothing written, where the source can; else through a scratch copy.
                    let actual: String
                    if let read = try await source.readOriginalHash(item) {
                        actual = read
                    } else {
                        try await source.copyOriginal(item, to: scratch) { _ in }
                        actual = try ImportChecksum.sha256(of: scratch)
                    }
                    try? FileManager.default.removeItem(at: scratch)
                    guard actual == expected else {
                        report.failed.append((item.filename, ImportDeleteIdentity.notSameFileReason))
                        continue
                    }
                } catch {
                    try? FileManager.default.removeItem(at: scratch)
                    report.failed.append((item.filename, ImportDeleteIdentity.notSameFileReason))
                    continue
                }
            }
            confirmed.append(item)
        }
        progress(candidates.count, candidates.count)
        if !confirmed.isEmpty {
            let deleted = await source.delete(confirmed)
            report.deleted.append(contentsOf: deleted.deleted)
            report.failed.append(contentsOf: deleted.failed)
        }
        log.append("Deleted \(report.deleted.count) files from \(source.displayName); \(report.failed.count) could not be deleted")
        for (name, reason) in report.failed.prefix(50) {
            log.append("  not deleted: \(name): \(reason)")
        }
        return report
    }
}

enum ImportFormat {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

/// A pair whose RAW check waits for the worker.
struct RAWCheckJob {
    var staged: StagedImportUnit
    var asset: String
    var receipt: ImportReceipt
}

/// The RAW-check worker's queue: jobs added by the Photos stage, taken all at once by the worker.
final class RAWCheckQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var jobs: [RAWCheckJob] = []
    private var finished = false
    private var waiter: CheckedContinuation<Void, Never>?

    func enqueue(_ job: RAWCheckJob) {
        lock.lock()
        jobs.append(job)
        let waiting = waiter
        waiter = nil
        lock.unlock()
        waiting?.resume()
    }

    func finish() {
        lock.lock()
        finished = true
        let waiting = waiter
        waiter = nil
        lock.unlock()
        waiting?.resume()
    }

    private func take() -> (jobs: [RAWCheckJob], done: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let taken = jobs
        jobs = []
        return (taken, finished && taken.isEmpty)
    }

    private func wait(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        if !jobs.isEmpty || finished {
            lock.unlock()
            continuation.resume()
        } else {
            waiter = continuation
            lock.unlock()
        }
    }

    /// The jobs waiting (all of them), waiting for some if there are none; nil once finished and empty.
    func next() async -> [RAWCheckJob]? {
        while true {
            let (taken, done) = take()
            if !taken.isEmpty { return taken }
            if done { return nil }
            await withCheckedContinuation { wait($0) }
        }
    }
}

/// Puts a unit's new staging folder in place of its old one only once the new copy is complete.
enum ImportStagingSwap {
    /// Replaces `target` with `replacement` (both folders). The old folder is moved aside first and
    /// put back if the new one cannot be moved in, so the old copy is never lost on the way.
    static func replace(_ target: URL, with replacement: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: target.path) else {
            try fileManager.moveItem(at: replacement, to: target)
            return
        }
        let aside = target.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + ".old", isDirectory: true)
        try? fileManager.removeItem(at: aside)
        try fileManager.moveItem(at: target, to: aside)
        do {
            try fileManager.moveItem(at: replacement, to: target)
        } catch {
            try? fileManager.moveItem(at: aside, to: target)
            throw error
        }
        try? fileManager.removeItem(at: aside)
    }

    /// After the app ended between "move old aside" and "move new in": `target` is missing and
    /// `<target>.old` holds the copy the journal still records. Puts that copy back (and removes the
    /// unrecorded `<target>.new`), so the record finds its files and the copy is never left behind
    /// for the end of the run to delete with the staging folder (review-import item 8). True when
    /// something was put back.
    @discardableResult
    static func finishInterrupted(_ target: URL) -> Bool {
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: target.path) else { return false }
        let parent = target.deletingLastPathComponent()
        let aside = parent.appendingPathComponent(target.lastPathComponent + ".old", isDirectory: true)
        guard fileManager.fileExists(atPath: aside.path), (try? fileManager.moveItem(at: aside, to: target)) != nil else { return false }
        try? fileManager.removeItem(at: parent.appendingPathComponent(target.lastPathComponent + ".new", isDirectory: true))
        return true
    }
}
