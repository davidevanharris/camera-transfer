import Foundation

/// Pure planning of what an action touches. Nothing is ever deleted that the user did not mark reject.
enum CullActionPlanner {
    /// Shots the user marked reject (never keepers or undecided).
    static func rejects(_ items: [CullItem], decisions: [CullContentID: CullDecision]) -> [CullItem] {
        items.filter { decisions[$0.id] == .reject }
    }

    static func keepers(_ items: [CullItem], decisions: [CullContentID: CullDecision]) -> [CullItem] {
        items.filter { decisions[$0.id] == .keep }
    }

    static func totalSize(_ items: [CullItem]) -> Int64 {
        items.reduce(0) { $0 + $1.totalSize }
    }

    static func fileCount(_ items: [CullItem]) -> Int {
        items.reduce(0) { $0 + max(1, $1.files.count) }
    }

    /// Files to add to Photos for one keeper: the JPEG plus one RAW (ORF preferred over ORI; Photos keeps one
    /// RAW per item), or the RAW alone.
    static func photosFiles(for item: CullItem) -> [CullFileRef] {
        let jpeg = item.files.first { $0.role == .jpeg }
        let raw = item.files.filter { $0.role == .raw }
            .sorted { RawPairing.rawPriority($0.filename) < RawPairing.rawPriority($1.filename) }
            .first
        return [jpeg, raw].compactMap { $0 }
    }

