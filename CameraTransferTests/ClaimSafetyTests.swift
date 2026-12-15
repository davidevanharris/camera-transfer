import XCTest
@testable import CameraTransfer

/// Regression tests for the safety review's misleading-claim, duplicate and minor findings
/// (7-11, 13; 18 below with 10). 12, 15 and 19-21 are in MinorSafetyTests.
final class ClaimSafetyTests: XCTestCase {
    private var directory: URL!
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("claims-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ relativePath: String, _ bytes: [UInt8], under root: URL) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
        return url
    }

    // MARK: Finding 7: invisible is not "deleted by the user"

    func testFinding7ImporterDoesNotHideSiblingsByDayOnly() {
        let deleted = PhotoLink(localIdentifier: "x", camera: .olympus, originalFilename: "P3050001.JPG",
                                captureTime: CaptureTime(date: t0, isApproximate: true), state: .deletedByUser, createdWithReadWrite: true)
        let provider = PhotoLinkProvider(links: [deleted])
        let sameShot = ImportItem(id: "a", filename: "P3050001.ORF", relativePath: "DCIM/100OMSYS/P3050001.ORF", kind: .raw, size: 1,
                                  captureDate: t0.addingTimeInterval(30))
        let laterThatDay = ImportItem(id: "b", filename: "P3050001.ORF", relativePath: "DCIM/100OMSYS/P3050001.ORF", kind: .raw, size: 1,
                                      captureDate: t0.addingTimeInterval(2 * 3600 + 1500))
        XCTAssertEqual(provider.importedReason(for: sameShot), .deletedByUser)
        XCTAssertNil(provider.importedReason(for: laterThatDay), "another shot of the same name that day is not hidden")
    }

    // MARK: Finding 8: backup "verified" without copying

    func testFinding8SecondCardWithTheSamePathsAndSizesIsCopiedNotTrusted() throws {
        let cardA = directory.appendingPathComponent("cardA")
        let cardB = directory.appendingPathComponent("cardB")
        let drive = directory.appendingPathComponent("drive/Card")
        let a = try write("DCIM/100MSDCF/DSC00001.ARW", [1, 2, 3, 4], under: cardA)
        let b = try write("DCIM/100MSDCF/DSC00001.ARW", [9, 9, 9, 9], under: cardB)
        func item(_ url: URL, captured: TimeInterval) -> BackupItem {
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return BackupItem(sourceURL: url, relativePath: "DCIM/100MSDCF/DSC00001.ARW", expectedSize: 4,
                              identity: ContentIdentity(filename: "DSC00001.ARW", size: 4, captureDate: t0.addingTimeInterval(captured),
                                                        path: "DCIM/100MSDCF/DSC00001.ARW", modified: modified))
        }
        let engine = VerifiedBackupEngine()
        let first = try engine.run(items: [item(a, captured: 0)], to: drive, isCancelled: { false })
        XCTAssertEqual(first.results[0].outcome, .copiedAndVerified)
        // Same folder on the drive (same card name), same path and size, another shot.
        let second = try engine.run(items: [item(b, captured: 86_400)], to: drive, isCancelled: { false })
        XCTAssertNotEqual(second.results[0].outcome, .alreadyVerifiedInManifest, "never verified without reading it")
        XCTAssertFalse(second.isComplete, "the other card's file is not on the drive")
        guard case .conflict = second.results[0].outcome else { return XCTFail("expected a conflict, got \(second.results[0].outcome)") }
    }

