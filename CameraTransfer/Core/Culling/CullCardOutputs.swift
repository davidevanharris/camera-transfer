import Foundation

// Output for culling on a card or folder: moving rejects into a `_Rejected` folder (an explicit,
// confirmed action; nothing is deleted, and it can be moved back). Planning is pure; only `perform`
// touches files.

/// Moves rejected shots (every file, plus an existing `<name>.xmp` sidecar) to `<card>/_Rejected/<same path>`, and back.
enum CullRejectMover {
    static let folderName = "_Rejected"

    struct Move: Equatable, Sendable {
        let from: URL
        let to: URL
    }

    /// `<folder>/<primary file name without extension>.xmp` (the sidecar name Lightroom uses); nil for Photos assets.
    static func sidecarURL(for item: CullItem) -> URL? {
        guard let primary = item.primaryFile else { return nil }
        let base = (primary.filename as NSString).deletingPathExtension
        return primary.url.deletingLastPathComponent().appendingPathComponent(base + ".xmp")
    }

    /// "DCIM/100OMSYS/P1.JPG" -> "_Rejected/DCIM/100OMSYS/P1.JPG".
    static func destination(relativePath: String) -> String {
        folderName + "/" + relativePath
    }

    /// Whether a path below the card root is inside `_Rejected`.
    static func isInsideRejected(relativePath: String) -> Bool {
        relativePath.split(separator: "/").first.map(String.init) == folderName
    }

    /// Moves for the files of `items` (and the sidecar when `sidecarExists`). Files outside `root` are left out.
    static func plan(items: [CullItem], root: URL, sidecarExists: (URL) -> Bool) -> [Move] {
        var moves: [Move] = []
        for item in items {
            for file in item.files where !isInsideRejected(relativePath: file.relativePath) {
                guard let target = target(for: file.relativePath, root: root) else { continue }
                moves.append(Move(from: file.url, to: target))
            }
            if let sidecar = sidecarURL(for: item), sidecarExists(sidecar),
               let primary = item.primaryFile {
                let folder = (primary.relativePath as NSString).deletingLastPathComponent
                let relative = folder.isEmpty ? sidecar.lastPathComponent : folder + "/" + sidecar.lastPathComponent
                if let target = target(for: relative, root: root) {
                    moves.append(Move(from: sidecar, to: target))
                }
            }
        }
        return moves
    }

    /// Moves that put every file below `_Rejected` back where it was. `relativePaths` are below `_Rejected`.
    static func restorePlan(relativePaths: [String], root: URL) -> [Move] {
        relativePaths.compactMap { relative in
            let clean = relative.split(separator: "/").map(String.init)
            guard !clean.isEmpty, !clean.contains(".."), !clean.contains(".") else { return nil }
            let from = clean.reduce(root.appendingPathComponent(folderName, isDirectory: true)) { $0.appendingPathComponent($1) }
            let to = clean.reduce(root) { $0.appendingPathComponent($1) }
            return Move(from: from, to: to)
        }
    }

    private static func target(for relativePath: String, root: URL) -> URL? {
        let components = destination(relativePath: relativePath).split(separator: "/").map(String.init)
        guard !components.contains(".."), !components.contains(".") else { return nil }
        return components.reduce(root) { $0.appendingPathComponent($1) }
    }

    struct Outcome: Equatable, Sendable {
        var moved = 0
        var failures: [String] = []
        /// Shots all of whose files were moved.
        var movedIDs: [CullContentID] = []
    }

    /// Performs moves inside `root` only, never replacing an existing file.
    static func perform(_ moves: [Move], root: URL, fileManager: FileManager = .default) -> Outcome {
        var outcome = Outcome()
        let rootPath = root.standardizedFileURL.path
        for move in moves {
            let fromPath = move.from.standardizedFileURL.path
            let toPath = move.to.standardizedFileURL.path
            guard fromPath.hasPrefix(rootPath + "/"), toPath.hasPrefix(rootPath + "/") else {
                outcome.failures.append("\(move.from.lastPathComponent): outside the chosen folder, not moved")
                continue
            }
            if fileManager.fileExists(atPath: toPath) {
                outcome.failures.append("\(move.from.lastPathComponent): a file with that name is already there, not moved")
                continue
            }
            do {
                try fileManager.createDirectory(at: move.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.moveItem(at: move.from, to: move.to)
                outcome.moved += 1
            } catch {
                outcome.failures.append("\(move.from.lastPathComponent): \(CullFileErrors.describe(error))")
            }
        }
        return outcome
    }

    /// Relative paths of every file below `<root>/_Rejected`.
    static func rejectedFiles(root: URL, fileManager: FileManager = .default) -> [String] {
        let folder = root.appendingPathComponent(folderName, isDirectory: true)
        guard let enumerator = fileManager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        let base = folder.standardizedFileURL.pathComponents
        var result: [String] = []
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let components = url.standardizedFileURL.pathComponents
            guard components.starts(with: base) else { continue }
            result.append(components.dropFirst(base.count).joined(separator: "/"))
        }
        return result.sorted()
    }
}