    /// CSV of decisions: one row per file.
    static func csv(items: [CullItem], decisions: [CullContentID: CullDecision], suggestions: [CullContentID: CullSuggestion]) -> String {
        var lines = ["filename,decision,suggestion,shot,capture_time,path"]
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for item in items {
            let decision = (decisions[item.id] ?? .undecided).rawValue
            let suggestion = suggestions[item.id]?.rawValue ?? ""
            let time = item.captureDate.map { formatter.string(from: $0) } ?? ""
            if item.files.isEmpty {
                lines.append([item.name, decision, suggestion, item.name, time, item.assetIdentifier ?? ""].map(csvField).joined(separator: ","))
            } else {
                for file in item.files {
                    lines.append([file.filename, decision, suggestion, item.name, time, file.relativePath].map(csvField).joined(separator: ","))
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Plain text: keepers then rejects, one file name per line.
    static func textList(items: [CullItem], decisions: [CullContentID: CullDecision]) -> String {
        func names(_ list: [CullItem]) -> [String] {
            list.flatMap { $0.files.isEmpty ? [$0.name] : $0.fileNames }
        }
        let keep = names(keepers(items, decisions: decisions))
        let reject = names(rejects(items, decisions: decisions))
        return "Keepers (\(keep.count) files)\n" + keep.joined(separator: "\n")
            + "\n\nRejects (\(reject.count) files)\n" + reject.joined(separator: "\n") + "\n"
    }

    static func csvField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    /// The app's camera for an EXIF model name (for Photos records and Library folders).
    static func camera(forModel model: String?, files: [CullFileRef]) -> CameraModel? {
        let text = (model ?? "").uppercased()
        if text.contains("OM-5") { return .om5 }
        if text.contains("OM-3") { return .olympus }
        if text.contains("GR IV") || text.contains("GR4") { return .ricoh }
        if text.contains("ILCE-7CR") || text.contains("A7CR") { return .sony }
        if text.contains("ACTION") || text.contains("DJI") || text.contains("OSMO") { return .djiAction6 }
        for file in files where file.role == .raw {
            if let camera = RawPairing.camera(forRAWFilename: file.filename) { return camera }
        }
        return nil
    }
}

struct CullKeeperImportResult: Equatable, Sendable {
    var added = 0
    var copied = 0
    var skippedForSpace: [String] = []
    var failures: [String] = []
    var cancelled = false

    /// "Added 6 photos to Photos. 2 photos were not imported: not enough space." Counts with their nouns,
    /// one sentence per fact ("Added 6 to Photos; 2 failed; cancelled." left the reader to guess).
    var summary: String {
        var sentences: [String] = []
        if added > 0 { sentences.append("Added \(CountText.of(added, "photo")) to Photos.") }
        if copied > 0 { sentences.append("Copied \(CountText.of(copied, "photo")) into this app.") }
        if added == 0 && copied == 0 { sentences.append(cancelled ? "Stopped before anything was imported." : "Nothing was imported.") }
        if !skippedForSpace.isEmpty {
            let count = skippedForSpace.count
            sentences.append("\(CountText.of(count, "photo")) \(count == 1 ? "was" : "were") not imported: not enough space.")
        }
        if !failures.isEmpty {
            let count = failures.count
            sentences.append("\(CountText.of(count, "photo")) could not be imported.")
        }
        if cancelled && (added > 0 || copied > 0) { sentences.append("Stopped before the rest.") }
        return sentences.joined(separator: " ")
    }
}

/// Imports keepers from a card or folder: to Photos through `PhotoExporter` (add-only; RAW+JPEG as one
/// item; recorded in PhotoLinkStore), or as copies in the app's Library.
@MainActor
enum CullKeeperImporter {
    static func addToPhotos(_ items: [CullItem],
                            progress: (Int, Int) -> Void,
                            isCancelled: () -> Bool) async -> CullKeeperImportResult {
        var result = CullKeeperImportResult()
        let fileManager = FileManager.default
        let tempRoot = fileManager.temporaryDirectory.appendingPathComponent("CullImport-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: tempRoot) }
        for (index, item) in items.enumerated() {
            if isCancelled() {
                result.cancelled = true
                break
            }
            progress(index, items.count)
            let files = CullActionPlanner.photosFiles(for: item)
            let size = files.reduce(0) { $0 + $1.size }
            if !CullSpacePolicy.hasRoom(size: size, freeBytes: CullSpacePolicy.freeBytes(), addsToPhotos: true) {
                result.skippedForSpace.append(item.name)
                continue
            }
            let directory = tempRoot.appendingPathComponent("\(index)", isDirectory: true)
            do {
                var local: [URL] = []
                for file in files {
                    let destination = directory.appendingPathComponent(LibraryStore.sanitize(file.filename, fallback: "file"))
                    try await CullFileCopy.copy(file.url, to: destination, expectedSize: file.size)
                    local.append(destination)
                }
                let camera = CullActionPlanner.camera(forModel: item.cameraKey, files: item.files)
                let export = try await PhotoExporter.export(local, camera: camera)
                if export.added > 0 && export.failures.isEmpty {
                    result.added += 1
                } else {
                    result.failures.append("\(item.name): " + (export.failures.isEmpty ? "Photos did not accept it" : export.failures.joined(separator: "; ")))
                }
            } catch {
                result.failures.append("\(item.name): \(error.localizedDescription)")
            }
            try? fileManager.removeItem(at: directory)
        }
        progress(items.count, items.count)
        return result
    }

    /// Copies every file of the keepers to Documents/<Camera>/Culled/<folder on the card>/.
    static func copyToLibrary(_ items: [CullItem],
                              library: LibraryStore = .shared,
                              progress: (Int, Int) -> Void,
                              isCancelled: () -> Bool) async -> CullKeeperImportResult {
        var result = CullKeeperImportResult()
        for (index, item) in items.enumerated() {
            if isCancelled() {
                result.cancelled = true
                break
            }
            progress(index, items.count)
            let size = item.totalSize
            if !CullSpacePolicy.hasRoom(size: size, freeBytes: CullSpacePolicy.freeBytes(), addsToPhotos: false) {
                result.skippedForSpace.append(item.name)
                continue
            }
            let camera = CullActionPlanner.camera(forModel: item.cameraKey, files: item.files)
            var base = camera.map { library.folder(for: $0) } ?? library.documentsURL.appendingPathComponent("Culled", isDirectory: true)
            if camera != nil { base = base.appendingPathComponent("Culled", isDirectory: true) }
            do {
                for file in item.files {
                    var folder = base
                    for component in (file.relativePath as NSString).deletingLastPathComponent.split(separator: "/") {
                        folder = folder.appendingPathComponent(LibraryStore.sanitize(String(component), fallback: "folder"), isDirectory: true)
                    }
                    let destination = folder.appendingPathComponent(LibraryStore.sanitize(file.filename, fallback: "file"))
                    try await CullFileCopy.copy(file.url, to: destination, expectedSize: file.size)
                }
                result.copied += 1
            } catch {
                result.failures.append("\(item.name): \(error.localizedDescription)")
            }
        }
        progress(items.count, items.count)
        return result
    }
}
