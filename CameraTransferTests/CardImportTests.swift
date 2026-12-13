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

    func testSummary() {
        let files = [file("DCIM/a.JPG", size: 10), file("DCIM/b.JPG", size: 20), file("DCIM/c.MP4", size: 1000)]
        let summary = CardImport.summarize(files, imported: [files[0].importKey])
        XCTAssertEqual(summary[.photo], CardKindSummary(count: 2, bytes: 30, newCount: 1, newBytes: 20))
        XCTAssertEqual(summary[.video], CardKindSummary(count: 1, bytes: 1000, newCount: 1, newBytes: 1000))
        XCTAssertNil(summary[.raw])
    }

    func testPlanDefaultsPairRAWAndSkipVideos() {
        let files = [file("DCIM/100/DJI_1.JPG"), file("DCIM/100/DJI_1.DNG"), file("DCIM/100/DJI_2.DNG"),
                     file("DCIM/100/DJI_3.MP4"), file("DCIM/100/DJI_4.HEIC"), file("DCIM/100/DJI_4.DNG")]
        let items = CardImport.plan(files: files, options: CardImportOptions(), imported: [])
        XCTAssertEqual(items.map { $0.files.map(\.filename) }, [["DJI_1.JPG", "DJI_1.DNG"], ["DJI_2.DNG"], ["DJI_4.DNG"], ["DJI_4.HEIC"]])
    }

    func testPlanOptions() {
        let files = [file("DCIM/1.JPG"), file("DCIM/1.ORF"), file("DCIM/1.ORI"), file("DCIM/2.MP4", size: 9_000)]
        let noRAW = CardImport.plan(files: files, options: CardImportOptions(importRAW: false), imported: [])
        XCTAssertEqual(noRAW.map(\.name), ["1.JPG"])
        let rawOnly = CardImport.plan(files: files, options: CardImportOptions(addPhotos: false), imported: [])
        XCTAssertEqual(rawOnly.map(\.name), ["1.ORF", "1.ORI"])
        let all = CardImport.plan(files: files, options: CardImportOptions(addVideos: true), imported: [])
        XCTAssertEqual(all.map { $0.files.map(\.filename) }, [["1.JPG", "1.ORF"], ["1.ORI"], ["2.MP4"]], "ORF preferred over ORI")
        XCTAssertTrue(all[2].isVideo)
        XCTAssertEqual(CardImport.totalSize(all), 9_300)
        let onlyNew = CardImport.plan(files: files, options: CardImportOptions(addVideos: true), imported: [files[3].importKey])
        XCTAssertFalse(onlyNew.contains { $0.isVideo })
        let everything = CardImport.plan(files: files, options: CardImportOptions(addVideos: true, onlyNew: false), imported: [files[3].importKey])
        XCTAssertTrue(everything.contains { $0.isVideo })
    }

    func testOptionsPersistPerCameraAndDecodeTolerantly() throws {
        let defaults = UserDefaults(suiteName: "CardImportTests-\(UUID().uuidString)")!
        XCTAssertEqual(CardImportOptions.load(for: .djiAction6, defaults: defaults), CardImportOptions())
        CardImportOptions(addVideos: true, keepCopy: true).save(for: .djiAction6, defaults: defaults)
        XCTAssertTrue(CardImportOptions.load(for: .djiAction6, defaults: defaults).addVideos)
        XCTAssertFalse(CardImportOptions.load(for: .om5, defaults: defaults).addVideos)
        let partial = try JSONDecoder().decode(CardImportOptions.self, from: Data(#"{"addVideos": true}"#.utf8))
        XCTAssertEqual(partial, CardImportOptions(addVideos: true))
        let defaultsValue = CardImportOptions()
        XCTAssertTrue(defaultsValue.addPhotos && defaultsValue.importRAW && defaultsValue.onlyNew)
        XCTAssertFalse(defaultsValue.addVideos || defaultsValue.keepCopy)
    }

    func testFreeSpaceDecision() {
        let gb: Int64 = 1024 * 1024 * 1024
        XCTAssertEqual(FreeSpacePolicy.required(size: 4 * gb, addsToPhotos: true), 8 * gb + FreeSpacePolicy.margin)
        XCTAssertEqual(FreeSpacePolicy.required(size: 4 * gb, addsToPhotos: false), 4 * gb + FreeSpacePolicy.margin)
        XCTAssertTrue(FreeSpacePolicy.hasRoom(size: 4 * gb, freeBytes: 9 * gb, addsToPhotos: true))
        XCTAssertFalse(FreeSpacePolicy.hasRoom(size: 4 * gb, freeBytes: 8 * gb, addsToPhotos: true))
        XCTAssertTrue(FreeSpacePolicy.hasRoom(size: 4 * gb, freeBytes: nil, addsToPhotos: true))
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

    func testResultSummaryLine() {
        var result = CardImportResult()
        XCTAssertEqual(result.summaryLine, "Nothing added to Photos.")
        result.photosAdded = 2
        result.rawPairsAdded = 1
        result.videosAdded = 1
        result.skippedForSpace = ["x"]
        XCTAssertEqual(result.summaryLine, "Added 2 photos, 1 RAW+JPEG, 1 video to Photos; 1 skipped (not enough space).")
        XCTAssertEqual(result.addedTotal, 4)
    }
}
