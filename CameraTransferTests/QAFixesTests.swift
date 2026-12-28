import XCTest
@testable import CameraTransfer

/// Fixes for the findings of the deep QA run (synthetic data only).
final class QAFixesTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qafixes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Import history keeps readable entries

    private func entry(_ id: String, ended: TimeInterval) -> ImportHistoryEntry {
        ImportHistoryEntry(id: id, sourceName: "Sample Card", startedAt: Date(timeIntervalSince1970: ended - 60),
                           endedAt: Date(timeIntervalSince1970: ended), outcome: .finished, destination: "Photos library",
                           imported: 10, alreadyImported: 0, notImported: 0, remaining: 0, cause: nil, problems: [])
    }

    private func writeHistory(_ url: URL, entries: [ImportHistoryEntry], breaking index: Int) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var objects = try JSONSerialization.jsonObject(with: encoder.encode(entries)) as? [[String: Any]] ?? []
        objects[index]["outcome"] = "someOutcomeOfANewerBuild"
        try JSONSerialization.data(withJSONObject: objects).write(to: url)
    }

    func testOneUnreadableHistoryEntryDoesNotHideTheOthers() throws {
        let url = directory.appendingPathComponent("import-history.json")
        try writeHistory(url, entries: [entry("a", ended: 1_765_000_600), entry("b", ended: 1_765_000_500), entry("c", ended: 1_765_000_400)],
                         breaking: 1)
        let store = ImportHistoryStore(fileURL: url)
        XCTAssertEqual(store.entries().map(\.id), ["a", "c"])
        XCTAssertEqual(store.unreadableCount(), 1)
        XCTAssertEqual(HistoryTimeline.unreadableNote(1), "1 entry could not be read")
        XCTAssertEqual(HistoryTimeline.unreadableNote(3), "3 entries could not be read")
        XCTAssertNil(HistoryTimeline.unreadableNote(0))
    }

    func testRecordingKeepsTheUnreadableEntryInTheFile() throws {
        let url = directory.appendingPathComponent("import-history.json")
        try writeHistory(url, entries: [entry("a", ended: 1_765_000_600), entry("b", ended: 1_765_000_500)], breaking: 1)
        let store = ImportHistoryStore(fileURL: url)
        store.record(entry("new", ended: 1_765_000_700))
        XCTAssertEqual(store.entries().map(\.id), ["new", "a"])
        XCTAssertEqual(store.unreadableCount(), 1, "the damaged entry is still in the file")
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]] ?? []
        XCTAssertEqual(raw.count, 3)
        XCTAssertTrue(raw.contains { ($0["outcome"] as? String) == "someOutcomeOfANewerBuild" })
    }

    func testAFileThatIsNotAListIsMovedAsideNotOverwritten() throws {
        let url = directory.appendingPathComponent("import-history.json")
        try Data("not json at all".utf8).write(to: url)
        let store = ImportHistoryStore(fileURL: url)
        XCTAssertEqual(store.entries(), [])
        store.record(entry("a", ended: 1_765_000_600))
        XCTAssertEqual(store.entries().map(\.id), ["a"])
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let aside = try XCTUnwrap(names.first { $0.contains("unreadable") })
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(aside), encoding: .utf8), "not json at all")
    }

    // MARK: Video export: temporary name, launch cleanup

    func testLeftoverPartialExportsAreRemovedAndFinishedOnesKept() throws {
        let exports = directory.appendingPathComponent("Exports", isDirectory: true)
        let run1 = exports.appendingPathComponent("run1", isDirectory: true)
        let run2 = exports.appendingPathComponent("run2", isDirectory: true)
        for folder in [run1, run2] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let finished = run1.appendingPathComponent("Done.mov")
        let partialOfFinishedName = EditorExportFiles.partialURL(for: run2.appendingPathComponent("Cut Short.mov"))
        try Data([1]).write(to: finished)
        try Data([2]).write(to: partialOfFinishedName)
        let outside = directory.appendingPathComponent("Other.mov.partial")
        try Data([3]).write(to: outside)
        XCTAssertEqual(partialOfFinishedName.lastPathComponent, "Cut Short.mov.partial")

        XCTAssertEqual(EditorExportFiles.removeLeftoverPartials(in: exports), 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: finished.path), "a finished export stays")
        XCTAssertFalse(FileManager.default.fileExists(atPath: partialOfFinishedName.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: run2.path), "the emptied folder goes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: run1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path), "nothing outside the export folder is touched")
        XCTAssertEqual(EditorExportFiles.removeLeftoverPartials(in: exports), 0)
    }

    // MARK: Card paths stay inside the card

    func testRecordedCardPathsNeverLeaveTheCardRoot() {
        let root = URL(fileURLWithPath: "/private/var/mobile/QA/CARD", isDirectory: true)
        for path in ["DCIM/../../outside.txt", "../x", "DCIM/./100/../../../etc", "/DCIM/100/P1.JPG", "/etc/passwd"] {
            XCTAssertNil(CardImport.url(forRelativePath: path, root: root), path)
        }
        XCTAssertEqual(CardImport.url(forRelativePath: "DCIM/100OMSYS/P1.ORF", root: root)?.path,
                       "/private/var/mobile/QA/CARD/DCIM/100OMSYS/P1.ORF")
        let inside = CardImport.url(forRelativePath: "DCIM/100/../101/P2.JPG", root: root)
        XCTAssertEqual(inside?.lastPathComponent, "P2.JPG", "a \"..\" that stays inside the card is fine")
        XCTAssertNotNil(CardImport.url(forRelativePath: "~backup.JPG", root: root))
        let dcim = URL(fileURLWithPath: "/private/var/mobile/QA/CARD/DCIM", isDirectory: true)
        XCTAssertEqual(CardImport.url(forRelativePath: "DCIM/100OMSYS/P1.ORF", root: dcim)?.path,
                       "/private/var/mobile/QA/CARD/DCIM/100OMSYS/P1.ORF")
        XCTAssertNil(CardImport.url(forRelativePath: "DCIM/../../x", root: dcim))
    }

    // MARK: History headline counts the pairs whose RAW check is pending

    func testHeadlineCountsPairsWaitingForTheRAWCheck() {
        var summary = ImportRunSummary()
        summary.imported = 1
        summary.importedFiles = 2
        summary.importedPairs = 1
        summary.rawCheckPending = 2_999
        let header = ImportSessionState.Header(sessionID: "s3000", sourceID: "card", sourceName: "Sample Card", options: ImportOptions(),
                                               units: [["x"]], unitNames: ["X.JPG"], startedAt: Date())
        let entry = ImportHistoryEntry(state: ImportSessionState(header: header), summary: summary, destination: "Photos library")
        XCTAssertEqual(entry.imported, 3_000)
        XCTAssertEqual(entry.headline, "Imported \(3_000.formatted()) items")
        XCTAssertEqual(entry.countsLine, "3,000 items (6,000 files: 3,000 RAW+JPEG pairs)")
    }
}
