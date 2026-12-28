import Foundation

/// The changes a store made since its whole file (its snapshot) was last written: one JSON line per change,
/// appended, never rewritten. A store that rewrote its whole file for every change wrote that file's size again
/// for each mark or photo (N changes x a file that keeps growing); with this log a change costs about its own
/// size, and the snapshot is written again only once the log has grown to a fair part of it (`shouldFold`) and at
/// the store's clean stops. Reading is the snapshot, then the log's lines in order. A torn last line (the app
/// ended in the middle of a write) does not decode and is skipped.
enum ChangeLog {
    /// Appends the lines (each without its newline) in one write. Not synced to storage: the same durability as
    /// the atomic whole-file writes it replaces (an app that ends keeps what was written; a power cut may not).
    static func append(_ lines: [Data], to url: URL) throws {
        guard !lines.isEmpty else { return }
        var blob = Data()
        for line in lines {
            blob.append(line)
            blob.append(0x0A)
        }
        try JSONLines.append(blob, to: url, sync: false)
    }

    /// The log's lines; nil when the log is there but cannot be read (a phone locked since it started). An
    /// unreadable log is never "no changes": its store then must not write its whole file nor remove the log, and
    /// reads it again later.
    static func read(_ url: URL) -> [Data]? {
        switch readSnapshot(url) {
        case .missing: return []
        case .unreadable: return nil
        case .data(let data): return data.split(separator: 0x0A, omittingEmptySubsequences: true).map { Data($0) }
        }
    }

    /// What a store's whole file holds.
    enum Snapshot: Equatable {
        /// There is no file (a new store, or it was removed).
        case missing
        case data(Data)
        /// The file is there but could not be read: the phone has not been unlocked since it started (its data
        /// protection), or a read error. A store must then never write its whole file from what it has in memory,
        /// which would lose everything only that file holds; it appends to its log and tries the file again later.
        case unreadable
    }

    static func readSnapshot(_ url: URL) -> Snapshot {
        do {
            return .data(try Data(contentsOf: url))
        } catch {
            return FileManager.default.fileExists(atPath: url.path) ? .unreadable : .missing
        }
    }

    static func size(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    /// Whether to write the snapshot again and start the log afresh: once the log is over a quarter of the
    /// snapshot (and over 64 KB), so the snapshot's rewrites cost at most about four times the changes' own size.
    static func shouldFold(logBytes: Int, snapshotBytes: Int) -> Bool {
        logBytes > max(64 * 1024, snapshotBytes / 4)
    }
}