    func testFinding8ManifestOfAnotherCardIsNotTrustedAndFoldersAreKeyedByCard() throws {
        let card = directory.appendingPathComponent("card")
        let drive = directory.appendingPathComponent("drive/Card")
        let file = try write("DCIM/100/A.JPG", [1, 2, 3], under: card)
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        let item = BackupItem(sourceURL: file, relativePath: "DCIM/100/A.JPG", expectedSize: 3,
                              identity: ContentIdentity(filename: "A.JPG", size: 3, captureDate: t0, path: "DCIM/100/A.JPG", modified: modified))
        let engine = VerifiedBackupEngine()
        _ = try engine.run(items: [item], to: drive, cardIdentity: "volumeUUID:AAAA", isCancelled: { false })
        let same = try engine.run(items: [item], to: drive, cardIdentity: "volumeUUID:AAAA", isCancelled: { false })
        XCTAssertEqual(same.results[0].outcome, .alreadyVerifiedInManifest)
        XCTAssertTrue(same.summaryLine.contains("not read again"), same.summaryLine)
        let other = try engine.run(items: [item], to: drive, cardIdentity: "volumeUUID:BBBB", isCancelled: { false })
        XCTAssertEqual(other.results[0].outcome, .alreadyPresentVerified, "another card's manifest: the file is read and compared")

        XCTAssertEqual(BackupIdentity.folderName(cardName: "OM-3", cardKey: "1A2B3C4D-5E6F"), "OM-3 (1A2B3C4D)")
        XCTAssertNotEqual(BackupIdentity.folderName(cardName: "OM-3", cardKey: "1A2B3C4D"),
                          BackupIdentity.folderName(cardName: "OM-3", cardKey: "99999999"))
        XCTAssertEqual(BackupIdentity.folderName(cardName: "OM-3", cardKey: nil), "OM-3")
    }

    // MARK: Finding 9: several DCIM trees in one picked folder

    func testFinding9TwoDCIMTreesGetUniqueIDsAndURLsRoundTrip() async throws {
        let root = directory.appendingPathComponent("Dumps")
        _ = try write("CardA/DCIM/100OMSYS/P1.JPG", [1, 1], under: root)
        _ = try write("CardB/DCIM/100OMSYS/P1.JPG", [2, 2], under: root)
        let source = FolderImportSource(root: root)
        let items = try await source.listItems(progress: { _ in })
        XCTAssertEqual(Set(items.map(\.id)).count, 2, "every file has its own id")
        let entries = CardFileLister.allFiles(root: root)
        XCTAssertEqual(Set(entries.map(\.relativePath)), ["CardA/DCIM/100OMSYS/P1.JPG", "CardB/DCIM/100OMSYS/P1.JPG"])
        for entry in entries {
            XCTAssertTrue(FileManager.default.fileExists(atPath: CardFileLister.url(for: entry, root: root)?.path ?? ""), entry.relativePath)
        }
        // Copying each item gets its own bytes.
        var copies: [Data] = []
        for item in items.sorted(by: { $0.id < $1.id }) {
            let target = directory.appendingPathComponent("copy-\(copies.count).jpg")
            try await source.copyOriginal(item, to: target, progress: { _ in })
            copies.append(try Data(contentsOf: target))
        }
        XCTAssertEqual(copies, [Data([1, 1]), Data([2, 2])])
    }

