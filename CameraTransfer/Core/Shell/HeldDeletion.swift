import Foundation

/// Deleting files kept in this app, with Undo: the files first move to a holding folder outside
/// Documents (so they vanish from the app and the Files app at once); Undo moves them back, and they
/// are removed for good when the Undo offer ends. Only files inside Documents are ever touched.
/// Undo never replaces a file and never removes a held file it could not put back (audit M1).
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
        // Which run made this hold: a launch purges only holds of earlier runs.
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? currentRunID.write(to: folder.appendingPathComponent(runMarker), atomically: true, encoding: .utf8)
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
        if result.moved.isEmpty { try? fileManager.removeItem(at: folder) }
        return result
    }

    var heldCount: Int { moved.count }

    /// Folder in Documents (shown in Files) for held files that could not go back to their own folder.
    static let recoveredFolderName = "Recovered deletions"
    /// Marks a hold folder whose files the user asked to bring back but that could not all be put back:
    /// such a folder is never removed, only recovered into Documents (`purgeLeftovers`).
    static let undoRequestedMarker = ".undo-requested"
    /// Names the app run that made a hold folder, so a launch only purges holds from earlier runs.
    static let runMarker = ".hold-run"
    /// This process's run, written into every hold folder it makes.
    static let currentRunID = UUID().uuidString

    /// What Undo brought back.
    struct RestoreResult: Equatable, Sendable {
        /// Back at their original path.
        var restoredInPlace = 0
        /// Back, but under a free name (another file had taken the original path) or in "Recovered
        /// deletions": original path -> where the file is now.
        var restoredElsewhere: [Relocation] = []
        /// Could not be moved out of the holding folder; kept there, never removed.
        var stillHeld = 0

        struct Relocation: Equatable, Sendable {
            let original: URL
            let now: URL
        }

        var restored: Int { restoredInPlace + restoredElsewhere.count }
        var isComplete: Bool { stillHeld == 0 }

        /// The confirmation after Undo; says "Undone" only when every file is back.
        var message: String {
            let total = restored + stillHeld
            var parts: [String] = []
            if stillHeld == 0 && restoredElsewhere.isEmpty {
                return total == 1 ? "Undone. The item is back." : "Undone. All \(total) items are back."
            }
            if restored > 0 {
                parts.append(restored == 1 ? "1 item is back." : "\(restored) items are back.")
            }
            if !restoredElsewhere.isEmpty {
                let names = restoredElsewhere.prefix(3).map { "\($0.original.lastPathComponent) is now \($0.now.lastPathComponent)" }
                let more = restoredElsewhere.count > 3 ? " and \(restoredElsewhere.count - 3) more" : ""
                parts.append(restoredElsewhere.count == 1
                             ? "1 came back under a new name because another file now has its name: \(names.joined(separator: "; "))."
                             : "\(restoredElsewhere.count) came back under new names because other files now have their names: \(names.joined(separator: "; "))\(more).")
            }
            if stillHeld > 0 {
                parts.append(stillHeld == 1
                             ? "1 could not be put back yet. It is kept, not deleted, and moves to \"\(HeldDeletion.recoveredFolderName)\" in Files the next time the app opens."
                             : "\(stillHeld) could not be put back yet. They are kept, not deleted, and move to \"\(HeldDeletion.recoveredFolderName)\" in Files the next time the app opens.")
            }
            return parts.joined(separator: " ")
        }
    }

    /// Undo: puts every held file back. A file whose original path is now taken (for example by a new
    /// upload with the same name) comes back under a free name next to it, or in "Recovered deletions"
    /// when its folder cannot be used; nothing at the original path is replaced. A held file is never
    /// removed here: the holding folder goes only once it is empty, otherwise it is marked so that no
    /// later purge removes it.
    @discardableResult
    func restore(fileManager: FileManager = .default) -> RestoreResult {
        var result = RestoreResult()
        for (original, held) in moved {
            guard fileManager.fileExists(atPath: held.path) else { continue }
            if let now = HeldDeletion.putBack(held, original: original, documentsURL: documentsURL, fileManager: fileManager) {
                if now.standardizedFileURL.path == original.standardizedFileURL.path {
                    result.restoredInPlace += 1
                } else {
                    result.restoredElsewhere.append(.init(original: original, now: now))
                }
            } else {
                result.stillHeld += 1
            }
        }
        HeldDeletion.removeIfEmpty(holdFolder, fileManager: fileManager)
        if fileManager.fileExists(atPath: holdFolder.path) {
            _ = fileManager.createFile(atPath: holdFolder.appendingPathComponent(HeldDeletion.undoRequestedMarker).path, contents: Data())
        }
        return result
    }

    /// Moves `held` back to `original`, or to a free name in its folder, or to a free name in
    /// Documents/Recovered deletions. Never replaces an existing file (`moveItem` refuses one too).
    /// Returns where it went, or nil when it stays held.
    static func putBack(_ held: URL, original: URL, documentsURL: URL, fileManager: FileManager) -> URL? {
        let name = original.lastPathComponent
        let folder = original.deletingLastPathComponent()
        let recovered = documentsURL.appendingPathComponent(recoveredFolderName, isDirectory: true)
        var candidates: [() -> URL] = [
            { original },
            { ImportStagingJanitor.uniqueURL(for: name, in: folder) },
            { ImportStagingJanitor.uniqueURL(for: name, in: recovered) }
        ]
        while !candidates.isEmpty {
            let target = candidates.removeFirst()()
            if fileManager.fileExists(atPath: target.path) { continue }
            do {
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.moveItem(at: held, to: target)
                return target
            } catch {
                continue
            }
        }
        return nil
    }

    /// The Undo offer ended: removes the held files for good.
    func commit(fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: holdFolder)
    }

    /// What a launch-time purge did.
    struct PurgeReport: Equatable, Sendable {
        var removedHolds = 0
        var removedFiles = 0
        var keptFromThisRun = 0
        var recoveredFiles = 0
        var stillKeptFiles = 0

        var logLine: String {
            "Deleted from this app (Undo offer ended in an earlier run): removed \(removedFiles) held file(s) "
                + "from \(removedHolds) deletion(s); kept \(keptFromThisRun) deletion(s) of this run; moved \(recoveredFiles) "
                + "file(s) whose Undo could not finish to \"\(HeldDeletion.recoveredFolderName)\"; \(stillKeptFiles) file(s) still kept aside."
        }
    }

    /// At launch: removes only holds made by an earlier run (their Undo offer ended with that run, or
    /// was committed but not yet cleaned up). Holds of this run are left alone. A hold whose Undo was
    /// asked for but could not finish is never removed: its files are moved to "Recovered deletions".
    /// The counts are written to `log`. `madeBefore`: when the purge runs beside the app (off the main
    /// thread at launch), a folder created at or after this moment belongs to this run even if its run
    /// marker is not written yet, and is left alone.
    @discardableResult
    static func purgeLeftovers(holdRoot: URL = defaultHoldRoot(),
                               documentsURL: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
                               runID: String = currentRunID,
                               madeBefore: Date? = nil,
                               fileManager: FileManager = .default,
                               log: (String) -> Void = { ImportLog.shared.append($0) }) -> PurgeReport {
        var report = PurgeReport()
        guard fileManager.fileExists(atPath: holdRoot.path) else { return report }
        let folders = (try? fileManager.contentsOfDirectory(at: holdRoot, includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey])) ?? []
        for folder in folders {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            if let madeBefore, let created = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
               created >= madeBefore {
                report.keptFromThisRun += 1
                continue
            }
            let files = heldFiles(in: folder)
            if fileManager.fileExists(atPath: folder.appendingPathComponent(undoRequestedMarker).path) {
                for file in files {
                    let base = folder.resolvingSymlinksInPath().path
                    let full = file.resolvingSymlinksInPath().path
                    let relative = full.hasPrefix(base + "/") ? String(full.dropFirst(base.count + 1)) : file.lastPathComponent
                    let original = documentsURL.appendingPathComponent(recoveredFolderName, isDirectory: true)
                        .appendingPathComponent(relative)
                    if putBack(file, original: original, documentsURL: documentsURL, fileManager: fileManager) != nil {
                        report.recoveredFiles += 1
                    } else {
                        report.stillKeptFiles += 1
                    }
                }
                removeIfEmpty(folder, fileManager: fileManager)
                continue
            }
            let madeBy = (try? String(contentsOf: folder.appendingPathComponent(runMarker), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if madeBy == runID {
                report.keptFromThisRun += 1
                continue
            }
            do {
                try fileManager.removeItem(at: folder)
                report.removedHolds += 1
                report.removedFiles += files.count
            } catch {
                report.stillKeptFiles += files.count
            }
        }
        log(report.logLine)
        return report
    }

    /// Regular files in a hold folder, without the markers.
    static func heldFiles(in folder: URL) -> [URL] {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        var result: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            if name == undoRequestedMarker || name == runMarker { continue }
            result.append(url)
        }
        return result
    }

    /// Removes `folder` only when no held file is left in it.
    static func removeIfEmpty(_ folder: URL, fileManager: FileManager) {
        guard fileManager.fileExists(atPath: folder.path), heldFiles(in: folder).isEmpty else { return }
        try? fileManager.removeItem(at: folder)
    }
}
