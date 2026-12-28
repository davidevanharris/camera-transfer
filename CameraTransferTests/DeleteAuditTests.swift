import XCTest
@testable import CameraTransfer

/// The delete and overwrite audit (every path that deletes, replaces or removes a photo or video).
/// Each test failed before its fix. Synthetic data only.
final class DeleteAuditTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("delete-audit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Cull › Copy Keepers to the app's Library never replaces another photo

    /// A keeper on a card, at the same path and with the same name as on another card (a second body of
    /// the same model, or the file counter restarted).
    private func cardShot(card: String, bytes: Data) throws -> CullItem {
        let root = directory.appendingPathComponent(card, isDirectory: true)
        let path = "DCIM/100MSDCF/DSC00001.ARW"
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
        let modified = Date(timeIntervalSince1970: 1_765_000_000)
        let id = CullContentID.file(filename: "DSC00001.ARW", captureDate: modified, size: Int64(bytes.count), modified: modified)
        let ref = CullFileRef(url: url, relativePath: path, role: .raw, size: Int64(bytes.count), modified: modified, id: id)
        return CullItem(id: id, name: "DSC00001", files: [ref], captureDate: modified, cameraKey: "ILCE-7CR",
                        totalSize: Int64(bytes.count))
    }

    private func libraryFiles(_ library: LibraryStore) -> [Data] {
        let enumerator = FileManager.default.enumerator(at: library.documentsURL, includingPropertiesForKeys: [.isRegularFileKey])
        var result: [Data] = []
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  !url.lastPathComponent.hasPrefix(".") else { continue }
            if let data = try? Data(contentsOf: url) { result.append(data) }
        }
        return result
    }

    @MainActor
    func testCopyToLibraryKeepsTheOtherShotWithTheSameNameAndSize() async throws {
        let library = LibraryStore(documentsURL: directory.appendingPathComponent("Documents", isDirectory: true),
                                   indexDirectory: directory.appendingPathComponent("Index", isDirectory: true))
        let first = Data(repeating: 0xA1, count: 400)
        let second = Data(repeating: 0xB2, count: 400)  // same size: uncompressed RAWs all have one size
        let a = try cardShot(card: "CardA", bytes: first)
        let b = try cardShot(card: "CardB", bytes: second)
        let one = await CullKeeperImporter.copyToLibrary([a], library: library, progress: { _, _ in }, isCancelled: { false })
        XCTAssertEqual(one.copied, 1)
        let two = await CullKeeperImporter.copyToLibrary([b], library: library, progress: { _, _ in }, isCancelled: { false })
        XCTAssertEqual(two.copied, 1)
        let stored = libraryFiles(library)
        XCTAssertEqual(stored.count, 2, "the second card's keeper is copied too, under another name")
        XCTAssertTrue(stored.contains(first), "the first copy is kept")
        XCTAssertTrue(stored.contains(second), "the second keeper is really copied, not skipped as already there")
    }

    @MainActor
    func testCopyToLibraryNeverDeletesTheOtherShotWithTheSameName() async throws {
        let library = LibraryStore(documentsURL: directory.appendingPathComponent("Documents", isDirectory: true),
                                   indexDirectory: directory.appendingPathComponent("Index", isDirectory: true))
        let first = Data(repeating: 0xA1, count: 400)
        let second = Data(repeating: 0xB2, count: 500)
        _ = await CullKeeperImporter.copyToLibrary([try cardShot(card: "CardA", bytes: first)], library: library,
                                                   progress: { _, _ in }, isCancelled: { false })
        _ = await CullKeeperImporter.copyToLibrary([try cardShot(card: "CardB", bytes: second)], library: library,
                                                   progress: { _, _ in }, isCancelled: { false })
        let stored = libraryFiles(library)
        XCTAssertTrue(stored.contains(first), "the photo already in the Library is never removed")
        XCTAssertTrue(stored.contains(second))
        XCTAssertEqual(stored.count, 2)
    }

    @MainActor
    func testCopyToLibraryReusesTheSameBytes() async throws {
        let library = LibraryStore(documentsURL: directory.appendingPathComponent("Documents", isDirectory: true),
                                   indexDirectory: directory.appendingPathComponent("Index", isDirectory: true))
        let bytes = Data(repeating: 0xC3, count: 300)
        let shot = try cardShot(card: "CardA", bytes: bytes)
        _ = await CullKeeperImporter.copyToLibrary([shot], library: library, progress: { _, _ in }, isCancelled: { false })
        let again = await CullKeeperImporter.copyToLibrary([shot], library: library, progress: { _, _ in }, isCancelled: { false })
        XCTAssertEqual(again.copied, 1)
        XCTAssertEqual(libraryFiles(library), [bytes], "copying the same shot twice keeps one copy")
    }

    // MARK: RAW pairing › copies made by the app are not deleted once you edited them

    func testRollbackCopyEditedSinceIsKept() {
        let found: [String: RawPairingExecutor.AssetFlags] = [
            "old-jpeg": .init(hasAdjustments: false, isFavorite: false),
            "rollback-edited": .init(hasAdjustments: true, isFavorite: false),
            "rollback-plain": .init(hasAdjustments: false, isFavorite: true)
        ]
        let split = RawReplacedCheck.split(found: found, replacementFor: ["old-jpeg": "new-pair"], favoriteReplacements: [])
        XCTAssertEqual(split.delete, ["old-jpeg", "rollback-plain"])
        XCTAssertEqual(split.keep, ["rollback-edited"], "an edit made since on the app's copy is never deleted")
    }

    func testRunSaysEveryDeletionItCauses() {
        // Nothing to pair, but earlier replaced JPEGs and copies are waiting: Run asks iOS to delete them.
        let earlierOnly = RawPairingTexts.runNote(swaps: 0, earlierReplaced: 3, earlierRollbacks: 2)
        XCTAssertNotNil(earlierOnly)
        XCTAssertTrue(earlierOnly?.contains("3") == true)
        XCTAssertTrue(earlierOnly?.contains("2") == true)
        let all = RawPairingTexts.runNote(swaps: 4, earlierReplaced: 1, earlierRollbacks: 2) ?? ""
        XCTAssertTrue(all.contains("4 field JPEGs"))
        XCTAssertTrue(all.contains("2 RAW+JPEG copies"), all)
        XCTAssertNil(RawPairingTexts.runNote(swaps: 0, earlierReplaced: 0, earlierRollbacks: 0))
    }

    // MARK: Import › Delete from the card only while the copy in Photos is still there

    private func makeSource(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index + 1), count: 200 + index)
            let item = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                  kind: ImportMediaKind.classify(name) ?? .photo, size: Int64(data.count),
                                  captureDate: ImporterTests.base.addingTimeInterval(TimeInterval(index * 10)),
                                  modified: ImporterTests.base.addingTimeInterval(TimeInterval(index * 10)))
            items.append(item)
            files[item.id] = data
        }
        return InMemoryImportSource(items: items, files: files)
    }

    private func engine(_ source: ImportSource, _ destination: ImportDestination) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                     ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                     stagingRoot: directory.appendingPathComponent("staging"),
                     freeSpace: { nil })
    }

    private func importedWithDelete(_ source: InMemoryImportSource) async throws -> ImportSessionState {
        var options = ImportOptions()
        options.deleteAfterImport = true
        let importer = engine(source, FakeBatchDestination())
        let units = ImportPlanner.units(for: source.items, options: options)
        let state = try importer.begin(units: units, options: options)
        let (summary, final) = await importer.run(state: state, units: units, includeFailed: false, mode: .pipelined,
                                                  stagedOnly: false, isCancelled: { false },
                                                  onProgress: { _, _ in }, onCardFinished: {})
        XCTAssertEqual(summary.imported, units.count)
        XCTAssertEqual(final.verifiedFileIDs.count, source.items.count)
        return final
    }

    private func asset(of fileID: String, in state: ImportSessionState) -> String? {
        guard let unit = state.header.units.first(where: { $0.contains(fileID) }),
              case .done(let asset) = state.status(of: unit.joined(separator: "+")) else { return nil }
        return asset
    }

    func testDeleteFromCardKeepsAPhotoNoLongerInPhotos() async throws {
        let source = makeSource(["A.JPG", "B.JPG"])
        let final = try await importedWithDelete(source)
        let kept = try XCTUnwrap(asset(of: "DCIM/100/A.JPG", in: final))
        // B was deleted from Photos after the import (in Photos, or by Cull); A is still there.
        let photos = PhotosImportDestination(reader: FakePhotosReader(assets: [kept: [.photo]]))
        let report = await engine(source, photos).deleteVerified(state: final, items: source.items)
        XCTAssertEqual(report.deleted, ["DCIM/100/A.JPG"])
        XCTAssertNotNil(source.files["DCIM/100/B.JPG"], "its only copy left is on the card: never deleted")
        XCTAssertEqual(report.failed.map(\.0), ["B.JPG"])
        XCTAssertEqual(report.failed.first?.1, ImportEngine.goneFromPhotosReason)
    }

    func testDeleteFromCardWhenPhotosCannotBeReadKeepsTheEarlierBehaviour() async throws {
        // Add-only access: the app cannot see Photos, so the check at import time is all there is.
        let source = makeSource(["A.JPG"])
        let final = try await importedWithDelete(source)
        let photos = PhotosImportDestination(reader: FakePhotosReader(canRead: false))
        let report = await engine(source, photos).deleteVerified(state: final, items: source.items)
        XCTAssertEqual(report.deleted, ["DCIM/100/A.JPG"])
    }

    // MARK: Import › the confirmation says where the checked copy is

    func testDeleteFromCardWordingForTheAppsFolder() {
        let items = [ImportItem(id: "1", filename: "P1.JPG", relativePath: "P1.JPG", kind: .photo, size: 1)]
        let folder = ImportDeleteWording.message(items, cardName: "SD card", destination: .appFolder)
        XCTAssertFalse(folder.contains("Photos"), folder)
        XCTAssertTrue(folder.contains("cannot be undone"))
        XCTAssertTrue(ImportDeleteWording.message(items, cardName: "SD card", destination: .photos).contains("Photos"))
    }

    // MARK: Import › a camera that cannot be read after a failed delete

    func testDeviceDeleteWithNoListingAfterAnErrorIsNotCalledDeleted() {
        XCTAssertEqual(DeviceDeleteOutcome.classify(error: true, stillListed: nil), .notConfirmed)
        XCTAssertEqual(DeviceDeleteOutcome.classify(error: false, stillListed: nil), .deleted)
    }
}
