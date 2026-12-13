import XCTest
@testable import CameraTransfer

final class CardImportTests: XCTestCase {

    private func file(_ path: String, size: Int64 = 100, modified: TimeInterval = 1_700_000_000) -> CardFile {
        CardFile(url: URL(fileURLWithPath: "/card/" + path),
                 relativePath: path,
                 kind: CardFileKind.classify(path),
                 size: size,
                 modified: Date(timeIntervalSince1970: modified))
    }

    func testClassificationIncludingDJISidecars() {
        XCTAssertEqual(CardFileKind.classify("DJI_0001.JPG"), .photo)
        XCTAssertEqual(CardFileKind.classify("x.heic"), .photo)
        XCTAssertEqual(CardFileKind.classify("DSC1.HIF"), .photo)
        XCTAssertEqual(CardFileKind.classify("DJI_0001.DNG"), .raw)
        XCTAssertEqual(CardFileKind.classify("P1.ORF"), .raw)
        XCTAssertEqual(CardFileKind.classify("DJI_0002.MP4"), .video)
        XCTAssertEqual(CardFileKind.classify("C0001.mov"), .video)
        for name in ["DJI_0002.LRF", "DJI_0002.THM", "DJI_0002.SRT", "DJI_0002.AAC", "DJI_0002.WAV"] {
            XCTAssertEqual(CardFileKind.classify(name), .sidecar, name)
        }
        XCTAssertEqual(CardFileKind.classify("MISC.TXT"), .other)
    }

    func testRelativePathStartsAtDCIM() {
        let root = URL(fileURLWithPath: "/Volumes/CARD")
        XCTAssertEqual(CardImport.relativePath(of: root.appendingPathComponent("DCIM/100MEDIA/DJI_0001.JPG"), root: root),
                       "DCIM/100MEDIA/DJI_0001.JPG")
        let dcim = root.appendingPathComponent("DCIM")
        XCTAssertEqual(CardImport.relativePath(of: dcim.appendingPathComponent("100MEDIA/DJI_0001.JPG"), root: dcim),
                       "DCIM/100MEDIA/DJI_0001.JPG", "picking DCIM gives the same key as picking the card")
        XCTAssertEqual(CardImport.relativePath(of: root.appendingPathComponent("X/a.jpg"), root: root), "X/a.jpg")
    }

    func testNewFileDetectionUsesPathSizeAndDate() {
        let original = file("DCIM/100MEDIA/DJI_0001.MP4", size: 5_000_000_000)
        let imported: Set<String> = [original.importKey]
        XCTAssertTrue(imported.contains(file("DCIM/100MEDIA/DJI_0001.MP4", size: 5_000_000_000).importKey))
        XCTAssertTrue(imported.contains(file("dcim/100media/dji_0001.mp4", size: 5_000_000_000).importKey), "case-insensitive (FAT)")
        XCTAssertFalse(imported.contains(file("DCIM/100MEDIA/DJI_0001.MP4", size: 5_000_000_001).importKey))
        XCTAssertFalse(imported.contains(file("DCIM/100MEDIA/DJI_0001.MP4", size: 5_000_000_000, modified: 1_700_000_100).importKey))
        XCTAssertTrue(imported.contains(file("DCIM/100MEDIA/DJI_0001.MP4", size: 5_000_000_000, modified: 1_700_000_000.7).importKey))
    }

    func testHistoryPersists() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let history = CardImportHistory(camera: .djiAction6, directory: dir)
        history.markImported(["a", "b"])
        XCTAssertEqual(CardImportHistory(camera: .djiAction6, directory: dir).importedKeys(), ["a", "b"])
        XCTAssertTrue(CardImportHistory(camera: .om5, directory: dir).importedKeys().isEmpty)
        history.reset()
        XCTAssertTrue(CardImportHistory(camera: .djiAction6, directory: dir).importedKeys().isEmpty)
    }

    func testScannerSkipsSidecarsHiddenAndJunk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("card-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["DCIM/DJI_001/DJI_0001.MP4", "DCIM/DJI_001/DJI_0001.LRF", "DCIM/DJI_001/DJI_0002.JPG",
                     "DCIM/DJI_001/DJI_0002.DNG", "DCIM/DJI_001/._DJI_0002.JPG", "DCIM/DJI_001/.hidden.JPG",
                     "MISC/info.txt", "DCIM/DJI_001/DJI_0003.SRT"] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("abc".utf8).write(to: url)
        }
        let result = try CardScanner.scan(root: root)
        XCTAssertEqual(result.files.map(\.relativePath),
                       ["DCIM/DJI_001/DJI_0001.MP4", "DCIM/DJI_001/DJI_0002.DNG", "DCIM/DJI_001/DJI_0002.JPG"])
        XCTAssertEqual(result.files.first?.size, 3)
        XCTAssertEqual(result.ignored, 3, ".LRF, .SRT and the text file (dot files are skipped as hidden)")
    }

}
