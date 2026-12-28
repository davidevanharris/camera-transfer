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

    static func read(_ url: URL) -> [Data] {
        JSONLines.read(url)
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
