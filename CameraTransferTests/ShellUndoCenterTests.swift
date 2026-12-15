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
        XCTAssertEqual(announced(), ["Changed value. Undo available.", "Undone: Changed value"])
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
        var committed = false
        center.post("Quick", commit: { committed = true }) {}
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertTrue(committed)
        XCTAssertNil(center.current)
    }

    func testHoldPausesTheTimer() async throws {
        let center = UndoCenter()
        center.announce = { _ in }
        center.duration = { 0.05 }
        center.post("Held") {}
        center.hold(true)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNotNil(center.current, "kept while held")
        center.hold(false)
        try await Task.sleep(nanoseconds: 300_000_000)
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
        XCTAssertEqual(held.restore(), 2)
        XCTAssertTrue(fm.fileExists(atPath: a.path) && fm.fileExists(atPath: b.path))

        let again = HeldDeletion.hold([a], documentsURL: documents, holdRoot: hold)
        again.commit()
        XCTAssertFalse(fm.fileExists(atPath: a.path))
        XCTAssertFalse(fm.fileExists(atPath: again.holdFolder.path))
        HeldDeletion.purgeLeftovers(holdRoot: hold)
        XCTAssertFalse(fm.fileExists(atPath: hold.path))
    }
}
