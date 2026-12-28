import XCTest
@testable import CameraTransfer

@MainActor
final class ShellUndoCenterTests: XCTestCase {
    private func makeCenter() -> (UndoCenter, () -> [String]) {
        let center = UndoCenter()
        var announced: [String] = []
        center.announce = { announced.append($0) }
        center.duration = { 0 }  // no timer: tests call expire()
        return (center, { announced })
    }

    func testUndoReversesAndAnnounces() {
        let (center, announced) = makeCenter()
        var value = 1
        var committed = false
        value = 2
        center.post("Changed value", commit: { committed = true }) { value = 1 }
        XCTAssertEqual(center.current?.title, "Changed value")
        center.undoCurrent()
        XCTAssertEqual(value, 1)
        XCTAssertNil(center.current)
        XCTAssertFalse(committed, "an undone action is never committed")
        XCTAssertEqual(announced(), ["Changed value. Undo available.", "Undone"])
    }

    func testExpiryAndReplacementCommit() {
        let (center, _) = makeCenter()
        var commits: [String] = []
        center.post("First", commit: { commits.append("First") }) {}
        center.post("Second", commit: { commits.append("Second") }) {}
        XCTAssertEqual(commits, ["First"], "a new action commits the previous one")
        center.expire()
        XCTAssertEqual(commits, ["First", "Second"])
        XCTAssertNil(center.current)
        center.undoCurrent()
        XCTAssertEqual(commits, ["First", "Second"], "nothing left to undo")
    }

    func testTimerExpiresAfterDuration() async throws {
        let center = UndoCenter()
        center.announce = { _ in }
        center.duration = { 0.05 }
        var waited: [TimeInterval] = []
        center.wait = { waited.append($0) }   // no real time: the countdown ends as soon as it runs
        var committed = false
        center.post("Quick", commit: { committed = true }) {}
        XCTAssertFalse(committed, "not before the countdown")
        await center.countdown?.value
        XCTAssertEqual(waited, [0.05], "it waits the duration")
        XCTAssertTrue(committed)
        XCTAssertNil(center.current)
    }

    func testHoldPausesTheTimer() async throws {
        let center = UndoCenter()
        center.announce = { _ in }
        center.duration = { 0.05 }
        center.wait = { _ in }
        center.post("Held") {}
        let first = center.countdown
        center.hold(true)
        await first?.value   // the countdown ran out while held
        XCTAssertNotNil(center.current, "kept while held")
        center.hold(false)
        await center.countdown?.value
        XCTAssertNil(center.current)
    }

