import XCTest
@testable import CameraTransfer

final class CullActionsTests: XCTestCase {
    private func scanned(_ path: String, size: Int64 = 100) -> CullScannedFile {
        let role: CullFileRole = RawPairing.role(of: path) == .raw ? .raw : .jpeg
        return CullScannedFile(url: URL(fileURLWithPath: "/card/" + path), relativePath: path, role: role, size: size,
                               modified: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private let date = Date(timeIntervalSince1970: 1_765_000_000.5)

    private func build(_ files: [CullScannedFile]) -> [CullItem] {
        CullItemBuilder.items(from: files) { _ in CullCaptureMetadata(date: self.date, hasSubsecond: true, cameraModel: "OM-3") }
    }

    func testRAWAndJPEGSiblingsBecomeOneShot() {
        let items = build([scanned("DCIM/100OMSYS/P1010001.ORF", size: 20_000),
                           scanned("DCIM/100OMSYS/P1010001.JPG", size: 5_000),
                           scanned("DCIM/100OMSYS/P1010001.ORI", size: 20_000),
                           scanned("DCIM/100OMSYS/P1010002.ORF"),
                           scanned("DCIM/101OMSYS/P1010001.JPG"),
                           scanned("DCIM/100GR/R0000001.HIF"),
                           scanned("DCIM/100GR/R0000001.JPG")])
        XCTAssertEqual(items.count, 4)
        let pair = items[0]
        XCTAssertEqual(pair.fileNames, ["P1010001.JPG", "P1010001.ORF", "P1010001.ORI"])
        XCTAssertEqual(pair.primaryFile?.role, .jpeg)
        XCTAssertEqual(pair.totalSize, 45_000)
        XCTAssertEqual(pair.memberIDs.count, 3)
        XCTAssertEqual(pair.id, CullContentID.file(filename: "P1010001.JPG", captureDate: date, size: 5_000))
        XCTAssertEqual(pair.frameNumber, 1)
        XCTAssertEqual(pair.cameraKey, "OM-3")
        XCTAssertEqual(items[1].fileNames, ["P1010002.ORF"])
        XCTAssertEqual(items[1].primaryFile?.role, .raw)
        XCTAssertEqual(items[2].fileNames, ["P1010001.JPG"], "same name in another folder is another shot")
        XCTAssertEqual(items[3].fileNames.first, "R0000001.JPG", "JPEG preferred over HEIF")
    }

    func testPhotosFilesPreferORF() {
        let item = build([scanned("D/P1.ORI"), scanned("D/P1.ORF"), scanned("D/P1.JPG")])[0]
        XCTAssertEqual(CullActionPlanner.photosFiles(for: item).map(\.filename), ["P1.JPG", "P1.ORF"])
        let rawOnly = build([scanned("D/P2.ORI"), scanned("D/P2.ORF")])[0]
        XCTAssertEqual(CullActionPlanner.photosFiles(for: rawOnly).map(\.filename), ["P2.ORF"])
    }

    func testOnlyRejectsAreEligibleForDeletion() {
        let items = build([scanned("D/A.JPG"), scanned("D/B.JPG"), scanned("D/C.JPG"), scanned("D/D.JPG")])
        let decisions: [CullContentID: CullDecision] = [items[0].id: .keep, items[1].id: .reject, items[3].id: .reject]
        XCTAssertEqual(CullActionPlanner.rejects(items, decisions: decisions).map(\.name), ["B", "D"])
        XCTAssertEqual(CullActionPlanner.keepers(items, decisions: decisions).map(\.name), ["A"])
        XCTAssertEqual(CullActionPlanner.rejects(items, decisions: [:]), [])
        XCTAssertEqual(CullActionPlanner.totalSize(CullActionPlanner.rejects(items, decisions: decisions)), 200)
    }

    func testCSVAndTextExport() {
        let items = build([scanned("D/A.JPG"), scanned("D/A.ORF"), scanned("D/B,1.JPG")])
        let decisions: [CullContentID: CullDecision] = [items[0].id: .keep, items[1].id: .reject]
        let csv = CullActionPlanner.csv(items: items, decisions: decisions, suggestions: [items[0].id: .best])
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines[0], "filename,decision,suggestion,shot,capture_time,path")
        XCTAssertTrue(lines[1].hasPrefix("A.JPG,keep,best,A,"))
        XCTAssertTrue(lines[2].hasPrefix("A.ORF,keep,best,A,"))
        XCTAssertTrue(lines[3].hasPrefix("\"B,1.JPG\",reject,,\"B,1\","))
        let text = CullActionPlanner.textList(items: items, decisions: decisions)
        XCTAssertTrue(text.contains("Keepers (2 files)\nA.JPG\nA.ORF"))
        XCTAssertTrue(text.contains("Rejects (1 files)\nB,1.JPG"))
    }

    func testCameraMapping() {
        XCTAssertEqual(CullActionPlanner.camera(forModel: "OM-3", files: []), .olympus)
        XCTAssertEqual(CullActionPlanner.camera(forModel: "OM-5", files: []), .om5)
        XCTAssertEqual(CullActionPlanner.camera(forModel: "RICOH GR IV", files: []), .ricoh)
        XCTAssertEqual(CullActionPlanner.camera(forModel: "ILCE-7CR", files: []), .sony)
        XCTAssertNil(CullActionPlanner.camera(forModel: "Unknown", files: []))
    }

    /// Real files in a temporary "card": only the rejected shot's files are deleted.
    func testFolderSourceDeletesOnlyGivenShotsInsideTheFolder() async throws {
        let card = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: card) }
        let dcim = card.appendingPathComponent("DCIM/100OMSYS", isDirectory: true)
        try FileManager.default.createDirectory(at: dcim, withIntermediateDirectories: true)
        for name in ["P1.JPG", "P1.ORF", "P2.JPG", "P3.JPG"] {
            try Data(repeating: 1, count: 10).write(to: dcim.appendingPathComponent(name))
        }
        let source = FileCullSource(folder: card, metadataCache: CullMetadataCache(directory: card.appendingPathComponent(".meta")))
        defer { source.close() }
        let items = try await source.loadItems { _ in }
        XCTAssertEqual(items.map(\.name).sorted(), ["P1", "P2", "P3"])
        let p1 = try XCTUnwrap(items.first { $0.name == "P1" })
        XCTAssertEqual(p1.files.count, 2)

