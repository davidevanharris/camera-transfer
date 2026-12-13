import XCTest
@testable import CameraTransfer

final class FeatureSafeToFormatTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)

    private func file(_ name: String, size: Int64, offset: TimeInterval = 0) -> CardFileEntry {
        CardFileEntry(id: "DCIM/100TEST/" + name, relativePath: "DCIM/100TEST/" + name, filename: name, size: size,
                      captureDate: t0.addingTimeInterval(offset))
    }

    private func ledgerEntry(_ file: CardFileEntry, asset: String?, destination: ImportDestinationKind = .photos) -> ImportLedger.Entry {
        ImportLedger.Entry(identity: file.identity, importedAt: t0, destination: destination, assetIdentifier: asset)
    }

    func testSafeOnlyWhenEveryFileHasAVerifiedCopy() {
        let a = file("A.JPG", size: 100)
        let b = file("B.JPG", size: 200, offset: 10)
        let photos = PhotosLedgerCopyProvider(entries: [ledgerEntry(a, asset: "asset-1"), ledgerEntry(b, asset: "asset-2")],
                                              existingAssetIDs: ["asset-1", "asset-2"])
        let report = SafeToFormatChecker(providers: [photos]).report(for: [a, b], now: t0)
        XCTAssertEqual(report.verdict, .safe)
        XCTAssertTrue(report.isSafeToFormat)
        XCTAssertEqual(report.count(in: .photosLibrary), 2)
        XCTAssertEqual(report.unverified, [])
        XCTAssertEqual(report.title, "Safe to format")
    }

    func testDeletedAssetOrUnreadableLibraryIsNotSafe() {
        let a = file("A.JPG", size: 100)
        let deleted = PhotosLedgerCopyProvider(entries: [ledgerEntry(a, asset: "asset-1")], existingAssetIDs: [])
        let report = SafeToFormatChecker(providers: [deleted]).report(for: [a])
        XCTAssertEqual(report.verdict, .notSafe)
        XCTAssertEqual(report.unverified.first?.best?.strength, .recordedButMissing)

        let unreadable = PhotosLedgerCopyProvider(entries: [ledgerEntry(a, asset: "asset-1")], existingAssetIDs: nil)
        XCTAssertEqual(SafeToFormatChecker(providers: [unreadable]).report(for: [a]).verdict, .notSafe)
    }

    func testShareDestinationDoesNotCount() {
        let a = file("A.JPG", size: 100)
        let shared = PhotosLedgerCopyProvider(entries: [ledgerEntry(a, asset: nil, destination: .share)], existingAssetIDs: [])
        let report = SafeToFormatChecker(providers: [shared]).report(for: [a])
        XCTAssertEqual(report.verdict, .notSafe)
        XCTAssertEqual(report.files[0].evidence, [])
    }

    func testMetadataMatchAloneIsNotVerified() {
        let a = file("A.JPG", size: 100)
        let record = LibraryAssetRecord(id: "asset-9", filenames: ["A.JPG"], created: Int64(t0.timeIntervalSince1970), width: 0, height: 0)
        let report = SafeToFormatChecker(providers: [PhotosIndexCopyProvider(records: [record])]).report(for: [a])
        XCTAssertEqual(report.files[0].best?.strength, .metadataMatch)
        XCTAssertEqual(report.verdict, .notSafe)
        // A policy that accepts metadata matches would say safe; the default does not.
        var loose = SafeToFormatPolicy()
        loose.accepted.insert(.metadataMatch)
        XCTAssertEqual(SafeToFormatChecker(providers: [PhotosIndexCopyProvider(records: [record])], policy: loose).report(for: [a]).verdict, .safe)
    }

    func testBackupManifestNeedsMatchingHashAndPresentFile() {
        let a = file("A.JPG", size: 100)
        let b = file("B.JPG", size: 100)
        let manifest = BackupManifest(createdAt: t0, entries: [
            .init(relativePath: "DCIM/100TEST/A.JPG", size: 100, sha256: "aaa", verifiedAt: t0, sourceFilename: "A.JPG", identity: a.identity),
            .init(relativePath: "DCIM/100TEST/B.JPG", size: 100, sha256: "bbb", verifiedAt: t0, sourceFilename: "B.JPG", identity: b.identity)
        ])
        var present: [String: Int64] = ["DCIM/100TEST/A.JPG": 100, "DCIM/100TEST/B.JPG": 100]
        let provider = BackupManifestCopyProvider(manifest: manifest, presentSize: { present[$0] })
        let checker = SafeToFormatChecker(providers: [provider])

        XCTAssertEqual(checker.report(for: [a, b], cardHashes: [a.id: "aaa", b.id: "bbb"]).verdict, .safe)
        // B's content on the card differs from the backup.
        let changed = checker.report(for: [a, b], cardHashes: [a.id: "aaa", b.id: "ccc"])
        XCTAssertEqual(changed.verdict, .notSafe)
        XCTAssertEqual(changed.unverified.map(\.file.id), [b.id])
        // Without card hashes nothing is verified by checksum.
        XCTAssertEqual(checker.report(for: [a, b]).verdict, .notSafe)
        // The backup file went missing.
        present["DCIM/100TEST/A.JPG"] = nil
        let missing = checker.report(for: [a, b], cardHashes: [a.id: "aaa", b.id: "bbb"])
        XCTAssertEqual(missing.verdict, .notSafe)
        XCTAssertEqual(missing.unverified.first?.best?.strength, .recordedButMissing)
    }

    func testAppFolderMatchesByChecksumEvenWhenRenamed() {
        let a = file("A.JPG", size: 100)
        var hashed: [URL] = []
        let renamed = URL(fileURLWithPath: "/tmp/app/20260501_A.jpg")
        let other = URL(fileURLWithPath: "/tmp/app/other.jpg")
        let provider = FolderCopyProvider(files: [HashableCopyFile(url: renamed, size: 100), HashableCopyFile(url: other, size: 100),
                                                  HashableCopyFile(url: URL(fileURLWithPath: "/tmp/app/big.jpg"), size: 999)],
                                          hasher: { url in hashed.append(url); return url == renamed ? "h1" : "h2" })
        let checker = SafeToFormatChecker(providers: [provider])
        let report = checker.report(for: [a], cardHashes: [a.id: "h1"])
        XCTAssertEqual(report.verdict, .safe)
        XCTAssertEqual(report.count(in: .appLibraryFolder), 1)
        XCTAssertEqual(Set(hashed), [renamed, other], "only same-size candidates are hashed")
        _ = checker.report(for: [a], cardHashes: [a.id: "h1"])
        XCTAssertEqual(hashed.count, 2, "hashes are cached")
    }

    func testEmptyIgnoredAndHashFailures() {
        let empty = SafeToFormatChecker(providers: []).report(for: [])
        XCTAssertEqual(empty.verdict, .nothingChecked)
        XCTAssertFalse(empty.isSafeToFormat)

        let junk = CardFileEntry(id: "._A.JPG", relativePath: "DCIM/._A.JPG", filename: "._A.JPG", size: 4096)
        let only = SafeToFormatChecker(providers: []).report(for: [junk])
        XCTAssertEqual(only.verdict, .nothingChecked)
        XCTAssertEqual(only.ignored, [junk])

        let a = file("A.JPG", size: 100)
        let report = SafeToFormatChecker(providers: []).report(for: [a, junk], hashFailures: [a.id])
        XCTAssertEqual(report.verdict, .notSafe)
        XCTAssertEqual(report.hashFailures, [a.id])
        XCTAssertTrue(report.summaryLines.contains("1 files were not checked (ignored)."))
        XCTAssertTrue(report.summaryLines.contains { $0.contains("have no verified copy") })
    }

    func testOneUnverifiedFileAmongManyMakesItNotSafe() {
        let files = (0..<50).map { file("F\($0).JPG", size: 100 + Int64($0), offset: Double($0)) }
        let entries = files.dropLast().enumerated().map { ledgerEntry($1, asset: "asset-\($0)") }
        let photos = PhotosLedgerCopyProvider(entries: Array(entries), existingAssetIDs: Set((0..<49).map { "asset-\($0)" }))
        let report = SafeToFormatChecker(providers: [photos]).report(for: files)
        XCTAssertEqual(report.verdict, .notSafe)
        XCTAssertEqual(report.verifiedCount, 49)
        XCTAssertEqual(report.unverified.map(\.file.filename), ["F49.JPG"])
    }

    func testHashCardFilesAgainstRealBackup() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("safe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let card = directory.appendingPathComponent("card", isDirectory: true)
        let drive = directory.appendingPathComponent("drive", isDirectory: true)
        try FileManager.default.createDirectory(at: card.appendingPathComponent("DCIM"), withIntermediateDirectories: true)
        let url = card.appendingPathComponent("DCIM/A.JPG")
        try Data(repeating: 7, count: 500).write(to: url)
        let entry = CardFileEntry(id: "DCIM/A.JPG", relativePath: "DCIM/A.JPG", filename: "A.JPG", size: 500)
        let backup = try VerifiedBackupEngine().run(items: [BackupItem(sourceURL: url, relativePath: "DCIM/A.JPG", expectedSize: 500)],
                                                    to: drive, isCancelled: { false })
        XCTAssertTrue(backup.isComplete)

        let hashes = SafeToFormatChecker.hashCardFiles([entry], url: { card.appendingPathComponent($0.relativePath) }, isCancelled: { false })
        XCTAssertEqual(hashes.failures, [])
        let manifest = try XCTUnwrap(BackupManifest.load(root: drive, fileSystem: LocalBackupFileSystem()))
        let checker = SafeToFormatChecker(providers: [BackupManifestCopyProvider(manifest: manifest, root: drive)])
        XCTAssertEqual(checker.report(for: [entry], cardHashes: hashes.hashes).verdict, .safe)

        // Wrong listed size: hashing reports a failure, never a match.
        var wrong = entry
        wrong.size = 501
        let failed = SafeToFormatChecker.hashCardFiles([wrong], url: { card.appendingPathComponent($0.relativePath) }, isCancelled: { false })
        XCTAssertEqual(failed.failures, [entry.id])
    }
}
