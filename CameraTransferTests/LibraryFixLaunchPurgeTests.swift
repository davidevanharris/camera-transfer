import XCTest
@testable import CameraTransfer

/// Audit 13: the launch purge runs beside the app; a hold made after it started is never removed, even
/// before its run marker is written. Holds of earlier runs are removed as before.
final class HeldDeletionLaunchPurgeTests: XCTestCase {
    func testFolderMadeAfterThePurgeStartedIsLeftAlone() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("purge-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let documents = base.appendingPathComponent("Documents", isDirectory: true)
        let hold = base.appendingPathComponent("Holds", isDirectory: true)
        try fm.createDirectory(at: documents, withIntermediateDirectories: true)
        // An earlier run's hold, made before this launch.
        let old = documents.appendingPathComponent("old.jpg")
        try Data("old".utf8).write(to: old)
        let earlier = HeldDeletion.hold([old], documentsURL: documents, holdRoot: hold)
        try fm.setAttributes([.creationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: earlier.holdFolder.path)
        // This run's hold, caught before its marker exists.
        let launched = Date(timeIntervalSinceNow: -1)
        let fresh = hold.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: fresh.appendingPathComponent("new.jpg"))

        let report = HeldDeletion.purgeLeftovers(holdRoot: hold, documentsURL: documents, runID: "this-run",
                                                 madeBefore: launched, log: { _ in })
        XCTAssertEqual(report.removedHolds, 1)
        XCTAssertEqual(report.removedFiles, 1)
        XCTAssertEqual(report.keptFromThisRun, 1)
        XCTAssertFalse(fm.fileExists(atPath: earlier.holdFolder.path))
        XCTAssertTrue(fm.fileExists(atPath: fresh.appendingPathComponent("new.jpg").path))
    }
}
