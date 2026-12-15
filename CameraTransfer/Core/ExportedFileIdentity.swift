import Foundation

/// What a file in the app's storage was when it was handed to Photos: size, modification date and
/// SHA-256 of its contents, read fresh from the disk. Used before the app removes its own copy of
/// something it added to Photos (Sony auto mode), so that a different file that has since taken the
/// same path (a new upload with the same name, a restore) is never the one removed.
struct ExportedFileIdentity: Equatable, Sendable {
    let size: Int64
    let modified: Date
    let sha256: String

    /// Reads the identity of the regular file at `url`, or nil when it cannot be read completely.
    static func read(_ url: URL) -> ExportedFileIdentity? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let values = try? fresh.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              let modified = values.contentModificationDate,
              let hash = try? ImportChecksum.sha256(of: fresh) else { return nil }
        return ExportedFileIdentity(size: Int64(size), modified: modified, sha256: hash)
    }
}

/// The decision before Sony auto mode removes the app's copy of a JPEG it added to Photos.
enum AutoAddDeletion: Equatable {
    case delete
    /// Keep the app's copy; the text says why (shown in the receiver's activity log).
    case keep(String)

    /// `recorded` is the identity read right before the file was handed to Photos, `current` the
    /// identity read right before deleting. Deletes only when Photos' read-back confirmed the add
    /// (not "sent" with add-only access) and the file is still byte-for-byte the one that was added.
    static func decide(name: String, recorded: ExportedFileIdentity?, current: ExportedFileIdentity?,
                       photosConfirmed: Bool) -> AutoAddDeletion {
        guard photosConfirmed else {
            return .keep("\(name) kept in the app folder: Photos did not confirm it by reading it back.")
        }
        guard let recorded else {
            return .keep("\(name) kept in the app folder: it could not be read before adding it to Photos, so it cannot be matched.")
        }
        guard let current else {
            return .keep("\(name) kept in the app folder: it could not be read again to check it is the copy that went to Photos.")
        }
        guard current.size == recorded.size,
              abs(current.modified.timeIntervalSince(recorded.modified)) < 0.001,
              current.sha256 == recorded.sha256 else {
            return .keep("\(name) kept in the app folder: the file changed after it was added to Photos, so it may not be the copy Photos has.")
        }
        return .delete
    }
}
