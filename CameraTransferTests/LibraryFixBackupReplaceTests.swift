import XCTest
@testable import CameraTransfer

/// Audit 14: replacing a different file on the backup drive never leaves the drive with no copy when
/// the final rename fails.
final class LibraryFixBackupReplaceTests: XCTestCase {
    /// The real file system, except that moving a partial copy into place fails.
    private final class FailingRename: BackupFileSystem {
        let base = LocalBackupFileSystem()
        func size(of url: URL) -> Int64? { base.size(of: url) }
        func createDirectory(_ url: URL) throws { try base.createDirectory(url) }
        func read(_ url: URL, chunkSize: Int, _ body: (Data) throws -> Bool) throws { try base.read(url, chunkSize: chunkSize, body) }
        func makeWriter(_ url: URL) throws -> BackupWriter { try base.makeWriter(url) }
        func move(_ source: URL, to destination: URL) throws {
            if source.lastPathComponent.hasSuffix(".ctpartial") {
                throw NSError(domain: "Test", code: 7, userInfo: [NSLocalizedDescriptionKey: "Rename failed"])
            }
            try base.move(source, to: destination)
        }
        func remove(_ url: URL) throws { try base.remove(url) }
        func writeAtomically(_ data: Data, to url: URL) throws { try base.writeAtomically(data, to: url) }
        func readAll(_ url: URL) throws -> Data { try base.readAll(url) }
        func availableCapacity(at url: URL) -> Int64? { base.availableCapacity(at: url) }
    }

    func testFailedRenameKeepsTheOldFile() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("replace-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let card = root.appendingPathComponent("card", isDirectory: true)
        let drive = root.appendingPathComponent("drive", isDirectory: true)
        let source = BackupPaths.url(root: card, relativePath: "DCIM/A.JPG")
        try fm.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x11, count: 64).write(to: source)
        let item = BackupItem(sourceURL: source, relativePath: "DCIM/A.JPG", expectedSize: 64,
                              identity: ContentIdentity(filename: "A.JPG", size: 64, captureDate: nil, path: "DCIM/A.JPG", modified: nil))
        let target = BackupPaths.url(root: drive, relativePath: "DCIM/A.JPG")
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = Data(repeating: 0x55, count: 10)
        try old.write(to: target)

        var options = BackupOptions()
        options.existingFilePolicy = .replace
        options.trustManifestOnResume = false
        let report = try VerifiedBackupEngine(fileSystem: FailingRename(), options: options).run(items: [item], to: drive, isCancelled: { false })
        guard case .failed = report.results[0].outcome else { return XCTFail("expected a failure, got \(report.results[0].outcome)") }
        XCTAssertEqual(try Data(contentsOf: target), old, "the drive still has the old file")
        let leftovers = try fm.contentsOfDirectory(atPath: target.deletingLastPathComponent().path).filter { $0.contains("replaced-") }
        XCTAssertTrue(leftovers.isEmpty, "\(leftovers)")
    }
}
