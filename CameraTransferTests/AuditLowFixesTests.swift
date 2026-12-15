import XCTest
@testable import CameraTransfer

/// Low findings of the safety audit fixed in code (L1, L3; L8 is in ClaimSafetyTests).
final class AuditLowFixesTests: XCTestCase {
    private func photosItem(_ id: String, paired: [String] = []) -> CullItem {
        CullItem(id: .photosAsset(id), name: id, assetIdentifier: id, captureDate: nil, pairedAssetIdentifiers: paired)
    }

    /// L1: "Deleted N shots" counts only shots that still had an asset when the delete ran.
    func testDeletedShotCountIgnoresShotsAlreadyGone() {
        let items = [photosItem("A"), photosItem("B"), photosItem("C", paired: ["C-raw"])]
        XCTAssertEqual(PhotosCullSource.deletedShotCount(items, existing: ["A", "B", "C", "C-raw"]), 3)
        XCTAssertEqual(PhotosCullSource.deletedShotCount(items, existing: ["A"]), 1)
        XCTAssertEqual(PhotosCullSource.deletedShotCount(items, existing: ["C-raw"]), 1, "a pair with one asset left counts once")
        XCTAssertEqual(PhotosCullSource.deletedShotCount(items, existing: []), 0)
    }

    /// L3: "Write and replace" states how many existing sidecars it replaces.
    func testSidecarConfirmationCountsExistingSidecars() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xmp-l3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("DCIM/100", isDirectory: true), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let planned = CullSidecarPlanner.plan([
            RatingRecord(relativePath: "DCIM/100/P1.ORF", rating: 5),
            RatingRecord(relativePath: "DCIM/100/P2.JPG", rating: 3),
            RatingRecord(relativePath: "DCIM/100/P3.JPG", rating: -1)
        ])
        XCTAssertEqual(planned.count, 3)
        XCTAssertEqual(CullSidecarPlanner.existingCount(planned, root: root), 0)
        try Data("synthetic".utf8).write(to: root.appendingPathComponent(planned[0].relativePath))
        try Data("synthetic".utf8).write(to: root.appendingPathComponent(planned[2].relativePath))
        XCTAssertEqual(CullSidecarPlanner.existingCount(planned, root: root), 2)

        XCTAssertEqual(CullSidecarPlanner.confirmationMessage(overwrite: true, existing: 2),
                       "Replaces 2 existing sidecars on the card (their earlier ratings and keywords are lost).")
        XCTAssertTrue(CullSidecarPlanner.confirmationMessage(overwrite: true, existing: 1).hasPrefix("Replaces 1 existing sidecar "))
        XCTAssertTrue(CullSidecarPlanner.confirmationMessage(overwrite: true, existing: 0).contains("none is replaced"))
        XCTAssertEqual(CullSidecarPlanner.confirmationMessage(overwrite: false, existing: 2),
                       "Sidecars already on the card are left as they are.")
    }
}
