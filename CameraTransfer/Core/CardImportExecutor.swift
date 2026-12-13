import Foundation

struct CardImportProgress: Equatable, Sendable {
    var done: Int
    var total: Int
    var currentName: String
}

struct CardImportResult: Equatable, Sendable {
    var photosAdded = 0
    var rawPairsAdded = 0
    var rawAdded = 0
    var videosAdded = 0
    var keptInApp = 0
    var skippedForSpace: [String] = []
    var failures: [String] = []
    var cancelled = false

    var addedTotal: Int { photosAdded + rawPairsAdded + rawAdded + videosAdded }

    var summaryLine: String {
        var parts: [String] = []
        if photosAdded > 0 { parts.append("\(photosAdded) photo\(photosAdded == 1 ? "" : "s")") }
        if rawPairsAdded > 0 { parts.append("\(rawPairsAdded) RAW+JPEG") }
        if rawAdded > 0 { parts.append("\(rawAdded) RAW") }
        if videosAdded > 0 { parts.append("\(videosAdded) video\(videosAdded == 1 ? "" : "s")") }
        var line = parts.isEmpty ? "Nothing added to Photos" : "Added " + parts.joined(separator: ", ") + " to Photos"
        if keptInApp > 0 { line += "; \(keptInApp) kept in the app folder" }
        if !skippedForSpace.isEmpty { line += "; \(skippedForSpace.count) skipped (not enough space)" }
        if !failures.isEmpty { line += "; \(failures.count) failed" }
        if cancelled { line += " (cancelled)" }
        return line + "."
    }
}

/// Copies the planned files one item at a time from the card (security-scoped, kept open by the caller)
/// into the app, adds them to Photos through PhotoExporter (add-only unless RAW pairing has Limited
/// access; recorded in PhotoLinkStore), and deletes temporary copies. File URL based throughout.
@MainActor
final class CardImportExecutor {
    let camera: CameraModel
    private let history: CardImportHistory
    private let library: LibraryStore

    init(camera: CameraModel, history: CardImportHistory, library: LibraryStore = .shared) {
        self.camera = camera
        self.history = history
        self.library = library
    }

    func run(items: [CardImportItem],
             options: CardImportOptions,
             freeBytes: () -> Int64? = FreeSpacePolicy.freeBytes,
             progress: (CardImportProgress) -> Void,
             isCancelled: () -> Bool) async -> CardImportResult {
        var result = CardImportResult()
        var importedKeys: [String] = []
        let fileManager = FileManager.default
        let tempRoot = fileManager.temporaryDirectory.appendingPathComponent("CardImport-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: tempRoot) }

        for (index, item) in items.enumerated() {
            if isCancelled() {
                result.cancelled = true
                break
            }
            progress(CardImportProgress(done: index, total: items.count, currentName: item.name))

            if !FreeSpacePolicy.hasRoom(size: item.totalSize, freeBytes: freeBytes(), addsToPhotos: true) {
                let needed = ByteCountFormatter.string(fromByteCount: FreeSpacePolicy.required(size: item.totalSize, addsToPhotos: true), countStyle: .file)
                result.skippedForSpace.append("\(item.name): needs about \(needed) free on this iPhone")
                continue
            }

            let directory = options.keepCopy
                ? keptFolder(for: item)
                : tempRoot.appendingPathComponent("\(index)", isDirectory: true)
            do {
                var local: [URL] = []
                for file in item.files {
                    let destination = directory.appendingPathComponent(LibraryStore.sanitize(file.filename, fallback: "file"))
                    try await CardImportExecutor.copy(file.url, to: destination, expectedSize: file.size)
                    local.append(destination)
                }
                let export = try await PhotoExporter.export(local, camera: camera)
                if export.added > 0 && export.failures.isEmpty {
                    importedKeys.append(contentsOf: item.files.map(\.importKey))
                    if item.isVideo {
                        result.videosAdded += 1
                    } else if item.files.count > 1 {
                        result.rawPairsAdded += 1
                    } else if item.files.first?.kind == .raw {
                        result.rawAdded += 1
                    } else {
                        result.photosAdded += 1
                    }
                    if options.keepCopy { result.keptInApp += item.files.count }
                } else {
                    let reason = export.failures.isEmpty ? "Photos did not accept it" : export.failures.joined(separator: "; ")
                    result.failures.append("\(item.name): \(reason)")
                }
            } catch {
                if error is CancellationError {
                    result.cancelled = true
                    break
                }
                result.failures.append("\(item.name): \(CameraError.userMessage(for: error, baseURL: nil))")
            }
            if !options.keepCopy {
                try? fileManager.removeItem(at: directory)
            }
            if importedKeys.count >= 50 {
                history.markImported(importedKeys)
                importedKeys = []
            }
        }
        history.markImported(importedKeys)
        progress(CardImportProgress(done: items.count, total: items.count, currentName: ""))
        return result
    }

    /// `Documents/<Camera>/Imported/<folder on the card>/`.
    private func keptFolder(for item: CardImportItem) -> URL {
        var url = library.folder(for: camera).appendingPathComponent("Imported", isDirectory: true)
        let directory = item.files.first?.directory ?? ""
        for component in directory.split(separator: "/") {
            url = url.appendingPathComponent(LibraryStore.sanitize(String(component), fallback: "folder"), isDirectory: true)
        }
        return url
    }

    /// Copies off the main actor (multi-GB videos); reuses an existing copy of the same size.
    nonisolated static func copy(_ source: URL, to destination: URL, expectedSize: Int64) async throws {
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                let existing = (try? fileManager.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber
                if existing?.int64Value == expectedSize { return }
                try fileManager.removeItem(at: destination)
            }
            let partial = destination.deletingLastPathComponent().appendingPathComponent("." + destination.lastPathComponent + ".part")
            try? fileManager.removeItem(at: partial)
            try fileManager.copyItem(at: source, to: partial)
            try fileManager.moveItem(at: partial, to: destination)
        }.value
    }
}
