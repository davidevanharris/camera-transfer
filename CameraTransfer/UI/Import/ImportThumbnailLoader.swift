import UIKit
import CryptoKit

/// Thumbnails for the import grid: bounded memory cache (by bytes), bounded disk cache
/// (Caches/ImportThumbnails, pruned to 300 MB), limited concurrency, newest request first.
@MainActor
final class ImportThumbnailLoader {
    private let memory = NSCache<NSString, UIImage>()
    private weak var source: ImportSource?
    private var sourceID = ""
    private var active = 0
    private var maxConcurrent = 4
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let diskDirectory: URL
    nonisolated private static let diskLimit: Int64 = 300 * 1024 * 1024

    var isPaused = false {
        didSet { if !isPaused { pump() } }
    }

    init() {
        memory.totalCostLimit = 64 * 1024 * 1024
        // Emptied on a memory warning and when the app goes to the background (the disk copies stay).
        ImageCacheRegistry.shared.register(memory, name: "Import thumbnails")
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("ImportThumbnails", isDirectory: true)
        let directory = diskDirectory
        let limit = ImportThumbnailLoader.diskLimit
        Task.detached(priority: .background) {
            ImportThumbnailLoader.prune(directory, limit: limit)
        }
    }

    func reset(source: ImportSource) {
        self.source = source
        sourceID = source.id
        // Cameras over PTP dislike many parallel requests.
        maxConcurrent = source.kindLabel == "Folder" ? 4 : 2
        memory.removeAllObjects()
    }

    private func key(_ item: ImportItem, size: Int) -> String {
        Self.key(sourceID: sourceID, itemID: item.id, itemSize: item.size, size: size)
    }

    nonisolated private static func key(sourceID: String, itemID: String, itemSize: Int64, size: Int) -> String {
        let text = "\(sourceID)|\(itemID)|\(itemSize)|\(size)"
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// A thumbnail saved earlier on this device (memory or disk) for a file of `sourceID`. Never asks the
    /// source: nil when none was saved (or the system cleared it).
    func savedImage(sourceID: String, itemID: String, itemSize: Int64, size: Int) async -> UIImage? {
        let key = Self.key(sourceID: sourceID, itemID: itemID, itemSize: itemSize, size: size)
        if sourceID == self.sourceID, let image = memory.object(forKey: key as NSString) { return image }
        let file = diskDirectory.appendingPathComponent(key + ".jpg")
        let saved: UIImage? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: file) else { return nil }
            return UIImage(data: data)?.preparingForDisplay()
        }.value
        return saved
    }

    func cached(_ item: ImportItem, size: Int) -> UIImage? {
        memory.object(forKey: key(item, size: size) as NSString)
    }

    func image(for item: ImportItem, size: Int, useDisk: Bool = true) async -> UIImage? {
        let key = self.key(item, size: size)
        if let image = memory.object(forKey: key as NSString) { return image }
        let file = diskDirectory.appendingPathComponent(key + ".jpg")
        if useDisk {
            let fromDisk: UIImage? = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: file) else { return nil }
                return UIImage(data: data)?.preparingForDisplay()
            }.value
            if let fromDisk {
                store(fromDisk, key: key)
                return fromDisk
            }
        }
        await acquire()
        defer { release() }
        if Task.isCancelled { return nil }
        if let image = memory.object(forKey: key as NSString) { return image }
        guard let source, source.id == sourceID else { return nil }
        guard let cgImage = await source.thumbnail(for: item, maxPixelSize: size) else { return nil }
        let image = UIImage(cgImage: cgImage)
        store(image, key: key)
        if useDisk {
            let directory = diskDirectory
            Task.detached(priority: .background) {
                guard let data = image.jpegData(compressionQuality: 0.75) else { return }
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
        }
        return image
    }

    private func store(_ image: UIImage, key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memory.setObject(image, forKey: key as NSString, cost: cost)
    }

    private func acquire() async {
        if active < maxConcurrent && !isPaused {
            active += 1
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }

    private func release() {
        active -= 1
        pump()
    }

    private func pump() {
        while !isPaused && active < maxConcurrent && !waiters.isEmpty {
            let next = waiters.removeLast()
            active += 1
            next.resume()
        }
    }

    nonisolated static func prune(_ directory: URL, limit: Int64) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentAccessDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        var entries: [(URL, Int64, Date)] = files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, Int64(values.fileSize ?? 0), values.contentAccessDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.1 }
        guard total > limit else { return }
        entries.sort { $0.2 < $1.2 }
        for entry in entries where total > limit {
            try? FileManager.default.removeItem(at: entry.0)
            total -= entry.1
        }
    }
}
