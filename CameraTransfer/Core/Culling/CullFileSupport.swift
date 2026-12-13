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
    /// Copies off the main actor; reuses an existing copy of the same size.
    static func copy(_ source: URL, to destination: URL, expectedSize: Int64) async throws {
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
