import Foundation

/// Free-space check used before the culling screen copies keepers.
enum CullSpacePolicy {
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

enum CullFileCopy {
    /// Copies off the main actor; returns where the copy is. A file already there with the very same
    /// bytes is reused. Another file with that name (another card, or the camera's counter restarted)
    /// is never replaced, and never taken for this one because it has the same size (uncompressed RAWs
    /// all have one size): the copy gets a free name (`name-2.ext`, ...).
    @discardableResult
    static func copy(_ source: URL, to destination: URL, expectedSize: Int64) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            let folder = destination.deletingLastPathComponent()
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = destination.lastPathComponent
            let stem = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            var target = destination
            var counter = 2
            while fileManager.fileExists(atPath: target.path) {
                if FolderImportDestination.sameContents(target, source) { return target }
                target = folder.appendingPathComponent(ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)")
                counter += 1
            }
            let partial = folder.appendingPathComponent("." + target.lastPathComponent + ".part")
            try? fileManager.removeItem(at: partial)
            try fileManager.copyItem(at: source, to: partial)
            try fileManager.moveItem(at: partial, to: target)
            return target
        }.value
    }
}
