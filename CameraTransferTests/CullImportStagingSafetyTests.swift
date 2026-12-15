import XCTest
@testable import CameraTransfer

/// Audit M2: a new culling import never deletes the copies an earlier culling import left in its
/// staging folder (files Photos never confirmed; the card may have been erased since).
@MainActor
final class CullImportStagingSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cull-m2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func importer(journal: ImportJournal, staging: URL, documents: URL, cardFolder: URL) -> CullEngineImporter {
        let item = ImportItem(id: "B.JPG", filename: "B.JPG", relativePath: "B.JPG", kind: .photo, size: 3)
        let source = CullFilesImportSource(root: cardFolder, title: "Card B", units: [ImportUnit(items: [item])],
                                           urls: ["B.JPG": cardFolder.appendingPathComponent("B.JPG")])
        let engine = ImportEngine(source: source, destination: PhotosImportDestination(), journal: journal,
                                  log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")), stagingRoot: staging)
        return CullEngineImporter(engine: engine, documentsURL: documents)
    }

    func testNewCullingImportKeepsEarlierStagedCopies() throws {
        let fm = FileManager.default
        let journal = ImportJournal(directory: directory.appendingPathComponent("Journal", isDirectory: true))
        let staging = directory.appendingPathComponent("Staging", isDirectory: true)
        let documents = directory.appendingPathComponent("Documents", isDirectory: true)
        let card = directory.appendingPathComponent("CardB", isDirectory: true)
        try fm.createDirectory(at: card, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: card.appendingPathComponent("B.JPG"))

        // An earlier culling import (card A) left a keeper's verified copy staged: Photos never took it.
        let first = importer(journal: journal, staging: staging, documents: documents, cardFolder: card)
        let itemA = ImportItem(id: "A.ORF", filename: "A.ORF", relativePath: "A.ORF", kind: .raw, size: 4)
        let earlier = try first.engine.begin(units: [ImportUnit(items: [itemA])], options: CullEngineImporter.options())
        let earlierFolder = first.engine.stagingDirectory(for: earlier.header.sessionID).appendingPathComponent("0", isDirectory: true)
        try fm.createDirectory(at: earlierFolder, withIntermediateDirectories: true)
        try Data("only copy".utf8).write(to: earlierFolder.appendingPathComponent("A.ORF"))
        try Data([0]).write(to: earlierFolder.appendingPathComponent(".A2.ORF.part"))

        // A new culling import (card B) begins.
        let second = importer(journal: journal, staging: staging, documents: documents, cardFolder: card)
        try second.begin(units: [ImportUnit(items: [ImportItem(id: "B.JPG", filename: "B.JPG", relativePath: "B.JPG", kind: .photo, size: 3)])])

        XCTAssertEqual(second.recoveredFromEarlier, 1)
        let recovered = documents.appendingPathComponent(ImportStagingJanitor.recoveredFolderName, isDirectory: true)
        let kept = ImportStagingJanitor.completeFiles(in: recovered)
        XCTAssertEqual(kept.map(\.lastPathComponent), ["A.ORF"], "the earlier copy is kept, in Files")
        XCTAssertEqual(kept.first.flatMap { try? String(contentsOf: $0, encoding: .utf8) }, "only copy")
        let note = try XCTUnwrap(second.recoveredNote)
        XCTAssertTrue(note.contains("1 file"), note)
        XCTAssertTrue(note.contains("not deleted"), note)
        XCTAssertEqual(journal.sessionIDs().count, 1, "only the new session is recorded")
    }

    func testNothingLeftOverMeansNoNote() throws {
        let journal = ImportJournal(directory: directory.appendingPathComponent("Journal", isDirectory: true))
        let staging = directory.appendingPathComponent("Staging", isDirectory: true)
        let documents = directory.appendingPathComponent("Documents", isDirectory: true)
        let retired = CullEngineImporter.retireEarlierSessions(journal: journal, stagingRoot: staging, documents: documents)
        XCTAssertEqual(retired.recovered, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: documents.appendingPathComponent(ImportStagingJanitor.recoveredFolderName).path))
    }
}
