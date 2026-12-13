import Foundation

// "Import from card or USB": a memory card in a card reader, or a camera in USB mass-storage mode
// (DJI Osmo Action 6 "USB Mode"), both of which iOS shows as an external drive. Pure parts here;
// the copying / Photos side is in CardImportExecutor.swift.

enum CardFileKind: String, Codable, CaseIterable, Sendable {
    case photo
    case raw
    case video
    /// Proxy and sidecar files cameras write next to the real ones (DJI .LRF low-res proxies,
    /// .THM thumbnails, .SRT telemetry, separate audio tracks). Ignored.
    case sidecar
    case other

    static let photoExtensions: Set<String> = ["jpg", "jpeg", "heic", "hif"]
    static let videoExtensions: Set<String> = ["mp4", "mov"]
    static let sidecarExtensions: Set<String> = ["lrf", "thm", "srt", "aac", "wav"]

    static func classify(_ filename: String) -> CardFileKind {
        let ext = (filename as NSString).pathExtension.lowercased()
        if photoExtensions.contains(ext) { return .photo }
        if RawPairing.rawExtensions.contains(ext) { return .raw }
        if videoExtensions.contains(ext) { return .video }
        if sidecarExtensions.contains(ext) { return .sidecar }
        return .other
    }

    var label: String {
        switch self {
        case .photo: return "Photos"
        case .raw: return "RAW"
        case .video: return "Videos"
        case .sidecar: return "Ignored proxies/sidecars"
        case .other: return "Other files"
        }
    }
}

/// One file found on the card.
struct CardFile: Identifiable, Hashable, Sendable {
    let url: URL
    /// Path relative to the card root (starting at DCIM when there is one), "/" separated.
    let relativePath: String
    let kind: CardFileKind
    let size: Int64
    let modified: Date

    var id: String { relativePath }
    var filename: String { (relativePath as NSString).lastPathComponent }
    var directory: String { (relativePath as NSString).deletingLastPathComponent }

    /// Identity for "new since last import": path + size + modification time (whole seconds).
    /// Files are never hashed (videos can be many gigabytes).
    var importKey: String {
        CardImport.importKey(relativePath: relativePath, size: size, modified: modified)
    }
}

struct CardKindSummary: Equatable, Sendable {
    var count = 0
    var bytes: Int64 = 0
    var newCount = 0
    var newBytes: Int64 = 0
}

/// Per-camera options, persisted.
struct CardImportOptions: Codable, Equatable, Sendable {
    var addPhotos = true
    var importRAW = true
    var addVideos = false
    var keepCopy = false
    var onlyNew = true

    init(addPhotos: Bool = true, importRAW: Bool = true, addVideos: Bool = false, keepCopy: Bool = false, onlyNew: Bool = true) {
        self.addPhotos = addPhotos
        self.importRAW = importRAW
        self.addVideos = addVideos
        self.keepCopy = keepCopy
        self.onlyNew = onlyNew
    }

    private enum CodingKeys: String, CodingKey { case addPhotos, importRAW, addVideos, keepCopy, onlyNew }

    /// Tolerant: missing keys take the defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CardImportOptions()
        addPhotos = ((try? container.decodeIfPresent(Bool.self, forKey: .addPhotos)) ?? nil) ?? defaults.addPhotos
        importRAW = ((try? container.decodeIfPresent(Bool.self, forKey: .importRAW)) ?? nil) ?? defaults.importRAW
        addVideos = ((try? container.decodeIfPresent(Bool.self, forKey: .addVideos)) ?? nil) ?? defaults.addVideos
        keepCopy = ((try? container.decodeIfPresent(Bool.self, forKey: .keepCopy)) ?? nil) ?? defaults.keepCopy
        onlyNew = ((try? container.decodeIfPresent(Bool.self, forKey: .onlyNew)) ?? nil) ?? defaults.onlyNew
    }

    static func key(for camera: CameraModel) -> String { "cardImportOptions.\(camera.rawValue)" }

    static func load(for camera: CameraModel, defaults: UserDefaults = .standard) -> CardImportOptions {
        guard let data = defaults.data(forKey: key(for: camera)),
              let options = try? JSONDecoder().decode(CardImportOptions.self, from: data) else {
            return CardImportOptions()
        }
        return options
    }

    func save(for camera: CameraModel, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: CardImportOptions.key(for: camera))
        }
    }

    /// Whether files of this kind go to Photos at all.
    func wants(_ kind: CardFileKind) -> Bool {
        switch kind {
        case .photo: return addPhotos
        case .raw: return importRAW
        case .video: return addVideos
        case .sidecar, .other: return false
        }
    }
}

