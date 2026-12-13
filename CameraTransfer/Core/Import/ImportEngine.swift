import Foundation

/// What a destination returns for a delivered unit. Delivery counts as verified only with a receipt.
struct ImportReceipt: Equatable, Sendable {
    /// Photos local identifier (Photos destination).
    var assetIdentifier: String?
    /// Final file locations (app folder / share staging).
    var files: [URL] = []
}

/// Where imported files go. Implementations take staged files (complete, size-verified copies).
protocol ImportDestination: AnyObject {
    var kind: ImportDestinationKind { get }
    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt
    /// Whether the destination consumes the staged files (moves them), so the engine must not delete them.
    var keepsStagedFiles: Bool { get }
}

enum ImportDeliveryError: LocalizedError {
    case noAsset
    var errorDescription: String? {
        switch self {
        case .noAsset: return "Photos did not confirm that the item was created."
        }
    }
}

/// Photos library (add-only by default; into the chosen album with Full library access).
final class PhotosImportDestination: ImportDestination {
    let kind = ImportDestinationKind.photos
    let keepsStagedFiles = false

    func deliver(_ unit: ImportUnit, stagedFiles: [URL], camera: CameraModel?) async throws -> ImportReceipt {
        let primary = stagedFiles[0]
        let raw = stagedFiles.count > 1 ? stagedFiles[1] : nil
        let identifier = try await PhotoExporter.addItem(primary: primary,
                                                         alternateRAW: raw,
                                                         isVideo: unit.isVideo,
                                                         camera: camera,
                                                         captureDate: unit.primary.captureDate)
        guard let identifier else { throw ImportDeliveryError.noAsset }
        return ImportReceipt(assetIdentifier: identifier, files: [])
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
                let existing = (try? fileManager.attributesOfItem(atPath: target.path))?[.size] as? NSNumber
                if existing?.int64Value == item.size {
                    // Same name and size already there (an earlier interrupted run): keep it.
                    try? fileManager.removeItem(at: file)
                    result.append(target)
                    continue
                }
                let base = (item.filename as NSString).deletingPathExtension
                let ext = (item.filename as NSString).pathExtension
                target = directory.appendingPathComponent("\(base)-\(UUID().uuidString.prefix(4)).\(ext)")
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
    var deletedFromSource = 0
    var deleteFailures: [String] = []
    var sharedFiles: [URL] = []

    var line: String {
        var parts = ["\(imported) imported"]
        if skippedAlreadyImported > 0 { parts.append("\(skippedAlreadyImported) already imported") }
        if !skippedForSpace.isEmpty { parts.append("\(skippedForSpace.count) skipped (not enough space)") }
        if !failed.isEmpty { parts.append("\(failed.count) failed") }
        if deletedFromSource > 0 { parts.append("\(deletedFromSource) deleted from the card") }
        if !deleteFailures.isEmpty { parts.append("\(deleteFailures.count) could not be deleted") }
        return parts.joined(separator: ", ") + (cancelled || stopCause != nil ? " (stopped)" : "") + "."
    }

    /// Items that did not go through (failed or skipped for space).
    var notImportedCount: Int { failed.count + skippedForSpace.count }

    /// The main cause to report: why it stopped, else the most common per-item cause.
    var mainCause: ImportFailureCause? {
        if let stopCause { return stopCause }
        if !skippedForSpace.isEmpty { return skippedForSpace[0].cause ?? .storageFull(needed: nil, free: nil) }
        let causes = failed.compactMap(\.cause)
        guard !causes.isEmpty else { return cancelled ? .cancelled : nil }
        var counts: [String: (Int, ImportFailureCause)] = [:]
        for cause in causes {
            let key = cause.title
            counts[key] = ((counts[key]?.0 ?? 0) + 1, cause)
        }
        return counts.values.max { $0.0 < $1.0 }?.1
    }
}

struct ImportProgressSnapshot: Equatable, Sendable {
    var unitsDone = 0
    var unitsTotal = 0
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0
    var currentName = ""
}

/// Runs an import item by item: checks space, copies (cancellable, size-verified), delivers,
/// records in the ledger and the session journal after every unit, then moves on. A failure is
/// recorded and the next unit continues. Finished units are never imported again on resume.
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
    }

    static func camera(for unit: ImportUnit) -> CameraModel? {
        unit.items.lazy.compactMap { CameraModel.fromEXIF(make: nil, model: $0.cameraModelName) }.first
    }

    /// Starts a new session (journal header) for `units`.
    func begin(units: [ImportUnit], options: ImportOptions) throws -> ImportSessionState {
        let header = ImportSessionState.Header(sessionID: UUID().uuidString,
                                               sourceID: source.id,
                                               sourceName: source.displayName,
                                               options: options,
                                               units: units.map { $0.items.map(\.id) },
                                               unitNames: units.map(\.name),
                                               startedAt: Date())
        try journal.begin(header)
        log.append("Import started from \(source.displayName): \(units.count) items to \(options.destination.label)")
        return ImportSessionState(header: header)
    }

    /// Runs (or resumes) `state`. `units` must contain the session's units (looked up by id).
    func run(state initial: ImportSessionState,
             units: [ImportUnit],
             includeFailed: Bool = false,
             isCancelled: @escaping () -> Bool,
             onProgress: @escaping (ImportProgressSnapshot, ImportSessionState) -> Void,
             beforeUnit: @escaping (ImportUnit) -> Void = { _ in },
             afterUnit: @escaping (ImportUnit) -> Void = { _ in }) async -> (ImportRunSummary, ImportSessionState) {
        var state = initial
        var summary = ImportRunSummary()
        let options = state.header.options
        let unitByID = Dictionary(units.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let todo = state.remaining(includingFailed: includeFailed).compactMap { unitByID[$0] }
        var snapshot = ImportProgressSnapshot(unitsDone: 0, unitsTotal: todo.count,
                                              bytesDone: 0, bytesTotal: ImportPlanner.totalSize(todo))
        let ledgerIndex = LedgerProvider(identities: ledger.identities())
        let fileManager = FileManager.default
        let staging = stagingRoot.appendingPathComponent(state.header.sessionID, isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }

        func record(_ unit: ImportUnit, _ status: ImportUnitStatus) {
            let event = ImportSessionState.Event(unitID: unit.id, status: status)
            state.apply(event)
            do {
                try journal.record(event)
            } catch {
                log.append("Could not write the import journal: \(error.localizedDescription)")
            }
        }

        /// Failures in a row that look like the source going away; three mean it is gone.
        var disconnectsInARow = 0

        onProgress(snapshot, state)
        for (index, unit) in todo.enumerated() {
            if isCancelled() {
                summary.cancelled = true
                break
            }
            snapshot.currentName = unit.name
            onProgress(snapshot, state)
            let bytesBefore = snapshot.bytesDone

            // Already recorded by this importer (for example by a run that was killed after writing the
            // ledger but before the journal line).
            if unit.items.allSatisfy({ ledgerIndex.importedReason(for: $0) != nil }) {
                record(unit, .alreadyImported)
                summary.skippedAlreadyImported += 1
                snapshot.unitsDone = index + 1
                snapshot.bytesDone = bytesBefore + unit.totalSize
                onProgress(snapshot, state)
                continue
            }

            let decision = ImportSpace.decide(size: unit.totalSize, available: freeSpace(),
                                              destination: options.destination,
                                              keepCopy: options.alsoKeepCopy && keepCopyRoot != nil)
            if case .doesNotFit(let needed, let available) = decision {
                let reason = "needs \(ImportFormat.bytes(needed)) free, \(ImportFormat.bytes(available)) available"
                record(unit, .skippedForSpace(reason))
                summary.skippedForSpace.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                             cause: .storageFull(needed: needed, free: available),
                                                             phase: .checking))
                log.append("Skipped \(unit.name): \(reason)")
                snapshot.unitsDone = index + 1
                snapshot.bytesDone = bytesBefore + unit.totalSize
                onProgress(snapshot, state)
                continue
            }

            beforeUnit(unit)
            let unitDirectory = staging.appendingPathComponent("\(index)", isDirectory: true)
            var phase = ImportPhase.copying
            var currentFile = unit.primary.relativePath
            do {
                var staged: [URL] = []
                var copiedBefore: Int64 = 0
                for item in unit.items {
                    currentFile = item.relativePath
                    let target = unitDirectory.appendingPathComponent(LibraryStore.sanitize(item.filename, fallback: "file"))
                    let base = bytesBefore + copiedBefore
                    try await source.copyOriginal(item, to: target) { bytes in
                        snapshot.bytesDone = base + bytes
                        onProgress(snapshot, state)
                    }
                    let actual = (try fileManager.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? -1
                    if item.size > 0 && actual != item.size {
                        throw ImportSourceError.sizeMismatch(expected: item.size, actual: actual)
                    }
                    copiedBefore += item.size
                    staged.append(target)
                }
                if isCancelled() { throw CancellationError() }
                let camera = ImportEngine.camera(for: unit)
                phase = .keepingCopy
                if options.alsoKeepCopy, options.destination == .photos, let keepCopyRoot {
                    let folder = FolderImportDestination.folder(root: keepCopyRoot, camera: camera, date: unit.sortDate)
                    for (file, item) in zip(staged, unit.items) {
                        let target = folder.appendingPathComponent(LibraryStore.sanitize(item.filename, fallback: "file"))
                        if !fileManager.fileExists(atPath: target.path) {
                            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                            try fileManager.copyItem(at: file, to: target)
                        }
                    }
                }
                phase = .delivering
                let receipt = try await destination.deliver(unit, stagedFiles: staged, camera: camera)
                if destination.kind == .photos && receipt.assetIdentifier == nil {
                    throw ImportDeliveryError.noAsset
                }
                let now = Date()
                phase = .recording
                do {
                    try ledger.append(unit.items.map {
                        ImportLedger.Entry(identity: $0.identity, importedAt: now,
                                           destination: options.destination, assetIdentifier: receipt.assetIdentifier)
                    })
                } catch {
                    // The item is imported; only the "already imported" record failed. The journal still
                    // marks it done so a resume never imports it again.
                    let detail = ImportErrorDetail(error)
                    summary.failed.append(ImportFailure(unitID: unit.id, name: unit.name,
                                                        reason: "Imported, but not recorded as imported: \(detail.description)",
                                                        cause: .duplicateCheckFailed, detail: detail, phase: .recording))
                    log.append("Imported \(unit.name) but could not record it in the ledger: \(detail.line)")
                }
                record(unit, .done(assetIdentifier: receipt.assetIdentifier))
                disconnectsInARow = 0
                summary.imported += 1
                summary.sharedFiles.append(contentsOf: destination.kind == .share ? receipt.files : [])
                log.append("Imported \(unit.name)\(camera.map { " (\($0.shortName))" } ?? "")")
            } catch {
                try? fileManager.removeItem(at: unitDirectory)
                if error is CancellationError || isCancelled() {
                    summary.cancelled = true
                    log.append("Stopped during \(unit.name); it stays to do")
                    afterUnit(unit)
                    break
                }
                let free = freeSpace()
                let cause = ImportFailureClassifier.classify(error, phase: phase, file: currentFile,
                                                             needed: unit.totalSize, free: free)
                let detail = ImportErrorDetail(error)
                let reason = detail.description
                summary.failed.append(ImportFailure(unitID: unit.id, name: unit.name, reason: reason,
                                                    cause: cause, detail: detail, phase: phase))
                log.append("Failed \(unit.name) while \(phase.rawValue): \(cause.title). File \(currentFile), "
                           + "\(ImportFormat.bytes(unit.totalSize)); \(detail.line); free space "
                           + (free.map(ImportFormat.bytes) ?? "unknown"))
                if cause == .sourceDisconnected {
                    // Left to do (not marked failed), so Resume picks it up when the source is back.
                    disconnectsInARow += 1
                    if disconnectsInARow >= 3 {
                        summary.stopCause = .sourceDisconnected
                        log.append("Stopping: the source seems to be gone")
                        afterUnit(unit)
                        break
                    }
                } else if cause.stopsImport {
                    // Storage full, folder access or Photos access lost: the rest would fail the same way.
                    summary.stopCause = cause
                    log.append("Stopping: \(cause.title)")
                    afterUnit(unit)
                    break
                } else {
                    disconnectsInARow = 0
                    record(unit, .failed(reason))
                }
            }
            try? fileManager.removeItem(at: unitDirectory)
            afterUnit(unit)
            snapshot.unitsDone = index + 1
            snapshot.bytesDone = bytesBefore + unit.totalSize
            onProgress(snapshot, state)
        }
        snapshot.currentName = ""
        onProgress(snapshot, state)
        log.append("Import \(summary.cancelled ? "stopped" : "finished"): \(summary.line)")
        return (summary, state)
    }

    /// Deletes verified files from the source. Never touches anything not verified in `state`.
    func deleteVerified(state: ImportSessionState, items: [ImportItem]) async -> ImportDeleteReport {
        let eligible = ImportDeletePolicy.eligible(items, verifiedIDs: state.verifiedFileIDs,
                                                   destination: state.header.options.destination)
        guard !eligible.isEmpty else { return ImportDeleteReport() }
        guard source.supportsDelete else {
            return ImportDeleteReport(deleted: [], failed: eligible.map { ($0.filename, ImportSourceError.deleteNotSupported.localizedDescription) })
        }
        let report = await source.delete(eligible)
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
