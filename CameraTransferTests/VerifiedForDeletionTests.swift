import XCTest
@testable import CameraTransfer

/// Audit H3 and M7: only items Photos was read back to confirm (with the RAW for a pair) are ever
/// offered for deletion from the card or counted as verified; discarding never deletes the staged
/// copy of a pair whose RAW is not checked.
final class VerifiedForDeletionTests: XCTestCase {

    private func state(_ units: [[String]], options: ImportOptions = ImportOptions()) -> ImportSessionState {
        let header = ImportSessionState.Header(sessionID: "s", sourceID: "card", sourceName: "Card", options: options,
                                               units: units, unitNames: units.map { $0[0] }, startedAt: Date())
        return ImportSessionState(header: header)
    }

    func testOnlyReadBackConfirmedUnitsAreDeletable() {
        var s = state([["A.JPG", "A.ORF"], ["B.JPG", "B.ORF"], ["C.JPG"]])
        s.apply(.init(unitID: "A.JPG+A.ORF", status: .done(assetIdentifier: "a"), confirmed: true))
        s.apply(.init(unitID: "B.JPG+B.ORF", status: .done(assetIdentifier: "b"), confirmed: false))
        s.apply(.init(unitID: "C.JPG", status: .done(assetIdentifier: "c")))
        XCTAssertEqual(s.verifiedFileIDs, ["A.JPG", "A.ORF"], "existence only, add-only or older records: never deletable")
    }

    func testReceiptConfirmation() {
        XCTAssertTrue(ImportReceipt(assetIdentifier: "a", files: [], check: .confirmed).isConfirmed(for: .photos))
        XCTAssertFalse(ImportReceipt(assetIdentifier: "a", files: [], check: .unconfirmed).isConfirmed(for: .photos),
                       "add-only access: nothing was read back")
        XCTAssertFalse(ImportReceipt(assetIdentifier: "a", files: [], existenceOnly: true).isConfirmed(for: .photos),
                       "found by existence, name or time: not read back")
        XCTAssertTrue(ImportReceipt(assetIdentifier: nil, files: []).isConfirmed(for: .appFolder))
    }

    func testCheckBeforeFormattingDoesNotCountAnUnconfirmedPhotosCopy() {
        let t0 = Date(timeIntervalSince1970: 1_777_645_805)
        let file = CardFileEntry(id: "DCIM/100TEST/A.JPG", relativePath: "DCIM/100TEST/A.JPG", filename: "A.JPG", size: 100, captureDate: t0)
        var entry = ImportLedger.Entry(identity: file.identity, importedAt: t0, destination: .photos, assetIdentifier: "asset-1")
        entry.confirmed = false
        let report = SafeToFormatChecker(providers: [PhotosLedgerCopyProvider(entries: [entry], existingAssetIDs: ["asset-1"])])
            .report(for: [file], now: t0)
        XCTAssertFalse(report.isSafeToFormat)
        XCTAssertEqual(report.unverified.first?.best?.strength, .notConfirmed)
    }

    func testDiscardSaysPairsWithPendingRAWChecksAreKept() {
        var s = state([["A.JPG", "A.ORF"], ["B.JPG"]])
        let record = StagedUnitRecord(files: [
            StagedFileRecord(item: ImportItem(id: "A.JPG", filename: "A.JPG", relativePath: "A.JPG", kind: .photo, size: 10), stagedPath: "0/A.JPG", sha256: nil),
            StagedFileRecord(item: ImportItem(id: "A.ORF", filename: "A.ORF", relativePath: "A.ORF", kind: .raw, size: 20), stagedPath: "0/A.ORF", sha256: nil)
        ])
        s.apply(.init(unitID: "A.JPG+A.ORF", status: .staged(record)))
        s.apply(.init(unitID: "A.JPG+A.ORF", status: .rawCheckPending(assetIdentifier: "a")))
        XCTAssertEqual(s.filesOnlyInStaging, 0, "not counted as files that are not in Photos")
        XCTAssertEqual(s.filesAwaitingRAWCheck, 2)
        let message = ImportSessionWording.discardMessage(s)
        XCTAssertTrue(message.contains("1 pair is already in Photos, but their RAW files are not checked yet"), message)
        XCTAssertTrue(message.contains("saved to"), message)
        XCTAssertFalse(message.contains("will be deleted"), message)
    }
}