/// One unit of work: the files of one Photos item (a RAW+JPEG pair is one item).
struct CardImportItem: Identifiable, Equatable, Sendable {
    let files: [CardFile]
    var id: String { files.map(\.relativePath).joined(separator: "+") }
    var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }
    var isVideo: Bool { files.contains { $0.kind == .video } }
    var name: String { files.first?.filename ?? "" }
}

enum CardImport {
    static func importKey(relativePath: String, size: Int64, modified: Date) -> String {
        "\(relativePath.uppercased())|\(size)|\(Int(modified.timeIntervalSince1970.rounded(.down)))"
    }

    /// Path of `url` below `root`, starting at the DCIM folder when there is one, so that picking the
    /// card root or its DCIM folder gives the same keys.
    static func relativePath(of url: URL, root: URL) -> String {
        let rootComponents = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        var components = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        if components.starts(with: rootComponents) {
            components.removeFirst(rootComponents.count)
        } else {
            components = [url.lastPathComponent]
        }
        // Picking the DCIM folder itself: its name is the root's last component.
        if let dcim = components.firstIndex(where: { $0.uppercased() == "DCIM" }) {
            components.removeFirst(dcim)
        } else if root.lastPathComponent.uppercased() == "DCIM" {
            components.insert("DCIM", at: 0)
        }
        return components.joined(separator: "/")
    }

    static func summarize(_ files: [CardFile], imported: Set<String>) -> [CardFileKind: CardKindSummary] {
        var result: [CardFileKind: CardKindSummary] = [:]
        for file in files {
            var summary = result[file.kind] ?? CardKindSummary()
            summary.count += 1
            summary.bytes += file.size
            if !imported.contains(file.importKey) {
                summary.newCount += 1
                summary.newBytes += file.size
            }
            result[file.kind] = summary
        }
        return result
    }

    /// What to import, in a stable order. A RAW is paired with its JPEG sibling (same folder and name)
    /// when both are wanted, exactly like PhotoExporter pairs them; otherwise each file is its own item.
    static func plan(files: [CardFile], options: CardImportOptions, imported: Set<String>) -> [CardImportItem] {
        let candidates = files
            .filter { options.wants($0.kind) }
            .filter { !options.onlyNew || !imported.contains($0.importKey) }
            .sorted { $0.relativePath < $1.relativePath }

        func pairKey(_ file: CardFile) -> String {
            file.directory.uppercased() + "|" + RawPairing.stem(of: file.filename)
        }
        var jpegByKey: [String: CardFile] = [:]
        for file in candidates where file.kind == .photo && FileKind.classify(filename: file.filename) == .jpeg {
            if jpegByKey[pairKey(file)] == nil { jpegByKey[pairKey(file)] = file }
        }
        // JPEG path -> its RAW (ORF preferred over ORI when a camera writes both).
        var rawForJPEG: [String: CardFile] = [:]
        for file in candidates where file.kind == .raw {
            guard let jpeg = jpegByKey[pairKey(file)] else { continue }
            if let current = rawForJPEG[jpeg.relativePath],
               RawPairing.rawPriority(current.filename) <= RawPairing.rawPriority(file.filename) {
                continue
            }
            rawForJPEG[jpeg.relativePath] = file
        }
        let pairedRAWs = Set(rawForJPEG.values.map(\.relativePath))

        var items: [CardImportItem] = []
        for file in candidates {
            if pairedRAWs.contains(file.relativePath) { continue }
            if let raw = rawForJPEG[file.relativePath] {
                items.append(CardImportItem(files: [file, raw]))
            } else {
                items.append(CardImportItem(files: [file]))
            }
        }
        return items
    }