        let decisions: [CullContentID: CullDecision] = [p1.id: .reject, items.first { $0.name == "P2" }!.id: .keep]
        let outcome = await source.delete(CullActionPlanner.rejects(items, decisions: decisions), allowingCardFiles: true)
        XCTAssertEqual(outcome.deletedItems, 1)
        XCTAssertEqual(outcome.deletedFiles, 2)
        XCTAssertEqual(outcome.freedBytes, 20)
        XCTAssertEqual(outcome.deletedIDs, [p1.id])
        let remaining = try FileManager.default.contentsOfDirectory(atPath: dcim.path).sorted()
        XCTAssertEqual(remaining, ["P2.JPG", "P3.JPG"])

        // A file outside the folder is refused.
        let outside = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: outside) }
        let stray = outside.appendingPathComponent("X.JPG")
        try Data([1]).write(to: stray)
        let strayRef = CullFileRef(url: stray, relativePath: "X.JPG", role: .jpeg, size: 1, modified: Date(),
                                   id: CullContentID(rawValue: "x"))
        let strayItem = CullItem(id: strayRef.id, name: "X", files: [strayRef], captureDate: nil)
        let refused = await source.delete([strayItem], allowingCardFiles: true)
        XCTAssertEqual(refused.deletedItems, 0)
        XCTAssertEqual(refused.failures.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stray.path))
    }

    func testReadOnlyErrorsAreExplained() {
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteVolumeReadOnlyError)
        XCTAssertTrue(CullFileErrors.describe(error).contains("read-only"))
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(EROFS))
        XCTAssertTrue(CullFileErrors.describe(posix).contains("read-only"))
    }
}
