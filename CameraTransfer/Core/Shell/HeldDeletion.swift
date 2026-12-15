import Foundation

/// Deleting files kept in this app, with Undo: the files first move to a holding folder outside
/// Documents (so they vanish from the app and the Files app at once); Undo moves them back, and they
/// are removed for good when the Undo offer ends. Only files inside Documents are ever touched.
struct HeldDeletion: Sendable {
    let documentsURL: URL
    let holdRoot: URL
    let holdFolder: URL
    /// Original location -> location in the holding folder.
    private(set) var moved: [(original: URL, held: URL)] = []
    private(set) var failures = 0

    static func defaultHoldRoot() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("UndoHold", isDirectory: true)
    }

    /// Moves `files` into a new holding folder. Files outside Documents are left alone (counted as failures).
    static func hold(_ files: [URL], documentsURL: URL, holdRoot: URL = defaultHoldRoot(),
                     fileManager: FileManager = .default) -> HeldDeletion {
        let folder = holdRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var result = HeldDeletion(documentsURL: documentsURL, holdRoot: holdRoot, holdFolder: folder)
        let rootPath = documentsURL.standardizedFileURL.path
        for url in files {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else {
                result.failures += 1
                continue
            }
            let relative = String(path.dropFirst(rootPath.count + 1))
            let target = folder.appendingPathComponent(relative)
            do {
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.moveItem(at: url, to: target)
                result.moved.append((url, target))
            } catch {
                result.failures += 1
            }
        }
        return result
    }

    var heldCount: Int { moved.count }

    /// Undo: puts every held file back where it was. Returns how many came back.
    @discardableResult
    func restore(fileManager: FileManager = .default) -> Int {
        var restored = 0
        for (original, held) in moved {
            do {
                try fileManager.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !fileManager.fileExists(atPath: original.path) {
                    try fileManager.moveItem(at: held, to: original)
                    restored += 1
                }
            } catch {
                continue
            }
        }
        try? fileManager.removeItem(at: holdFolder)
        return restored
    }

    /// The Undo offer ended: removes the held files for good.
    func commit(fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: holdFolder)
    }

    /// At launch: files still held belong to deletions that were confirmed before the app ended.
    static func purgeLeftovers(holdRoot: URL = defaultHoldRoot(), fileManager: FileManager = .default) {
        guard fileManager.fileExists(atPath: holdRoot.path) else { return }
        try? fileManager.removeItem(at: holdRoot)
    }
}