    static func totalSize(_ items: [CardImportItem]) -> Int64 {
        items.reduce(0) { $0 + $1.totalSize }
    }
}

/// Whether there is room on the phone before copying an item.
enum FreeSpacePolicy {
    /// Kept free on top of what the item needs.
    static let margin: Int64 = 500 * 1024 * 1024

    /// The app's own copy (temporary or kept) plus, when it goes to Photos, Photos' copy.
    static func required(size: Int64, addsToPhotos: Bool) -> Int64 {
        size * (addsToPhotos ? 2 : 1) + margin
    }

    static func hasRoom(size: Int64, freeBytes: Int64?, addsToPhotos: Bool) -> Bool {
        guard let freeBytes else { return true }  // unknown: let the copy itself fail if it must
        return freeBytes >= required(size: size, addsToPhotos: addsToPhotos)
    }

    static func freeBytes() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) else {
            return nil
        }
        return values.volumeAvailableCapacityForImportantUsage
    }
}

/// Scans a card or USB drive recursively. Reads only names, sizes and dates.
enum CardScanner {
    struct Result: Sendable {
        var files: [CardFile] = []
        var ignored = 0
    }

    static func scan(root: URL, isCancelled: () -> Bool = { false }, progress: (Int) -> Void = { _ in }) throws -> Result {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: root,
                                                              includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw CocoaError(.fileReadNoPermission)
        }
        var result = Result()
        var seen = 0
        for case let url as URL in enumerator {
            if isCancelled() { throw CancellationError() }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            seen += 1
            if seen % 200 == 0 { progress(seen) }
            let name = url.lastPathComponent
            // macOS/Windows litter ("._x", "Thumbs.db") and anything that is not a camera file.
            if name.hasPrefix("._") {
                result.ignored += 1
                continue
            }
            let kind = CardFileKind.classify(name)
            guard kind == .photo || kind == .raw || kind == .video else {
                result.ignored += 1
                continue
            }
            result.files.append(CardFile(url: url,
                                         relativePath: CardImport.relativePath(of: url, root: root),
                                         kind: kind,
                                         size: Int64(values.fileSize ?? 0),
                                         modified: values.contentModificationDate ?? Date(timeIntervalSince1970: 0)))
        }
        progress(seen)
        result.files.sort { $0.relativePath < $1.relativePath }
        return result
    }
}

/// Keys of files already imported from a camera's cards (Application Support/CardImport/<camera>.json).
final class CardImportHistory: @unchecked Sendable {
    let fileURL: URL
    private let lock = NSLock()
    private var cache: Set<String>?

    init(camera: CameraModel, directory: URL? = nil) {
        let base = directory ?? (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory).appendingPathComponent("CardImport", isDirectory: true)
        fileURL = base.appendingPathComponent("\(camera.rawValue).json")
    }

    func importedKeys() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    func markImported(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var set = loadLocked()
        set.formUnion(keys)
        cache = set
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(set.sorted()).write(to: fileURL, options: .atomic)
        } catch {
            // Only means the files are offered again next time.
        }
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        cache = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadLocked() -> Set<String> {
        if let cache { return cache }
        var set: Set<String> = []
        if let data = try? Data(contentsOf: fileURL), let list = try? JSONDecoder().decode([String].self, from: data) {
            set = Set(list)
        }
        cache = set
        return set
    }
}
