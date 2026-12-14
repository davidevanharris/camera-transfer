import XCTest
@testable import CameraTransfer

/// Regression (deep-test finding): when the card folder disappeared mid-import, every remaining file
/// failed as "couldn't read the file" and the import ended "with problems" and nothing to resume.
/// The folder source now reports the card as not connected, which stops card reading after three
/// files and leaves the rest to do.
final class FolderSourceRemovalTests: XCTestCase {
    func testCopyAfterTheFolderIsGoneSaysNotConnected() async throws {
        let card = FileManager.default.temporaryDirectory.appendingPathComponent("card-\(UUID().uuidString)", isDirectory: true)
        let folder = card.appendingPathComponent("DCIM/100TEST", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 100).write(to: folder.appendingPathComponent("IMG_0001.JPG"))
        let source = FolderImportSource(root: card)
        let items = try await source.listItems(progress: { _ in })
        let item = try XCTUnwrap(items.first)
        try FileManager.default.removeItem(at: card)
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("copy-\(UUID().uuidString).jpg")
        do {
            try await source.copyOriginal(item, to: target, progress: { _ in })
            XCTFail("the copy must fail")
        } catch let error as ImportSourceError {
            guard case .notAvailable = error else { return XCTFail("expected notAvailable, got \(error)") }
            XCTAssertEqual(ImportFailureClassifier.classify(error, phase: .copying, file: item.relativePath), .sourceDisconnected)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testAMissingFileOnAPresentCardIsStillAReadError() async throws {
        let card = FileManager.default.temporaryDirectory.appendingPathComponent("card-\(UUID().uuidString)", isDirectory: true)
        let folder = card.appendingPathComponent("DCIM/100TEST", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("IMG_0002.JPG")
        try Data(repeating: 2, count: 100).write(to: file)
        defer { try? FileManager.default.removeItem(at: card) }
        let source = FolderImportSource(root: card)
        let listed = try await source.listItems(progress: { _ in })
        let item = try XCTUnwrap(listed.first)
        try FileManager.default.removeItem(at: file)
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("copy-\(UUID().uuidString).jpg")
        do {
            try await source.copyOriginal(item, to: target, progress: { _ in })
            XCTFail("the copy must fail")
        } catch {
            XCTAssertNotEqual(ImportFailureClassifier.classify(error, phase: .copying, file: item.relativePath), .sourceDisconnected)
        }
    }
}
