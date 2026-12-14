import XCTest
@testable import CameraTransfer

/// Wraps the real file system and can corrupt writes or fail reads of chosen files.
final class FlakyBackupFileSystem: BackupFileSystem {
    let base = LocalBackupFileSystem()
    /// Names (last path component of the final file) whose partial copy gets one byte flipped.
    var corruptNames: Set<String> = []
    /// Source names whose read throws.
    var failingReads: Set<String> = []
    var capacity: Int64?
    private(set) var removed: [URL] = []

    func size(of url: URL) -> Int64? { base.size(of: url) }
    func createDirectory(_ url: URL) throws { try base.createDirectory(url) }
    func read(_ url: URL, chunkSize: Int, _ body: (Data) throws -> Bool) throws {
        if failingReads.contains(url.lastPathComponent) {
            throw NSError(domain: "Test", code: 5, userInfo: [NSLocalizedDescriptionKey: "Read error"])
        }
        try base.read(url, chunkSize: chunkSize, body)
    }
    func makeWriter(_ url: URL) throws -> BackupWriter {
        let writer = try base.makeWriter(url)
        let name = url.lastPathComponent
        let corrupt = corruptNames.contains { name == "." + $0 + ".ctpartial" }
        return corrupt ? CorruptingWriter(inner: writer) : writer
    }
    func move(_ source: URL, to destination: URL) throws { try base.move(source, to: destination) }
    func remove(_ url: URL) throws { removed.append(url); try base.remove(url) }
    func writeAtomically(_ data: Data, to url: URL) throws { try base.writeAtomically(data, to: url) }
    func readAll(_ url: URL) throws -> Data { try base.readAll(url) }
    func availableCapacity(at url: URL) -> Int64? { capacity ?? base.availableCapacity(at: url) }
}

final class CorruptingWriter: BackupWriter {
    let inner: BackupWriter
    private var first = true
    init(inner: BackupWriter) { self.inner = inner }
    func write(_ data: Data) throws {
        var copy = data
        if first, !copy.isEmpty {
            copy[copy.startIndex] ^= 0xFF
            first = false
        }
        try inner.write(copy)
    }
    func close() throws { try inner.close() }
}

final class FeatureBackupTests: XCTestCase {
    private var directory: URL!
    private var card: URL!
    private var drive: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("backup-\(UUID().uuidString)", isDirectory: true)
        card = directory.appendingPathComponent("card", isDirectory: true)
        drive = directory.appendingPathComponent("drive", isDirectory: true)
        try FileManager.default.createDirectory(at: card, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    @discardableResult
    private func makeFile(_ relativePath: String, bytes: Int, seed: UInt8 = 1) throws -> BackupItem {
        let url = BackupPaths.url(root: card, relativePath: relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(count: bytes)
        for i in 0..<bytes { data[i] = UInt8(truncatingIfNeeded: i &* 31 &+ Int(seed)) }
        try data.write(to: url)
        // As the app lists card files: name, size, path and modification time.
        let modified = (try FileManager.default.attributesOfItem(atPath: url.path))[.modificationDate] as? Date
        let identity = ContentIdentity(filename: url.lastPathComponent, size: Int64(bytes), captureDate: nil,
                                       path: relativePath, modified: modified)
        return BackupItem(sourceURL: url, relativePath: relativePath, expectedSize: Int64(bytes), identity: identity)
    }

    func testCopiesPreservesStructureVerifiesAndWritesManifest() throws {
        let a = try makeFile("DCIM/100OMSYS/P5010001.JPG", bytes: 3000)
        let b = try makeFile("DCIM/100OMSYS/P5010001.ORF", bytes: 5000, seed: 7)
        let c = try makeFile("DCIM/101OMSYS/P5020001.JPG", bytes: 1)
        let engine = VerifiedBackupEngine(options: { var o = BackupOptions(); o.chunkSize = 1024; return o }())
        var progressCalls = 0
        let report = try engine.run(items: [a, b, c], to: drive, isCancelled: { false }, progress: { _ in progressCalls += 1 })

        XCTAssertTrue(report.isComplete, report.summaryLine)
        XCTAssertEqual(report.copiedCount, 3)
        XCTAssertGreaterThan(progressCalls, 3)
        for item in [a, b, c] {
            let copy = BackupPaths.url(root: drive, relativePath: item.relativePath)
            XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: item.sourceURL))
        }
        let manifest = try XCTUnwrap(BackupManifest.load(root: drive, fileSystem: LocalBackupFileSystem()))
        XCTAssertEqual(manifest.entries.map(\.relativePath),
                       ["DCIM/100OMSYS/P5010001.JPG", "DCIM/100OMSYS/P5010001.ORF", "DCIM/101OMSYS/P5020001.JPG"])
        let expected = try XCTUnwrap(FileChecksum.sha256(of: a.sourceURL, fileSystem: LocalBackupFileSystem()))
        XCTAssertEqual(manifest.entry(forPath: a.relativePath)?.sha256, expected.hex)
        XCTAssertEqual(expected.hex.count, 64)
        // No partial files left behind.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: drive.appendingPathComponent("DCIM/100OMSYS").path)
        XCTAssertFalse(leftovers.contains { $0.hasSuffix(".ctpartial") })
    }

