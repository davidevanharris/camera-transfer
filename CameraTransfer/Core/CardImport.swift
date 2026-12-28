import Foundation

// Folder scanning and the old "Import from card or USB" history. The importer (Core/Import) uses the
// scanner for folder sources and reads the history so that files imported by the old flow are still
// recognised as imported.

enum CardFileKind: String, Codable, CaseIterable, Sendable {
    case photo
    case raw
    case video
    /// Proxy and sidecar files cameras write next to the real ones (DJI .LRF low-res proxies,
    /// .THM thumbnails, .SRT telemetry, separate audio tracks). Ignored.
    case sidecar
    case other

    /// From the camera catalog: Panasonic HLG photos (HSP) too.
    static let photoExtensions: Set<String> = ["jpg", "jpeg", "heic", "hif", "hsp"]
    /// From the camera catalog: Canon Cinema RAW Light (CRM), Nikon N-RAW (NEV), GoPro 360 (360) and
    /// DJI Osmo 360 (OSV) videos too. Photos may not open all of them; the import says so per file.
    static let videoExtensions: Set<String> = ["mp4", "mov", "crm", "nev", "360", "osv"]
    /// From the camera catalog: GoPro low-res proxies (LRV), Sony clip metadata (XML), XMP sidecars and
    /// DJI's SCR/XRF files too. Never imported.
    static let sidecarExtensions: Set<String> = ["lrf", "thm", "srt", "aac", "wav", "lrv", "xml", "xmp", "scr", "xrf"]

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

enum CardImport {
    static func importKey(relativePath: String, size: Int64, modified: Date) -> String {
        "\(relativePath.uppercased())|\(size)|\(Int(modified.timeIntervalSince1970.rounded(.down)))"
    }

    /// Path of `url` below `root`, so that picking the card root or its DCIM folder gives the same
    /// keys ("DCIM/100OMSYS/P1.JPG"). Everything below the picked root is kept: a folder holding
    /// several card copies ("A/DCIM/...", "B/DCIM/...") gives every file its own path (finding 9).
    static func relativePath(of url: URL, root: URL) -> String {
        let rootComponents = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        var components = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        if components.starts(with: rootComponents) {
            components.removeFirst(rootComponents.count)
        } else {
            components = [url.lastPathComponent]
        }
        // Picking the DCIM folder itself: its name is the root's last component.
        if root.lastPathComponent.uppercased() == "DCIM" {
            components.insert("DCIM", at: 0)
        }
        return components.joined(separator: "/")
    }

    /// The URL of a `relativePath` below `root` (the inverse of `relativePath(of:root:)`). Nil for a path
    /// that is absolute or resolves outside `root` (".." components), so a recorded path can never reach
    /// a file beyond the card.
    static func url(forRelativePath relativePath: String, root: URL) -> URL? {
        if relativePath.hasPrefix("/") { return nil }
        var parts = relativePath.split(separator: "/").map(String.init)
        if root.lastPathComponent.uppercased() == "DCIM", let first = parts.first, first.uppercased() == "DCIM" {
            parts.removeFirst()
        }
        var url = root
        for component in parts { url.appendPathComponent(component) }
        let rootPath = root.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard url.standardizedFileURL.path.hasPrefix(prefix) else { return nil }
        return url
    }
}

/// Scans a card or USB drive recursively. Reads only names, sizes and dates.
enum CardScanner {
    struct Result: Sendable {
        var files: [CardFile] = []
        var ignored = 0
        /// Folders and files the card would not let the scan read (a flaky card, a damaged folder): the
        /// list is missing whatever they hold, and must never be taken for the whole card.
        var unreadable = 0
    }

    static func scan(root: URL, isCancelled: () -> Bool = { false }, progress: (Int) -> Void = { _ in }) throws -> Result {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let errors = UnreadableCounter()
        guard let enumerator = FileManager.default.enumerator(at: root,
                                                              includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                              errorHandler: { _, _ in errors.count += 1; return true }) else {
            throw CocoaError(.fileReadNoPermission)
        }
        var result = Result()
        var seen = 0
        for case let url as URL in enumerator {
            if isCancelled() { throw CancellationError() }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else {
                errors.count += 1
                continue
            }
            // Shots the culling screen moved aside are neither culled nor imported again.
            if values.isDirectory == true, url.lastPathComponent == CullRejectMover.folderName {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true else { continue }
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
        result.unreadable = errors.count
        result.files.sort { $0.relativePath < $1.relativePath }
        return result
    }

    private final class UnreadableCounter: @unchecked Sendable {
        var count = 0
    }
}

/// Keys of files imported by the old card import (Application Support/CardImport/<camera>.json).
/// Read-only for the importer (it records new imports in ImportLedger).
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
