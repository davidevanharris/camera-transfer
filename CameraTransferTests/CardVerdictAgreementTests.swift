import XCTest
@testable import CameraTransfer

/// Round three, item A: the Done screen, the Done notification and Check Before Formatting tell one
/// story. With add-only Photos access the check cannot look into Photos: those copies are "added when
/// imported, can't check now", never "no longer there", and never verified. Nothing is less strict.
final class CardVerdictAgreementTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)

    private func file(_ name: String, size: Int64 = 100, offset: TimeInterval = 0) -> CardFileEntry {
        CardFileEntry(id: "DCIM/100TEST/" + name, relativePath: "DCIM/100TEST/" + name, filename: name, size: size,
                      captureDate: t0.addingTimeInterval(offset))
    }

    private func entry(_ file: CardFileEntry, asset: String?, confirmed: Bool?) -> ImportLedger.Entry {
        var entry = ImportLedger.Entry(identity: file.identity, importedAt: t0, destination: .photos, assetIdentifier: asset)
        entry.confirmed = confirmed
        return entry
    }

    private func report(_ files: [CardFileEntry], _ entries: [ImportLedger.Entry], existing: Set<String>?,
                        listingProblems: Int = 0) -> SafeToFormatReport {
        SafeToFormatChecker(providers: [PhotosLedgerCopyProvider(entries: entries, existingAssetIDs: existing)])
            .report(for: files, listingProblems: listingProblems, now: t0)
    }

    private func allText(_ report: SafeToFormatReport) -> String {
        ([SafeToFormatWording.headline(report, coversWholeCard: true), SafeToFormatWording.explanation(report, coversWholeCard: true)]
            + report.files.map(SafeToFormatWording.reason)).joined(separator: "\n")
    }

    // MARK: Add-only access (the default the welcome asks for)

    func testAddOnlyImportedNotConfirmedIsNeitherSafeNorLost() {
        let a = file("A.JPG"), b = file("B.JPG", offset: 10)
        let r = report([a, b], [entry(a, asset: "id-a", confirmed: false), entry(b, asset: "id-b", confirmed: false)], existing: nil)
        XCTAssertEqual(r.verdict, .notSafe, "never verified: exactly as strict as before")
        XCTAssertFalse(r.isSafeToFormat)
        XCTAssertEqual(r.verifiedCount, 0)
        XCTAssertTrue(r.onlyNeedsPhotosAccess)
        XCTAssertEqual(r.cantRecheck.count, 2)
        XCTAssertEqual(SafeToFormatWording.headline(r, coversWholeCard: true), "Added to Photos when imported")
        XCTAssertEqual(SafeToFormatWording.reason(r.files[0]), SafeToFormatWording.addedCantRecheck)
        XCTAssertTrue(SafeToFormatWording.explanation(r, coversWholeCard: true).contains("Keep the card"))
        XCTAssertTrue(SafeToFormatWording.offersFullAccess(r))
        let text = allText(r)
        XCTAssertFalse(text.contains("no longer there"), text)
        XCTAssertFalse(text.contains("would lose"), text)
        XCTAssertFalse(text.lowercased().contains("safe"), text)
        XCTAssertFalse(text.contains("id-a"), "no Photos identifiers in user text")
    }

    func testAddOnlyNowButConfirmedAtImportSaysVerifiedWhenImported() {
        let a = file("A.JPG")
        let r = report([a], [entry(a, asset: "id-a", confirmed: true)], existing: nil)
        XCTAssertEqual(r.verdict, .notSafe)
        XCTAssertTrue(r.onlyNeedsPhotosAccess)
        XCTAssertEqual(SafeToFormatWording.headline(r, coversWholeCard: true), "Copied and verified when imported")
        XCTAssertTrue(SafeToFormatWording.explanation(r, coversWholeCard: true).hasSuffix("To re-check now, allow full access to Photos."))
        XCTAssertEqual(SafeToFormatWording.reason(r.files[0]),
                       "Verified when imported. Can\u{2019}t re-check now: this app can only add to Photos.")
        XCTAssertFalse(allText(r).contains("no longer there"))
    }

    func testAddOnlyWithAFileWithoutAnyRecordStaysStrict() {
        let a = file("A.JPG"), b = file("B.JPG", offset: 10)
        let r = report([a, b], [entry(a, asset: "id-a", confirmed: true)], existing: nil)
        XCTAssertEqual(r.verdict, .notSafe)
        XCTAssertFalse(r.onlyNeedsPhotosAccess, "a file with no record keeps the strict verdict")
        XCTAssertEqual(SafeToFormatWording.headline(r, coversWholeCard: true), "Keep the card: 2 files without a verified copy")
        let explanation = SafeToFormatWording.explanation(r, coversWholeCard: true)
        XCTAssertTrue(explanation.hasPrefix("1 file has no verified copy"), explanation)
        XCTAssertTrue(explanation.contains("Formatting the card would lose it."), explanation)
        XCTAssertTrue(explanation.contains("1 more was added to Photos when imported"), explanation)
        XCTAssertEqual(SafeToFormatWording.reason(r.files[1]), "No copy found")
        XCTAssertTrue(SafeToFormatWording.offersFullAccess(r))
    }

    func testAddOnlyWithIncompleteListingIsNeverOnlyAnAccessQuestion() {
        let a = file("A.JPG")
        let r = report([a], [entry(a, asset: "id-a", confirmed: true)], existing: nil, listingProblems: 1)
        XCTAssertEqual(r.verdict, .notSafe)
        XCTAssertFalse(r.onlyNeedsPhotosAccess)
        XCTAssertEqual(SafeToFormatWording.headline(r, coversWholeCard: true), "Keep the card: 1 file without a verified copy")
    }

    func testCantRecheckRanksAboveAMissingBackupForTheReason() {
        let a = file("A.JPG")
        let manifest = BackupManifest(createdAt: t0, entries: [
            .init(relativePath: "DCIM/100TEST/A.JPG", size: 100, sha256: "aaa", verifiedAt: t0, sourceFilename: "A.JPG", identity: a.identity)
        ])
        let backup = BackupManifestCopyProvider(manifest: manifest, presentSize: { _ in nil })
        let photos = PhotosLedgerCopyProvider(entries: [entry(a, asset: "id-a", confirmed: false)], existingAssetIDs: nil)
        let r = SafeToFormatChecker(providers: [photos, backup]).report(for: [a], cardHashes: [a.id: "aaa"])
        XCTAssertEqual(r.verdict, .notSafe)
        XCTAssertEqual(r.files[0].best?.strength, .addedCantRecheck)
        XCTAssertEqual(SafeToFormatWording.reason(r.files[0]), SafeToFormatWording.addedCantRecheck)
    }

    // MARK: Full access

    func testFullAccessWithCopyPresentIsVerified() {
        let a = file("A.JPG")
        let r = report([a], [entry(a, asset: "id-a", confirmed: true)], existing: ["id-a"])
        XCTAssertEqual(r.verdict, .safe)
        XCTAssertFalse(r.onlyNeedsPhotosAccess)
        XCTAssertFalse(SafeToFormatWording.offersFullAccess(r))
        XCTAssertEqual(SafeToFormatWording.headline(r, coversWholeCard: true), "The 1 original has a verified copy")
        XCTAssertFalse(allText(r).contains("id-a"))
    }

    func testFullAccessWithCopyReallyMissingSaysSoAndIsNotSafe() {
        let a = file("A.JPG")
        let r = report([a], [entry(a, asset: "id-a", confirmed: true)], existing: [])
        XCTAssertEqual(r.verdict, .notSafe)
        XCTAssertFalse(r.onlyNeedsPhotosAccess)
        XCTAssertEqual(r.files[0].best?.strength, .recordedButMissing)
        XCTAssertEqual(SafeToFormatWording.headline(r, coversWholeCard: true), "Keep the card: 1 file without a verified copy")
        XCTAssertTrue(SafeToFormatWording.explanation(r, coversWholeCard: true).contains("would lose it"))
        XCTAssertEqual(SafeToFormatWording.reason(r.files[0]), "Photos: Recorded, but the copy is no longer there")
        XCTAssertFalse(SafeToFormatWording.offersFullAccess(r))
    }

    func testFullAccessCopyPresentButNotReadBackStaysUnverifiedWithoutIdentifier() {
        let a = file("A.JPG")
        let r = report([a], [entry(a, asset: "id-a", confirmed: false)], existing: ["id-a"])
        XCTAssertEqual(r.verdict, .notSafe)
        XCTAssertEqual(r.files[0].best?.strength, .notConfirmed)
        XCTAssertFalse(r.files[0].evidence.contains { $0.detail.contains("id-a") }, "no Photos identifier in the detail")
        XCTAssertFalse(allText(r).contains("id-a"))
    }

    // MARK: No record

    func testNoRecordIsExactlyAsStrictAsBefore() {
        let a = file("A.JPG")
        for existing in [nil, Set<String>(), Set(["other"])] as [Set<String>?] {
            let r = report([a], [], existing: existing)
            XCTAssertEqual(r.verdict, .notSafe)
            XCTAssertFalse(r.onlyNeedsPhotosAccess)
            XCTAssertEqual(r.cantRecheck.count, 0)
            XCTAssertEqual(SafeToFormatWording.headline(r, coversWholeCard: true), "Keep the card: 1 file without a verified copy")
            XCTAssertEqual(SafeToFormatWording.explanation(r, coversWholeCard: true),
                           "1 file has no verified copy (\(ImportFormat.bytes(100))). Formatting the card would lose it.")
            XCTAssertFalse(SafeToFormatWording.offersFullAccess(r))
        }
    }

    func testLedgerEntryWithoutPhotosIdentifierIsNeverCantRecheck() {
        let a = file("A.JPG")
        let r = report([a], [entry(a, asset: nil, confirmed: nil)], existing: nil)
        XCTAssertEqual(r.verdict, .notSafe)
        XCTAssertFalse(r.onlyNeedsPhotosAccess)
        XCTAssertEqual(r.files[0].best?.strength, .recordedButMissing)
    }

    func testTheNewStateIsNeverAcceptedByAnyPolicy() {
        XCTAssertFalse(SafeToFormatPolicy().accepted.contains(.addedCantRecheck))
        XCTAssertFalse(SafeToFormatPolicy.checksumOnly.accepted.contains(.addedCantRecheck))
    }

    // MARK: The Done screen and notification use the same two terms

    func testDoneScreenAndNotificationNeverSayRemoveOrSafe() {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 3
        input.added = 3
        input.newlyAdded = 3
        let block = ImportStatusWording.block(input)
        XCTAssertEqual(block?.cardDoneLine, CardRemovalWording.copiedLine)
        let note = CardRemovalWording.doneNotification(added: 3, verdict: .safe)
        XCTAssertEqual(note, "3 photos added to Photos. All originals are copied. Before you format the card, run Check Before Formatting.")
        for text in [CardRemovalWording.copiedLine, CardRemovalWording.unplugLine, note] {
            XCTAssertFalse(text.lowercased().contains("remove"), text)
            XCTAssertFalse(text.lowercased().contains("safe to format"), text)
        }
        XCTAssertEqual(CardRemovalWording.doneNotification(added: 3, verdict: .keep(2)),
                       "3 photos added to Photos. Keep the card: 2 photos are only on it.")
        XCTAssertEqual(CardRemovalWording.warning(2), CardRemovalWording.keepLine(2))
        XCTAssertEqual(CardRemovalWording.stepTwoLine(2), CardRemovalWording.keepLine(2))
    }

    // MARK: Item J: Share Report

    func testShareReportListsEveryUnverifiedFileWithoutIdentifiers() {
        let files = (0..<600).map { file(String(format: "IMG_%04d.JPG", $0), offset: Double($0)) }
        let entries = files.prefix(2).map { entry($0, asset: "id-\($0.filename)", confirmed: true) }
        let r = report(files, Array(entries), existing: nil)
        let text = SafeToFormatWording.shareText(r, cardName: "Card A", coversWholeCard: true)
        XCTAssertTrue(text.hasPrefix("Check Before Formatting: Card A"))
        XCTAssertTrue(text.contains("Files checked: 600"))
        XCTAssertTrue(text.contains("Without a verified copy (600):"))
        XCTAssertTrue(text.contains("DCIM/100TEST/IMG_0599.JPG"), "every file, not only the first 500")
        XCTAssertTrue(text.contains(SafeToFormatWording.verifiedCantRecheck))
        XCTAssertFalse(text.contains("id-"), "no Photos identifiers")
        XCTAssertFalse(text.contains("://"), "no addresses")
    }
}
