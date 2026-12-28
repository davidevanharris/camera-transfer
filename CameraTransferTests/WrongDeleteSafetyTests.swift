import XCTest
@testable import CameraTransfer

/// Regression tests for the safety review's wrong-delete findings (5, 6, 16, 17).
final class WrongDeleteSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("wrongdelete-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Finding 5: app-folder destination and a different same-name, same-size file

    func testFinding5DifferentFileWithTheSameNameAndSizeIsNeverTakenAsDelivered() async throws {
        let root = directory.appendingPathComponent("Documents")
        let destination = FolderImportDestination(kind: .appFolder, root: root)
        let item = ImportItem(id: "DCIM/100MSDCF/DSC00001.ARW", filename: "DSC00001.ARW", relativePath: "DCIM/100MSDCF/DSC00001.ARW",
                              kind: .raw, size: 4, captureDate: ImporterTests.base, cameraModelName: "ILCE-7CR")
        let unit = ImportUnit(items: [item])
        let folder = FolderImportDestination.folder(root: root, camera: .sony, date: unit.sortDate)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Another body's shot, same name and (uncompressed RAW) same size, already there.
        let existing = folder.appendingPathComponent("DSC00001.ARW")
        try Data([1, 1, 1, 1]).write(to: existing)
        let staged = directory.appendingPathComponent("staged.arw")
        try Data([2, 2, 2, 2]).write(to: staged)

        let receipt = try await destination.deliver(unit, stagedFiles: [staged], camera: .sony)
        let delivered = try XCTUnwrap(receipt.files.first)
        XCTAssertNotEqual(delivered.path, existing.path, "never reuses a different file")
        XCTAssertEqual(try Data(contentsOf: delivered), Data([2, 2, 2, 2]), "this import's bytes are kept")
        XCTAssertEqual(try Data(contentsOf: existing), Data([1, 1, 1, 1]), "the other file is untouched")

        // The very same bytes already there (an interrupted run): that copy is reused, nothing duplicated.
        let otherRoot = directory.appendingPathComponent("Documents2")
        let otherFolder = FolderImportDestination.folder(root: otherRoot, camera: .sony, date: unit.sortDate)
        try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: true)
        try Data([2, 2, 2, 2]).write(to: otherFolder.appendingPathComponent("DSC00001.ARW"))
        let again = directory.appendingPathComponent("again.arw")
        try Data([2, 2, 2, 2]).write(to: again)
        let second = try await FolderImportDestination(kind: .appFolder, root: otherRoot).deliver(unit, stagedFiles: [again], camera: .sony)
        XCTAssertEqual(second.files.first?.lastPathComponent, "DSC00001.ARW")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: otherFolder.path).count, 1)
    }

    func testFinding14KeepCopyNeverSkipsBecauseOfADifferentFile() async throws {
        let source = InMemoryImportSource(items: [ImporterTests.item("DCIM/100/P1.JPG", size: 3)],
                                          files: ["DCIM/100/P1.JPG": Data([5, 6, 7])])
        let keepRoot = directory.appendingPathComponent("Keep")
        let folder = FolderImportDestination.folder(root: keepRoot, camera: nil, date: ImporterTests.base)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([9, 9, 9]).write(to: folder.appendingPathComponent("P1.JPG"))
        var options = ImportOptions()
        options.alsoKeepCopy = true
        let engine = ImportEngine(source: source, destination: FakeBatchDestination(),
                                  journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                                  ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                                  stagingRoot: directory.appendingPathComponent("staging"),
                                  freeSpace: { nil }, keepCopyRoot: keepRoot)
        let units = ImportPlanner.units(for: source.items, options: options)
        let (summary, _) = await engine.run(state: try engine.begin(units: units, options: options), units: units,
                                            isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(summary.imported, 1)
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(kept.count, 2, "the kept copy is written under a new name")
        let contents = try kept.map { try Data(contentsOf: folder.appendingPathComponent($0)) }
        XCTAssertTrue(contents.contains(Data([5, 6, 7])))
        XCTAssertTrue(contents.contains(Data([9, 9, 9])))
    }

    // MARK: Finding 6: RAW pairing never replaces another camera's or an unconfirmed photo

    private func shot(_ offset: TimeInterval = 0, approximate: Bool = false) -> CaptureTime {
        CaptureTime(date: ImporterTests.base.addingTimeInterval(offset), isApproximate: approximate)
    }

    private func link(_ name: String, _ time: CaptureTime?, camera: CameraModel?, serial: String? = nil) -> PhotoLink {
        PhotoLink(localIdentifier: "asset-\(name)-\(UUID().uuidString)", camera: camera, originalFilename: name,
                  captureTime: time, state: .jpegOnly, createdWithReadWrite: true, cameraSerial: serial)
    }

    private func raw(_ name: String, _ time: CaptureTime?, camera: CameraModel?, serial: String? = nil) -> RawCandidate {
        let url = URL(fileURLWithPath: "/card/DCIM/100OMSYS").appendingPathComponent(name)
        return RawCandidate(id: url.path, source: .file(url), sibling: nil, captureTime: time,
                            camera: camera ?? RawPairing.camera(forRAWFilename: name), identifiedCamera: camera,
                            serial: serial, size: 1000)
    }

    private func plan(_ raws: [RawCandidate], _ links: [PhotoLink]) -> RawPairingPlan {
        RawPairingPlanner.plan(raws: raws, links: links,
                               status: Dictionary(uniqueKeysWithValues: links.map { ($0.localIdentifier, TrackedAssetStatus.available) }),
                               options: RawPairingOptions(mode: .pairInPhotos, importUnmatched: true))
    }

    func testFinding6LinkWithoutATimeIsNeverSwapped() {
        let field = link("P3050001.JPG", nil, camera: .olympus)
        let result = plan([raw("P3050001.ORF", shot(), camera: .olympus)], [field])
        XCTAssertNotEqual(result.entries[0].action.kind, .swap)
        XCTAssertEqual(result.entries[0].action.kind, .ambiguous)
    }

    func testFinding6AnotherCameraWithTheSameNameIsNeverSwapped() {
        // OM-3 field JPEG; OM-5 RAW of the same name taken at the same moment (two bodies).
        let field = link("P3050001.JPG", shot(), camera: .olympus)
        let result = plan([raw("P3050001.ORF", shot(1), camera: .om5)], [field])
        XCTAssertEqual(result.entries[0].action, .importNew, "another body's shot is its own photo")
        XCTAssertEqual(result.count(of: .swap), 0)
    }

    func testFinding6TwoBodiesOfOneModelAreToldApartBySerial() {
        let field = link("P3050001.JPG", shot(), camera: .olympus, serial: "BHA123456")
        let other = plan([raw("P3050001.ORF", shot(), camera: .olympus, serial: "BHA999999")], [field])
        XCTAssertEqual(other.count(of: .swap), 0)
        let same = plan([raw("P3050001.ORF", shot(), camera: .olympus, serial: "bha123456 ")], [field])
        XCTAssertEqual(same.entries[0].action, .swap(field))
    }

    func testFinding6ApproximateTimesOnTheSameDayDoNotMatch() {
        // Two OM bodies, both listed over Wi-Fi with approximate times, hours apart on one day.
        let field = link("P3050001.JPG", shot(), camera: .olympus)
        let result = plan([raw("P3050001.ORF", shot(2 * 3600 + 1800, approximate: true), camera: .olympus)], [field])
        XCTAssertEqual(result.count(of: .swap), 0)
    }

    func testFinding6UnconfirmedCameraIsLeftAlone() {
        let field = link("P3050001.JPG", shot(), camera: .olympus)
        let result = plan([raw("P3050001.ORF", shot(), camera: nil)], [field])
        XCTAssertEqual(result.entries[0].action.kind, .ambiguous, "never replaced, never added twice")
    }

    func testFinding6SameCameraAndTimeStillSwaps() {
        let field = link("P3050001.JPG", shot(), camera: .olympus)
        let result = plan([raw("P3050001.ORF", shot(2), camera: .olympus)], [field])
        XCTAssertEqual(result.entries[0].action, .swap(field))
    }

    func testFinding6ScannerReadsTheCameraFromTheSiblingWhenTheRAWIsUnreadable() throws {
        let root = directory.appendingPathComponent("CARD/DCIM/100OMSYS")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("raw".utf8).write(to: root.appendingPathComponent("P3050001.ORF"))
        try Data("jpg".utf8).write(to: root.appendingPathComponent("P3050001.JPG"))
        let result = try RawFolderScanner.scan(root: directory.appendingPathComponent("CARD"),
                                               readTime: { url in
                                                   url.pathExtension == "JPG" ? CaptureTime(date: ImporterTests.base, isApproximate: false) : nil
                                               },
                                               readBody: { url in
                                                   url.pathExtension == "JPG" ? CameraBody(camera: .om5, serial: "X1") : .unknown
                                               })
        let candidate = try XCTUnwrap(result.raws.first)
        XCTAssertEqual(candidate.identifiedCamera, .om5)
        XCTAssertEqual(candidate.camera, .om5, "not the extension's guess (OM-3)")
        XCTAssertEqual(candidate.serial, "X1")
        XCTAssertEqual(candidate.captureTime, CaptureTime(date: ImporterTests.base, isApproximate: false))
    }

    func testFinding6CameraBodyParsing() {
        let body = CameraBody.parse(["{TIFF}": ["Make": "OM Digital Solutions", "Model": "OM-5"],
                                     "{Exif}": ["BodySerialNumber": " bhw012345 "]])
        XCTAssertEqual(body.serial, "BHW012345")
        XCTAssertEqual(CameraBody.parse([:]), .unknown)
    }

    func testFinding6SwapGuardComparesTheAssetDateWithTheRAW() {
        let raw = shot()
        // Photos stores a real instant: the same moment seen from UTC+9 is 9 hours off the naive clock.
        XCTAssertTrue(RawSwapGuard.assetMatches(creationDate: raw.date.addingTimeInterval(-9 * 3600 + 1), raw: raw, tolerance: 3))
        XCTAssertTrue(RawSwapGuard.assetMatches(creationDate: raw.date.addingTimeInterval(-5.5 * 3600), raw: raw, tolerance: 3))
        XCTAssertFalse(RawSwapGuard.assetMatches(creationDate: raw.date.addingTimeInterval(400), raw: raw, tolerance: 3))
        XCTAssertFalse(RawSwapGuard.assetMatches(creationDate: raw.date.addingTimeInterval(86_400 * 365), raw: raw, tolerance: 3),
                       "a year apart (counter repeat) is another shot")
        XCTAssertFalse(RawSwapGuard.assetMatches(creationDate: nil, raw: raw, tolerance: 3))
        XCTAssertFalse(RawSwapGuard.assetMatches(creationDate: raw.date, raw: nil, tolerance: 3))
    }

    // MARK: Finding 16: a swapped card at the same path

    func testFinding16CopiedRAWMustBeTheScannedOne() throws {
        let file = directory.appendingPathComponent("P1.ORF")
        try Data(repeating: 1, count: 1000).write(to: file)
        let candidate = raw("P1.ORF", shot(), camera: .olympus)
        XCTAssertTrue(RawSwapGuard.copiedFileMatches(file, raw: candidate, tolerance: 3, readTime: { _ in self.shot(1) }))
        XCTAssertFalse(RawSwapGuard.copiedFileMatches(file, raw: candidate, tolerance: 3, readTime: { _ in self.shot(3600 * 24) }),
                       "another shot at the same path")
        try Data(repeating: 1, count: 999).write(to: file)
        XCTAssertFalse(RawSwapGuard.copiedFileMatches(file, raw: candidate, tolerance: 3, readTime: { _ in self.shot() }))
    }

    func testFinding16CullDeleteRechecksEachFile() async throws {
        let card = directory.appendingPathComponent("CARD/DCIM/100OMSYS")
        try FileManager.default.createDirectory(at: card, withIntermediateDirectories: true)
        let keep = card.appendingPathComponent("P1.JPG")
        let gone = card.appendingPathComponent("P2.JPG")
        try Data(repeating: 1, count: 10).write(to: keep)
        try Data(repeating: 2, count: 10).write(to: gone)
        let scanned = Date()
        func item(_ url: URL, size: Int64) -> CullItem {
            let ref = CullFileRef(url: url, relativePath: "DCIM/100OMSYS/" + url.lastPathComponent, role: .jpeg, size: size,
                                  modified: scanned, id: .file(filename: url.lastPathComponent, captureDate: nil, size: size, modified: scanned))
            return CullItem(id: ref.id, name: url.lastPathComponent, files: [ref], captureDate: nil, hasSubsecond: false,
                            cameraKey: "x", frameNumber: nil, totalSize: size)
        }
        // P1 was replaced by another card's file of another size since the scan.
        try Data(repeating: 3, count: 12).write(to: keep)
        let source = FileCullSource(folder: directory.appendingPathComponent("CARD"))
        let outcome = await source.delete([item(keep, size: 10), item(gone, size: 10)], allowingCardFiles: true)
        XCTAssertEqual(outcome.deletedFiles, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path), "never deletes a file it did not scan")
        XCTAssertTrue(outcome.failures.first?.contains("could not confirm") == true)
    }

    // MARK: Finding 17: cull decisions without a capture date

    func testFinding17UndatedFilesOnTwoCardsGetDifferentKeys() {
        let cardA = CullContentID.file(filename: "IMG_0001.JPG", captureDate: nil, size: 2048, modified: Date(timeIntervalSince1970: 1000))
        let cardB = CullContentID.file(filename: "IMG_0001.JPG", captureDate: nil, size: 2048, modified: Date(timeIntervalSince1970: 9000))
        XCTAssertNotEqual(cardA, cardB, "a reject on card A never applies to a different file on card B")
        let dated = Date(timeIntervalSince1970: 5000)
        XCTAssertEqual(CullContentID.file(filename: "P1.JPG", captureDate: dated, size: 1, modified: Date()),
                       CullContentID.file(filename: "P1.JPG", captureDate: dated, size: 1), "dated keys are unchanged")
    }
}