    func testKnownSHA256() throws {
        let url = card.appendingPathComponent("abc.txt")
        try Data("abc".utf8).write(to: url)
        let hash = try XCTUnwrap(FileChecksum.sha256(of: url, fileSystem: LocalBackupFileSystem(), chunkSize: 1))
        XCTAssertEqual(hash.hex, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(hash.size, 3)
    }

    func testCorruptedCopyIsReportedAndRemoved() throws {
        let good = try makeFile("DCIM/A.JPG", bytes: 2000)
        let bad = try makeFile("DCIM/B.JPG", bytes: 2000, seed: 9)
        let fs = FlakyBackupFileSystem()
        fs.corruptNames = ["B.JPG"]
        let report = try VerifiedBackupEngine(fileSystem: fs).run(items: [good, bad], to: drive, isCancelled: { false })
        XCTAssertEqual(report.results[0].outcome, .copiedAndVerified)
        guard case .failed(let reason) = report.results[1].outcome else { return XCTFail("expected failure") }
        XCTAssertTrue(reason.contains("checksum"))
        XCTAssertFalse(report.isComplete)
        XCTAssertNil(fs.size(of: BackupPaths.url(root: drive, relativePath: "DCIM/B.JPG")), "a bad copy is never put in place")
        XCTAssertNil(fs.size(of: BackupPaths.partial(for: BackupPaths.url(root: drive, relativePath: "DCIM/B.JPG"))))
        let manifest = try XCTUnwrap(BackupManifest.load(root: drive, fileSystem: fs))
        XCTAssertEqual(manifest.entries.map(\.relativePath), ["DCIM/A.JPG"])
    }

    func testSourceSizeMismatchFails() throws {
        var item = try makeFile("DCIM/A.JPG", bytes: 100)
        item.expectedSize = 200
        let report = try VerifiedBackupEngine().run(items: [item], to: drive, isCancelled: { false })
        guard case .failed = report.results[0].outcome else { return XCTFail("expected failure") }
    }

    func testReadErrorIsPerFile() throws {
        let a = try makeFile("DCIM/A.JPG", bytes: 100)
        let b = try makeFile("DCIM/B.JPG", bytes: 100)
        let fs = FlakyBackupFileSystem()
        fs.failingReads = ["A.JPG"]
        let report = try VerifiedBackupEngine(fileSystem: fs).run(items: [a, b], to: drive, isCancelled: { false })
        guard case .failed = report.results[0].outcome else { return XCTFail("expected failure") }
        XCTAssertEqual(report.results[1].outcome, .copiedAndVerified)
    }

    func testResumeSkipsVerifiedFilesAndRedoesPartials() throws {
        let a = try makeFile("DCIM/A.JPG", bytes: 1500)
        let b = try makeFile("DCIM/B.JPG", bytes: 1500, seed: 3)
        let engine = VerifiedBackupEngine()
        _ = try engine.run(items: [a], to: drive, isCancelled: { false })
        // An interrupted copy of B left a partial file.
        let partial = BackupPaths.partial(for: BackupPaths.url(root: drive, relativePath: "DCIM/B.JPG"))
        try Data("junk".utf8).write(to: partial)

        let report = try engine.run(items: [a, b], to: drive, isCancelled: { false })
        XCTAssertEqual(report.results.map(\.outcome), [.alreadyVerifiedInManifest, .copiedAndVerified])
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))

