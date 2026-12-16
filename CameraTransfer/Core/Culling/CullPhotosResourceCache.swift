import Foundation

/// What culling needs from a Photos asset's resources, per local identifier: the original file name, whether
/// the asset holds a RAW next to its JPEG, and that RAW's name. `PHAssetResource.assetResources(for:)` can
/// take minutes on a large library, and the answer for an asset does not change, so it is asked once per
/// asset and kept: opening a Photos scope again reads this file instead. Append-only JSON lines in
/// Application Support/Culling/photos-resources.jsonl, versioned (other versions are ignored).
final class CullPhotosResourceCache: @unchecked Sendable {
    static let shared = CullPhotosResourceCache()
    static let currentVersion = 1

    struct Entry: Codable, Hashable, Sendable {
        var filename: String
        var hasAlternateRAW: Bool
        var alternateFilename: String?
    }

    private struct Record: Codable {
        var v: Int
        var k: String
        var e: Entry
    }

    let fileURL: URL
    private let lock = NSLock()
    private var entries: [String: Entry]?
    private var pending: [Data] = []
    private var needsLeadingNewline = false

    init(directory: URL? = nil) {
        fileURL = (directory ?? CullStorage.directory).appendingPathComponent("photos-resources.jsonl")
    }

    func entry(for identifier: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        loadLocked()
        return entries?[identifier]
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        loadLocked()
        return entries?.count ?? 0
    }

    func store(_ entry: Entry, for identifier: String) {
        lock.lock()
        defer { lock.unlock() }
        loadLocked()
        guard entries?[identifier] != entry else { return }
        entries?[identifier] = entry
        if let line = try? JSONEncoder().encode(Record(v: Self.currentVersion, k: identifier, e: entry)) {
            pending.append(line)
        }
    }

    /// Appends what was learned since the last flush. Kept for the next flush when the write fails.
    func flush() {
        lock.lock()
        defer { lock.unlock() }
        guard !pending.isEmpty else { return }
        var blob = Data()
        if needsLeadingNewline { blob.append(0x0A) }
        for line in pending {
            blob.append(line)
            blob.append(0x0A)
        }
        do {
            try CullAnalysisCache.appendToFile(fileURL, blob)
            pending = []
            needsLeadingNewline = false
        } catch {
            needsLeadingNewline = true
        }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries = [:]
        pending = []
        needsLeadingNewline = false
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadLocked() {
        guard entries == nil else { return }
        var loaded: [String: Entry] = [:]
        if let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            for slice in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
                guard let record = try? decoder.decode(Record.self, from: Data(slice)), record.v == Self.currentVersion else { continue }
                loaded[record.k] = record.e
            }
            if let last = data.last, last != 0x0A { needsLeadingNewline = true }
        }
        entries = loaded
    }
}