    func testHeldDeletionRestoresAndCommits() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString)", isDirectory: true)
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let hold = root.appendingPathComponent("Hold", isDirectory: true)
        let folder = documents.appendingPathComponent("Camera", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let a = folder.appendingPathComponent("A.JPG")
        let b = folder.appendingPathComponent("B.JPG")
        let outside = root.appendingPathComponent("outside.JPG")
        for url in [a, b, outside] { try Data("x".utf8).write(to: url) }

        let held = HeldDeletion.hold([a, b, outside], documentsURL: documents, holdRoot: hold)
        XCTAssertEqual(held.heldCount, 2)
        XCTAssertEqual(held.failures, 1, "files outside Documents are never touched")
        XCTAssertTrue(fm.fileExists(atPath: outside.path))
        XCTAssertFalse(fm.fileExists(atPath: a.path))
        XCTAssertEqual(held.restore().restored, 2)
        XCTAssertFalse(fm.fileExists(atPath: held.holdFolder.path), "an emptied hold folder goes")
        XCTAssertTrue(fm.fileExists(atPath: a.path) && fm.fileExists(atPath: b.path))

        let again = HeldDeletion.hold([a], documentsURL: documents, holdRoot: hold)
        again.commit()
        XCTAssertFalse(fm.fileExists(atPath: a.path))
        XCTAssertFalse(fm.fileExists(atPath: again.holdFolder.path))
        HeldDeletion.purgeLeftovers(holdRoot: hold, documentsURL: documents, log: { _ in })
        XCTAssertEqual(HeldDeletion.heldFiles(in: hold), [])
    }

    // MARK: Audit M1: Undo never loses the file it brings back

    private func makeDocuments() throws -> (root: URL, documents: URL, hold: URL, folder: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("held-m1-\(UUID().uuidString)", isDirectory: true)
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let hold = root.appendingPathComponent("Hold", isDirectory: true)
        let folder = documents.appendingPathComponent("Sony", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return (root, documents, hold, folder)
    }

    private func text(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    func testUndoWhenOriginalPathIsTakenRestoresUnderFreeName() throws {
        let fm = FileManager.default
        let (root, documents, hold, folder) = try makeDocuments()
        defer { try? fm.removeItem(at: root) }
        let original = folder.appendingPathComponent("DSC01234.JPG")
        try Data("deleted original".utf8).write(to: original)
        let held = HeldDeletion.hold([original], documentsURL: documents, holdRoot: hold)
        XCTAssertEqual(held.heldCount, 1)
        // A new upload with the same name lands during the Undo window.
        try Data("new arrival".utf8).write(to: original)

        let result = held.restore()
        XCTAssertEqual(result.restoredInPlace, 0)
        XCTAssertEqual(result.restoredElsewhere.count, 1)
        XCTAssertEqual(result.stillHeld, 0)
        XCTAssertEqual(text(original), "new arrival", "the file at the original path is never replaced")
        let back = try XCTUnwrap(result.restoredElsewhere.first?.now)
        XCTAssertEqual(back.lastPathComponent, "DSC01234-2.JPG")
        XCTAssertEqual(text(back), "deleted original")
        XCTAssertFalse(result.message.hasPrefix("Undone"), result.message)
        XCTAssertTrue(result.message.contains("DSC01234-2.JPG"), result.message)
        XCTAssertFalse(fm.fileExists(atPath: held.holdFolder.path))
    }

    func testUndoFallsBackToRecoveredFolderAndNeverRemovesUnrestoredFiles() throws {
        let fm = FileManager.default
        let (root, documents, hold, folder) = try makeDocuments()
        defer { try? fm.removeItem(at: root) }
        let original = folder.appendingPathComponent("A.JPG")
        try Data("only copy".utf8).write(to: original)
        let held = HeldDeletion.hold([original], documentsURL: documents, holdRoot: hold)
        // The original folder can no longer hold files (a file now has its name), and neither can
        // "Recovered deletions": nothing can be put back.
        try fm.removeItem(at: folder)
        try Data("blocker".utf8).write(to: folder)
        let recovered = documents.appendingPathComponent(HeldDeletion.recoveredFolderName)
        try Data("blocker".utf8).write(to: recovered)

        let result = held.restore()
        XCTAssertEqual(result.stillHeld, 1)
        XCTAssertFalse(result.isComplete)
        XCTAssertFalse(result.message.contains("Undone"), result.message)
        XCTAssertEqual(HeldDeletion.heldFiles(in: held.holdFolder).count, 1, "the held file is kept")
        XCTAssertTrue(fm.fileExists(atPath: held.holdFolder.appendingPathComponent(HeldDeletion.undoRequestedMarker).path))

        // A later launch never removes it; while nothing can take it, it stays held.
        var report = HeldDeletion.purgeLeftovers(holdRoot: hold, documentsURL: documents, runID: "later-run", log: { _ in })
        XCTAssertEqual(report.removedFiles, 0)
        XCTAssertEqual(report.stillKeptFiles, 1)
        XCTAssertEqual(HeldDeletion.heldFiles(in: held.holdFolder).count, 1)

        // Once "Recovered deletions" can be used, the file goes there.
        try fm.removeItem(at: recovered)
        var lines: [String] = []
        report = HeldDeletion.purgeLeftovers(holdRoot: hold, documentsURL: documents, runID: "later-run", log: { lines.append($0) })
        XCTAssertEqual(report.recoveredFiles, 1)
        XCTAssertEqual(report.removedFiles, 0)
        XCTAssertEqual(lines.count, 1)
        let files = HeldDeletion.heldFiles(in: recovered)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files.first.flatMap(text), "only copy")
        XCTAssertFalse(fm.fileExists(atPath: held.holdFolder.path))
    }

    func testPurgeRemovesOnlyHoldsOfEarlierRunsAndLogsCounts() throws {
        let fm = FileManager.default
        let (root, documents, hold, folder) = try makeDocuments()
        defer { try? fm.removeItem(at: root) }
        let a = folder.appendingPathComponent("A.JPG")
        let b = folder.appendingPathComponent("B.JPG")
        for url in [a, b] { try Data("x".utf8).write(to: url) }
        // A hold of this run: its Undo offer may still be showing.
        let current = HeldDeletion.hold([a], documentsURL: documents, holdRoot: hold)
        // A hold left by an earlier run.
        let earlier = HeldDeletion.hold([b], documentsURL: documents, holdRoot: hold)
        try "an-earlier-run".write(to: earlier.holdFolder.appendingPathComponent(HeldDeletion.runMarker),
                                   atomically: true, encoding: .utf8)
        // A hold from an older version (no run marker).
        let legacy = hold.appendingPathComponent("legacy", isDirectory: true)
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("y".utf8).write(to: legacy.appendingPathComponent("C.JPG"))

        var lines: [String] = []
        let report = HeldDeletion.purgeLeftovers(holdRoot: hold, documentsURL: documents, log: { lines.append($0) })
        XCTAssertEqual(report.keptFromThisRun, 1)
        XCTAssertEqual(report.removedHolds, 2)
        XCTAssertEqual(report.removedFiles, 2)
        XCTAssertTrue(fm.fileExists(atPath: current.holdFolder.path), "this run's hold is kept")
        XCTAssertFalse(fm.fileExists(atPath: earlier.holdFolder.path))
        XCTAssertFalse(fm.fileExists(atPath: legacy.path))
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("removed 2 held file(s) from 2 deletion(s)"), lines[0])
        XCTAssertTrue(lines[0].contains("kept 1 deletion(s) of this run"), lines[0])
        XCTAssertEqual(current.restore().restoredInPlace, 1)
    }

    func testOutcomeReportingUndoDoesNotSayUndoneInAdvance() {
        let (center, announced) = makeCenter()
        var undone = false
        center.postReportingOutcome("Deleted 1 item") { undone = true }
        center.undoCurrent()
        XCTAssertTrue(undone)
        XCTAssertEqual(announced(), ["Deleted 1 item. Undo available."], "no \"Undone\" before the files are back")
        center.reportUndoOutcome("1 item is back. 1 came back under a new name.")
        XCTAssertEqual(announced().last, "1 item is back. 1 came back under a new name.")
        XCTAssertEqual(center.lastUndoneTitle, "1 item is back. 1 came back under a new name.")
    }

    /// The outcome note is drawn where the offer was, so it reserves the same bottom room (it covered a
    /// screen's bottom buttons when only the offer did).
    func testOutcomeNoteReservesBottomRoom() {
        let (center, _) = makeCenter()
        center.outcomeNoteDuration = 0
        XCTAssertFalse(center.reservesBottomRoom)
        center.postReportingOutcome("Deleted 1 item") {}
        XCTAssertTrue(center.reservesBottomRoom)
        center.undoCurrent()
        center.reportUndoOutcome("1 item is back.")
        XCTAssertNil(center.current)
        XCTAssertNotNil(center.outcomeNote)
        XCTAssertTrue(center.reservesBottomRoom, "the note needs the room the offer had")
        center.clearOutcomeNote()
        XCTAssertFalse(center.reservesBottomRoom)
    }
}