        var strict = BackupOptions()
        strict.trustManifestOnResume = false
        let rehashed = try VerifiedBackupEngine(options: strict).run(items: [a, b], to: drive, isCancelled: { false })
        XCTAssertEqual(rehashed.results.map(\.outcome), [.alreadyPresentVerified, .alreadyPresentVerified])
        XCTAssertTrue(rehashed.isComplete)
    }

    func testExistingIdenticalFileWithoutManifestIsVerifiedNotCopied() throws {
        let a = try makeFile("DCIM/A.JPG", bytes: 800)
        let target = BackupPaths.url(root: drive, relativePath: "DCIM/A.JPG")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: a.sourceURL, to: target)
        let report = try VerifiedBackupEngine().run(items: [a], to: drive, isCancelled: { false })
        XCTAssertEqual(report.results[0].outcome, .alreadyPresentVerified)
    }

    func testDifferentExistingFileIsNeverOverwrittenByDefault() throws {
        let a = try makeFile("DCIM/A.JPG", bytes: 800)
        let target = BackupPaths.url(root: drive, relativePath: "DCIM/A.JPG")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let other = Data(repeating: 0x55, count: 10)
        try other.write(to: target)
        let fs = FlakyBackupFileSystem()

        let report = try VerifiedBackupEngine(fileSystem: fs).run(items: [a], to: drive, isCancelled: { false })
        XCTAssertEqual(report.results[0].outcome, .conflict(existingSize: 10))
        XCTAssertEqual(try Data(contentsOf: target), other)
        XCTAssertFalse(fs.removed.contains(target))

        var keepBoth = BackupOptions()
        keepBoth.existingFilePolicy = .keepBoth
        let second = try VerifiedBackupEngine(options: keepBoth).run(items: [a], to: drive, isCancelled: { false })
        XCTAssertEqual(second.results[0].outcome, .copiedAndVerified)
        XCTAssertEqual(second.results[0].destinationRelativePath, "DCIM/A (2).JPG")
        XCTAssertEqual(try Data(contentsOf: target), other)
        // Running keep-both again finds the earlier copy instead of making "A (3).JPG".
        var keepBothStrict = keepBoth
        keepBothStrict.trustManifestOnResume = false
        let third = try VerifiedBackupEngine(options: keepBothStrict).run(items: [a], to: drive, isCancelled: { false })
        XCTAssertEqual(third.results[0].outcome, .alreadyPresentVerified)
        XCTAssertEqual(third.results[0].destinationRelativePath, "DCIM/A (2).JPG")

        var replace = BackupOptions()
        replace.existingFilePolicy = .replace
        replace.trustManifestOnResume = false
        let fourth = try VerifiedBackupEngine(options: replace).run(items: [a], to: drive, isCancelled: { false })
        XCTAssertEqual(fourth.results[0].outcome, .copiedAndVerified)
        XCTAssertEqual(try Data(contentsOf: target), try Data(contentsOf: a.sourceURL))
    }

    func testCancellationStopsAndMarksTheRest() throws {
        let items = try (0..<4).map { try makeFile("DCIM/F\($0).JPG", bytes: 4096, seed: UInt8($0)) }
        var options = BackupOptions()
        options.chunkSize = 1024
        var chunks = 0
        let report = try VerifiedBackupEngine(options: options).run(items: items, to: drive, isCancelled: {
            chunks += 1
            return chunks > 6
        })
        XCTAssertTrue(report.cancelled)
        XCTAssertFalse(report.isComplete)
        XCTAssertEqual(report.results.count, 4)
        XCTAssertEqual(report.results.last?.outcome, .notDone)
        XCTAssertTrue(report.results.contains { $0.outcome == .notDone })
        // Whatever was verified is in the manifest; nothing partial is left.
        let manifest = BackupManifest.load(root: drive, fileSystem: LocalBackupFileSystem())
        XCTAssertEqual(manifest?.entries.count ?? 0, report.verifiedCount)
        let files = try FileManager.default.contentsOfDirectory(atPath: drive.appendingPathComponent("DCIM").path)
        XCTAssertFalse(files.contains { $0.hasSuffix(".ctpartial") })
    }

    func testNotEnoughSpaceRefusesBeforeCopying() throws {
        let a = try makeFile("DCIM/A.JPG", bytes: 1000)
        let fs = FlakyBackupFileSystem()
        fs.capacity = 10
        XCTAssertThrowsError(try VerifiedBackupEngine(fileSystem: fs).run(items: [a], to: drive, isCancelled: { false })) { error in
            XCTAssertEqual(error as? BackupError, .notEnoughSpace(needed: 1000, available: 10))
        }
    }

    func testInvalidPathsAreRefused() throws {
        let a = try makeFile("DCIM/A.JPG", bytes: 10)
        var escaping = a
        escaping.relativePath = "../outside/A.JPG"
        XCTAssertThrowsError(try VerifiedBackupEngine().run(items: [escaping], to: drive, isCancelled: { false }))
        var manifestName = a
        manifestName.relativePath = BackupManifest.fileName
        XCTAssertThrowsError(try VerifiedBackupEngine().run(items: [manifestName], to: drive, isCancelled: { false }))
    }

    func testPathCleaning() {
        XCTAssertEqual(BackupPaths.clean("/DCIM//100OMSYS/./P1.JPG"), "DCIM/100OMSYS/P1.JPG")
        XCTAssertNil(BackupPaths.clean("DCIM/../x"))
        XCTAssertNil(BackupPaths.clean(""))
        XCTAssertEqual(BackupPaths.clean("a:b/c?.jpg"), "a_b/c_.jpg")
        XCTAssertEqual(BackupPaths.numbered("DCIM/A.JPG", 2), "DCIM/A (2).JPG")
        XCTAssertEqual(BackupPaths.numbered("README", 3), "README (3)")
    }

    func testItemsFromImporterItems() {
        let item = ImportItem(id: "1", filename: "P1.JPG", relativePath: "DCIM/100OMSYS/P1.JPG", kind: .photo, size: 42)
        let items = BackupItem.items(from: [item], sourceRoot: URL(fileURLWithPath: "/Volumes/CARD"), under: "Card A")
        XCTAssertEqual(items[0].relativePath, "Card A/DCIM/100OMSYS/P1.JPG")
        XCTAssertEqual(items[0].sourceURL.path, "/Volumes/CARD/DCIM/100OMSYS/P1.JPG")
        XCTAssertEqual(items[0].expectedSize, 42)
        XCTAssertEqual(items[0].identity, item.identity)
    }

    func testFileNameCleaner() {
        XCTAssertEqual(FileNameCleaner.clean("  ..hidden  name. ", fallback: "x"), "hidden name")
        XCTAssertEqual(FileNameCleaner.clean("a/b\\c:d*e?f\"g<h>i|j", fallback: "x"), "a_b_c_d_e_f_g_h_i_j")
        XCTAssertEqual(FileNameCleaner.clean("CON.jpg", fallback: "x"), "_CON.jpg")
        XCTAssertEqual(FileNameCleaner.clean("...", fallback: "x"), "x")
        let long = String(repeating: "é", count: 300) + ".jpg"
        let cleaned = FileNameCleaner.clean(long, fallback: "x")
        XCTAssertLessThanOrEqual(cleaned.utf8.count, FileNameCleaner.maxUTF8Bytes)
        XCTAssertTrue(cleaned.hasSuffix(".jpg"))
    }
}