    func testFinding9PickingTheDCIMFolderItselfRoundTrips() throws {
        let dcim = directory.appendingPathComponent("CARD/DCIM")
        _ = try write("100OMSYS/P1.JPG", [3], under: dcim)
        let entries = CardFileLister.allFiles(root: dcim)
        XCTAssertEqual(entries.map(\.relativePath), ["DCIM/100OMSYS/P1.JPG"], "same keys as picking the card")
        XCTAssertTrue(FileManager.default.fileExists(atPath: CardFileLister.url(for: entries[0], root: dcim)?.path ?? ""))
        let item = ImportItem(id: "DCIM/100OMSYS/P1.JPG", filename: "P1.JPG", relativePath: "DCIM/100OMSYS/P1.JPG", kind: .photo, size: 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: BackupItem.items(from: [item], sourceRoot: dcim)[0].sourceURL.path))
    }

    // MARK: Finding 10: Safe to Format on an incomplete or partial listing

    func testFinding10RejectedFolderIsListedAndIncompleteListingsAreNeverSafe() throws {
        let card = directory.appendingPathComponent("CARD")
        _ = try write("DCIM/100OMSYS/P1.JPG", [1], under: card)
        _ = try write("_Rejected/DCIM/100OMSYS/P2.JPG", [2], under: card)
        let listing = CardFileLister.listAll(root: card)
        XCTAssertTrue(listing.entries.contains { $0.relativePath.hasPrefix("_Rejected/") }, "shots set aside by culling are checked too")
        XCTAssertEqual(listing.problems, 0)

        let entry = CardFileEntry(id: "a", relativePath: "DCIM/A.JPG", filename: "A.JPG", size: 10, captureDate: t0)
        let photos = PhotosLedgerCopyProvider(entries: [ImportLedger.Entry(identity: entry.identity, importedAt: t0, destination: .photos,
                                                                          assetIdentifier: "x")],
                                              existingAssetIDs: ["x"])
        let checker = SafeToFormatChecker(providers: [photos])
        XCTAssertEqual(checker.report(for: [entry]).verdict, .safe)
        let partial = checker.report(for: [entry], listingProblems: 2)
        XCTAssertEqual(partial.verdict, .notSafe, "a listing with unreadable entries never gives \"safe\"")
        XCTAssertTrue(SafeToFormatWording.explanation(partial, coversWholeCard: true).contains("could not be read"))
        let direct = SafeToFormatWording.explanation(checker.report(for: [entry]), coversWholeCard: false)
        XCTAssertTrue(direct.contains("_Rejected"), "a direct read says what it did not check")
        XCTAssertFalse(SafeToFormatWording.headline(checker.report(for: [entry]), coversWholeCard: false).hasPrefix("Every photo and video has"))
    }

    // MARK: Finding 11: Safe to Format and another card's same-name, same-size file

    func testFinding11LedgerMatchNeedsTheExactSecondAndChecksumsForSharedRAWSizes() {
        func entry(_ name: String, size: Int64, at offset: TimeInterval, sha: String? = nil) -> ImportLedger.Entry {
            let file = CardFileEntry(id: name, relativePath: "DCIM/100MSDCF/" + name, filename: name, size: size,
                                     captureDate: t0.addingTimeInterval(offset))
            return ImportLedger.Entry(identity: file.identity, importedAt: t0, destination: .photos, assetIdentifier: "asset-\(name)-\(offset)",
                                      sha256: sha)
        }
        let jpeg = entry("DSC00001.JPG", size: 5_000, at: 0)
        // Another card's file: same name and size, taken a whole number of hours later.
        let onOtherCard = CardFileEntry(id: "c", relativePath: "DCIM/100MSDCF/DSC00001.JPG", filename: "DSC00001.JPG", size: 5_000,
                                        captureDate: t0.addingTimeInterval(3 * 3600))
        let provider = PhotosLedgerCopyProvider(entries: [jpeg], existingAssetIDs: [jpeg.assetIdentifier!])
        XCTAssertTrue(provider.evidence(for: onOtherCard, cardSHA256: nil).isEmpty, "whole-hour shifts are not the same file")

        // Uncompressed RAWs share one size: name and size never suffice, checksums decide.
        let raw1 = entry("DSC00001.ARW", size: 60_000_000, at: 0, sha: "aaa")
        let raw2 = entry("DSC00002.ARW", size: 60_000_000, at: 5, sha: "bbb")
        let raws = PhotosLedgerCopyProvider(entries: [raw1, raw2], existingAssetIDs: [raw1.assetIdentifier!, raw2.assetIdentifier!])
        let card = CardFileEntry(id: "r", relativePath: "DCIM/100MSDCF/DSC00001.ARW", filename: "DSC00001.ARW", size: 60_000_000,
                                 captureDate: t0)
        XCTAssertTrue(raws.evidence(for: card, cardSHA256: nil).isEmpty)
        XCTAssertTrue(raws.evidence(for: card, cardSHA256: "zzz").isEmpty, "different bytes")
        XCTAssertEqual(raws.evidence(for: card, cardSHA256: "aaa").first?.strength, .checksumMatch)
    }

    func testFinding11ImportRecordsTheChecksumOfRAWsInTheLedger() async throws {
        let item = ImportItem(id: "DCIM/100/P1.ORF", filename: "P1.ORF", relativePath: "DCIM/100/P1.ORF", kind: .raw, size: 3,
                              captureDate: t0)
        let source = InMemoryImportSource(items: [item], files: [item.id: Data([7, 8, 9])])
        let ledger = ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl"))
        let engine = ImportEngine(source: source, destination: FakeBatchDestination(),
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ledger, log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"), freeSpace: { nil })
        let units = [ImportUnit(items: [item])]
        _ = await engine.run(state: try engine.begin(units: units, options: ImportOptions()), units: units,
                             isCancelled: { false }, onProgress: { _, _ in })
        let expected = try ImportChecksum.sha256(of: try write("check.bin", [7, 8, 9], under: directory))
        XCTAssertEqual(ImportLedger(fileURL: ledger.fileURL).entries().first?.sha256, expected)
    }

    // MARK: Finding 13: auto-transfer keys

    func testFinding13ReusedCameraPathIsANewShot() {
        let old = RemotePhoto(folder: "/DCIM/100OMSYS", filename: "P3050001.JPG", size: 5_000_000, date: t0)
        let reused = RemotePhoto(folder: "/DCIM/100OMSYS", filename: "P3050001.JPG", size: 5_100_000, date: t0.addingTimeInterval(86_400 * 365))
        let index = AutoTransferKeys.Index(AutoTransferKeys.record([old]))
        XCTAssertTrue(index.isKnown(old))
        XCTAssertFalse(index.isKnown(reused), "a new shot at a reused path is transferred")
        // What older versions recorded (the path only) still counts, so nothing is transferred twice.
        XCTAssertTrue(AutoTransferKeys.Index([old.id]).isKnown(reused))
    }

    /// Audit L8: a path-only key is pinned to the file at that path on the next listing, so a later
    /// shot at the same path is new again.
    func testLegacyPathOnlyKeysArePinnedOnTheNextListing() {
        let old = RemotePhoto(folder: "/DCIM/100OMSYS", filename: "P3050001.JPG", size: 5_000_000, date: t0)
        let other = RemotePhoto(folder: "/DCIM/100OMSYS", filename: "P3050002.JPG", size: 4_000_000, date: t0)
        let reused = RemotePhoto(folder: "/DCIM/100OMSYS", filename: "P3050001.JPG", size: 5_100_000, date: t0.addingTimeInterval(86_400 * 365))
        let legacy: Set<String> = [old.id]
        let upgrade = AutoTransferKeys.upgradeLegacy(legacy, listing: [old, other])
        XCTAssertEqual(upgrade, [AutoTransferKeys.key(old)], "only paths known by path alone are pinned")
        let index = AutoTransferKeys.Index(legacy.union(upgrade))
        XCTAssertTrue(index.isKnown(old), "the file that was there is still known: nothing is transferred twice")
        XCTAssertFalse(index.isKnown(reused), "a later shot at the same path is new")
        XCTAssertFalse(index.isKnown(other))
        XCTAssertEqual(AutoTransferKeys.upgradeLegacy(legacy.union(upgrade), listing: [reused]), [], "pinned once")
    }

    func testFinding13DownloadNeverReplacesAKeptFile() throws {
        let kept = try write("OM-3/100OMSYS/P1.JPG", [1], under: directory)
        let free = AutoTransferKeys.freeDestination(kept)
        XCTAssertNotEqual(free.path, kept.path)
        XCTAssertEqual(free.lastPathComponent, "P1.JPG", "the original name is kept for Photos")
        XCTAssertEqual(free.deletingLastPathComponent().lastPathComponent, "100OMSYS (2)")
    }
}

/// Findings 10 and 18: card tools wait for a complete listing and an idle card.
@MainActor
final class CardToolsAvailabilityTests: XCTestCase {
    func testFindings10And18CardToolsWaitForACompleteListing() {
        let model = ImporterModel()
        model.phase = .browsing
        XCTAssertTrue(model.canUseCardTools)
        model.phase = .listing("Reading the card... 120 files")
        XCTAssertFalse(model.canUseCardTools, "no Safe to Format verdict on a partial listing")
        model.phase = .browsing
        model.enrichProgress = (done: 10, total: 100)
        XCTAssertFalse(model.canUseCardTools, "nor while capture dates are still being read")
        model.enrichProgress = nil
        XCTAssertTrue(model.canUseCardTools)
    }
}
