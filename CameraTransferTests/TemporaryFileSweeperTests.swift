import XCTest
@testable import CameraTransfer

/// Real files in a test folder (never the app's own temporary folder).
final class TemporaryFileSweeperTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("TemporaryFileSweeperTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    @discardableResult
    private func file(_ path: String, bytes: Int = 1000) throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func exists(_ path: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(path).path) }

    /// Everything here was made before "this run" began (a launch time in the future).
    private var afterEverything: Date { Date().addingTimeInterval(60) }
    /// "This run" began before everything here was made.
    private var beforeEverything: Date { Date().addingTimeInterval(-60) }

    func testLeftoversOfAnEarlierRunAreRemoved() throws {
        let job = "CullImport-\(UUID().uuidString)"
        try file("\(job)/0/IMG_0001.JPG", bytes: 200_000)
        try file("RawPairing-\(UUID().uuidString)/3/DSC_0003.NEF")
        try file("EditorPicked-\(UUID().uuidString)/clip.mov")
        try file("Composite-\(UUID().uuidString)/Composite.jpg")
        try file("missing-\(UUID().uuidString)/Missing photos.txt")
        try file("Share-\(UUID().uuidString)/IMG_1.HEIC")
        try file("AnimalDetectorRFDETR_\(UUID().uuidString).mlmodelc/model.mil", bytes: 50_000)
        try file("BioCLIP2Image-int8.mlmodelc/weights/weight.bin")
        try file("\(UUID().uuidString).mov")
        try file("Cull decisions Card.csv")
        let report = TemporaryFileSweeper.sweep(folder: root, madeBefore: afterEverything)
        XCTAssertEqual(report.removedItems, 10)
        XCTAssertGreaterThanOrEqual(report.removedBytes, 250_000)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), [])
    }

    func testSharedFoldersLoseTheirOldContentsButStay() throws {
        for name in TemporaryFileSweeper.sharedFolders {
            try file("\(name)/\(UUID().uuidString)/file.bin")
        }
        try file("ImportShare/\(UUID().uuidString)/DSC_0001.ARW", bytes: 30_000)
        let report = TemporaryFileSweeper.sweep(folder: root, madeBefore: afterEverything)
        // Copies of photos from a card are never swept: they may be the only copy left.
        XCTAssertFalse(TemporaryFileSweeper.sharedFolders.contains("ImportShare"))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("ImportShare").path).count, 1)
        XCTAssertEqual(report.removedItems, TemporaryFileSweeper.sharedFolders.count)
        for name in TemporaryFileSweeper.sharedFolders {
            XCTAssertTrue(exists(name), name)
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.appendingPathComponent(name).path), [], name)
        }
    }

    func testThisRunsFilesStay() throws {
        try file("CullImport-\(UUID().uuidString)/0/IMG_0001.JPG")
        try file("ClipsToShare/\(UUID().uuidString)/clip.mov")
        try file("Species.mlmodelc/model.mil")
        let report = TemporaryFileSweeper.sweep(folder: root, madeBefore: beforeEverything)
        XCTAssertEqual(report.removedItems, 0)
        XCTAssertEqual(report.keptFromThisRun, 3)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("ClipsToShare").path).count, 1)
    }

    /// A file copied in this run keeps the old contents date of its original: still this run's.
    func testACopiedFileWithAnOldDateFromThisRunStays() throws {
        let url = try file("Photo Edit Pair Files/\(UUID().uuidString)/DSC_0001.ARW")
        let old = Date(timeIntervalSince1970: 1_500_000_000)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: url.deletingLastPathComponent().path)
        let report = TemporaryFileSweeper.sweep(folder: root, madeBefore: beforeEverything)
        XCTAssertEqual(report.removedItems, 0)
        XCTAssertTrue(fm.fileExists(atPath: url.path))
    }

    /// One old job and one of this run in the same folder: only the old one goes.
    func testOnlyTheOldJobInASharedFolderGoes() throws {
        let old = try file("QuickShare/\(UUID().uuidString)/a.jpg")
        let cutoff = Date().addingTimeInterval(1.5)
        Thread.sleep(forTimeInterval: 2)
        let current = try file("QuickShare/\(UUID().uuidString)/b.jpg")
        let report = TemporaryFileSweeper.sweep(folder: root, madeBefore: cutoff)
        XCTAssertEqual(report.removedItems, 1)
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        XCTAssertTrue(fm.fileExists(atPath: current.path))
    }

    func testNamesTheAppDoesNotMakeAreNeverTouched() throws {
        try file("ImportStaging/session/IMG_0001.JPG")
        try file("SubjectDetector/animalModel/x/Model.mlmodelc/model.mil")
        try file("LearnSample-store/data.json")
        try file("Documents/photo.jpg")
        try file("notes.txt")
        try file("clip.mov")
        try file("Shared/file.bin")
        try file("CullImport.txt")
        let report = TemporaryFileSweeper.sweep(folder: root, madeBefore: afterEverything)
        XCTAssertEqual(report.removedItems, 0)
        for path in ["ImportStaging/session/IMG_0001.JPG", "SubjectDetector/animalModel/x/Model.mlmodelc/model.mil",
                     "LearnSample-store/data.json", "Documents/photo.jpg", "notes.txt", "clip.mov", "Shared/file.bin",
                     "CullImport.txt"] {
            XCTAssertTrue(exists(path), path)
        }
    }

    func testAMissingFolderIsFine() {
        let report = TemporaryFileSweeper.sweep(folder: root.appendingPathComponent("absent"), madeBefore: afterEverything)
        XCTAssertEqual(report, TemporaryFileSweeper.Report())
    }
}
