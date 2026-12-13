import XCTest
@testable import CameraTransfer

/// Round 2, Phase A: the safety and trust fixes (cull-and-import plan, wireless destination, Apply
/// preview, app name, default album, undo of "Forget all decisions").
final class RoundTwoSafetyTests: XCTestCase {
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "F|P\(n).JPG|-|\(n)") }

    // MARK: Cull before import

    func testPlanSortsEveryShotIntoOneGroup() {
        let ids = (1...8).map(id)
        let inScope = Set(ids.prefix(7))
        let shown = Set(ids.prefix(5))
        let decisions: [CullContentID: CullDecision] = [id(1): .keep, id(2): .reject, id(6): .keep]
        let plan = CullImportPlan.make(items: ids, inScope: inScope, shown: shown, decisions: decisions)
        XCTAssertEqual(plan.kept, [id(1), id(6)])
        XCTAssertEqual(plan.rejected, [id(2)])
        XCTAssertEqual(plan.notReviewed, [id(3), id(4), id(5)])
        XCTAssertEqual(plan.hiddenSingles, [id(7)])
        XCTAssertEqual(plan.otherCameras, [id(8)])
        XCTAssertEqual(plan.total, ids.count, "no shot is lost between groups")
    }

    func testDefaultImportsEverythingExceptRejects() {
        let ids = (1...6).map(id)
        let plan = CullImportPlan.make(items: ids, inScope: Set(ids.prefix(5)), shown: Set(ids.prefix(3)),
                                       decisions: [id(1): .keep, id(2): .reject])
        XCTAssertEqual(Set(plan.toImport(.allButRejects, includeOtherCameras: false)), [id(1), id(3), id(4), id(5)])
        XCTAssertEqual(plan.toImport(.keptOnly, includeOtherCameras: false), [id(1)])
        XCTAssertEqual(Set(plan.toImport(.keptOnly, includeOtherCameras: true)), [id(1), id(6)])

        let left = plan.leftOnCard(.allButRejects, includeOtherCameras: false)
        XCTAssertEqual(left.rejected, 1)
        XCTAssertEqual(left.otherCameras, 1)
        XCTAssertEqual(left.notReviewed + left.hiddenSingles, 0)
        let keptOnly = plan.leftOnCard(.keptOnly, includeOtherCameras: false)
        XCTAssertEqual(keptOnly.notReviewed, 1)
        XCTAssertEqual(keptOnly.hiddenSingles, 2)
        XCTAssertEqual(keptOnly.total, 5)
        XCTAssertEqual(keptOnly.notRejected, 4)
    }

    func testAfterImportNeverCallsTheCardSafeWhenPhotosAreLeft() {
        var left = CullNotImported()
        left.rejected = 3
        let clean = CullImportWording.afterImport(imported: 40, alreadyInPhotos: 2, left: left, cancelled: false)
        XCTAssertTrue(clean.everythingIn)
        XCTAssertTrue(clean.cardNote.contains("Every photo you didn't reject"))
        XCTAssertTrue(clean.detail.contains("3 photos you rejected"))

        left.hiddenSingles = 52
        let leftover = CullImportWording.afterImport(imported: 34, alreadyInPhotos: 0, left: left, cancelled: false)
        XCTAssertFalse(leftover.everythingIn)
        XCTAssertTrue(leftover.cardNote.hasPrefix("Don't erase the card yet: 52 photos"))
        XCTAssertTrue(leftover.detail.contains("55 photos on the card were not imported"))
        XCTAssertTrue(leftover.detail.contains("52 single photos"))

        var stopped = CullNotImported()
        stopped.notReached = 10
        let cancelled = CullImportWording.afterImport(imported: 5, alreadyInPhotos: 0, left: stopped, cancelled: true)
        XCTAssertTrue(cancelled.headline.hasPrefix("Import stopped."))
        XCTAssertFalse(cancelled.everythingIn)

        var otherCameras = CullNotImported()
        otherCameras.otherCameras = 1
        XCTAssertEqual(otherCameras.lines, ["1 photo from a camera you left out"])
        XCTAssertFalse(CullImportWording.afterImport(imported: 1, alreadyInPhotos: 0, left: otherCameras, cancelled: false).everythingIn)
    }

    func testBeforeImportWordsAndButton() {
        XCTAssertEqual(CullImportWording.importButton(count: 1), "Import 1 Photo")
        XCTAssertEqual(CullImportWording.importButton(count: 97), "Import 97 Photos")
        XCTAssertEqual(CullImportWording.beforeImport(CullNotImported()), "Every photo on the card will be imported.")
        var left = CullNotImported()
        left.rejected = 2
        left.notReviewed = 1
        XCTAssertEqual(CullImportWording.beforeImport(left),
                       "Not imported, left on the card: 2 photos you rejected, 1 photo you didn't review.")
    }

    // MARK: Wireless downloads

    func testWirelessDestinationDefaultsAndAskOnce() {
        // A new install goes to Photos and isn't asked.
        XCTAssertEqual(WirelessDestination.resolve(chosen: false, storedAddToPhotos: nil, isExistingUser: false),
                       .init(destination: .photos, needsAsk: false))
        // An existing user keeps "app only" until asked once.
        XCTAssertEqual(WirelessDestination.resolve(chosen: false, storedAddToPhotos: nil, isExistingUser: true),
                       .init(destination: .appOnly, needsAsk: true))
        XCTAssertEqual(WirelessDestination.resolve(chosen: false, storedAddToPhotos: false, isExistingUser: true),
                       .init(destination: .appOnly, needsAsk: true))
        // An existing user who already added to Photos isn't asked.
        XCTAssertEqual(WirelessDestination.resolve(chosen: false, storedAddToPhotos: true, isExistingUser: true),
                       .init(destination: .photos, needsAsk: false))
        // Once chosen, the choice stands.
        XCTAssertEqual(WirelessDestination.resolve(chosen: true, storedAddToPhotos: false, isExistingUser: true),
                       .init(destination: .appOnly, needsAsk: false))
    }

    func testWirelessLinesSayWhereFilesWent() {
        let folder = AppIdentity.filesPath(["Ricoh GR IV"], appName: "Sample App", device: "iPhone")
        XCTAssertEqual(folder, "Files \u{203A} On My iPhone \u{203A} Sample App \u{203A} Ricoh GR IV")
        XCTAssertEqual(WirelessDestination.line(.photos, albumTitle: "Trip", folder: folder), "Saved to Photos, album \u{201C}Trip\u{201D}, and kept in this app")
        XCTAssertEqual(WirelessDestination.line(.photos, albumTitle: nil, folder: folder), "Saved to Photos and kept in this app")
        XCTAssertTrue(WirelessDestination.line(.appOnly, albumTitle: nil, folder: folder).hasSuffix("not in Photos"))

        XCTAssertEqual(WirelessDestination.resultLine(saved: 18, requested: 18, cancelled: false, addedToPhotos: 18, notAdded: 0,
                                                      albumTitle: nil, folder: folder),
                       "Saved 18 items to Photos.")
        let partial = WirelessDestination.resultLine(saved: 4, requested: 10, cancelled: true, addedToPhotos: 3, notAdded: 1,
                                                     albumTitle: "Trip", folder: folder)
        XCTAssertTrue(partial.hasPrefix("Stopped after 4 of 10 files."))
        XCTAssertTrue(partial.contains("1 file stayed in this app only"))
        XCTAssertTrue(WirelessDestination.resultLine(saved: 2, requested: 2, cancelled: false, addedToPhotos: nil, notAdded: 0,
                                                     albumTitle: nil, folder: folder).hasSuffix("They are not in Photos."))
    }

    // MARK: Apply preview

    func testApplyPreviewStatesFavoritesAndStarsBeforehand() {
        let marks: [CullContentID: CullPhotoMark] = [
            id(1): CullPhotoMark(stars: 5, favorite: true),
            id(2): CullPhotoMark(stars: 4, favorite: false),
            id(3): CullPhotoMark(stars: 4, favorite: false),
            id(4): CullPhotoMark(stars: 5, favorite: true)
        ]
        let counts = CullApplyPreview.counts(marks)
        XCTAssertEqual(counts, .init(favorites: 2, fiveStars: 2, fourStars: 2))
        XCTAssertEqual(CullApplyPreview.line(counts, rate: true, canRate: true),
                       "2 photos (the best of each burst) will become Favorites and get 5 stars; 2 other kept photos get 4 stars. Higher ratings and existing Favorites are kept.")
        XCTAssertEqual(CullApplyPreview.line(counts, rate: true, canRate: false),
                       "2 photos (the best of each burst) will become Favorites.")
        XCTAssertEqual(CullApplyPreview.line(counts, rate: false, canRate: true), "No Favorites or star ratings will be set.")
    }

    func testApplyNeverLowersARatingOrRemovesAFavorite() {
        let best = CullPhotoMark(stars: 5, favorite: true)
        let other = CullPhotoMark(stars: 4, favorite: false)
        for existingStars in 0...5 {
            for existingFavorite in [false, true] {
                for target in [best, other] {
                    for canRate in [false, true] {
                        guard let change = CullRatingPlanner.change(existingStars: existingStars, existingFavorite: existingFavorite,
                                                                    target: target, canRate: canRate) else { continue }
                        if let stars = change.stars {
                            XCTAssertGreaterThan(stars, existingStars, "a rating is only ever raised")
                        }
                        // A change can only set Favorite (true); it has no way to clear one.
                        if change.favorite { XCTAssertFalse(existingFavorite) }
                        if !target.favorite { XCTAssertFalse(change.favorite) }
                    }
                }
            }
        }
        // A photo already at 5 stars and Favorite is left alone by a 4-star target.
        XCTAssertNil(CullRatingPlanner.change(existingStars: 5, existingFavorite: true, target: other, canRate: true))
    }

    func testApplyingTwiceChangesNothing() {
        for existingStars in 0...5 {
            for existingFavorite in [false, true] {
                for target in [CullPhotoMark(stars: 5, favorite: true), CullPhotoMark(stars: 4, favorite: false)] {
                    var stars = existingStars
                    var favorite = existingFavorite
                    if let first = CullRatingPlanner.change(existingStars: stars, existingFavorite: favorite, target: target, canRate: true) {
                        if let new = first.stars { stars = new }
                        if first.favorite { favorite = true }
                    }
                    XCTAssertNil(CullRatingPlanner.change(existingStars: stars, existingFavorite: favorite, target: target, canRate: true),
                                 "a second Apply finds nothing to change")
                }
            }
        }
    }

    func testCullBulkTitleCarriesCounts() {
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 3, reject: 9)), "Accept: Keep 3, Reject 9")
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 0, reject: 2)), "Accept: Reject 2")
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 0, reject: 0)), "Suggestions Accepted")
        XCTAssertEqual(HardwareKeyboard.title("Keep", shortcut: "P", keyboard: false), "Keep")
        XCTAssertEqual(HardwareKeyboard.title("Keep", shortcut: "P", keyboard: true), "Keep (P)")
    }

    func testGridSectionsByState() {
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        func item(_ n: Int) -> ImportItem {
            ImportItem(id: "DCIM/\(n).JPG", filename: "\(n).JPG", relativePath: "DCIM/\(n).JPG", kind: .photo, size: 1,
                       captureDate: base.addingTimeInterval(TimeInterval(n)))
        }
        let items = (1...5).map(item)
        let reasons: [String: ImportedReason] = ["DCIM/2.JPG": .inPhotosLibrary, "DCIM/3.JPG": .importedByImporter, "DCIM/4.JPG": .deletedByUser]
        let sections = ImportSections.groupByState(items, by: .day) { ImportSectionState(reason: reasons[$0.id]) }
        XCTAssertEqual(sections.map { ImportSections.title(for: $0) }.suffix(3),
                       ["Already in Photos", "Imported Before", "Deleted from Photos Since Importing"])
        XCTAssertEqual(sections.first?.itemIDs, ["DCIM/1.JPG", "DCIM/5.JPG"], "new photos first, by date")
    }

    // MARK: App name and album

    func testAppNameComesFromTheBundle() {
        XCTAssertEqual(AppIdentity.name(from: ["CFBundleDisplayName": "Shown Name", "CFBundleName": "Inner"]), "Shown Name")
        XCTAssertEqual(AppIdentity.name(from: ["CFBundleName": "Inner"]), "Inner")
        XCTAssertEqual(AppIdentity.name(from: ["CFBundleDisplayName": "  "]), AppIdentity.fallbackName)
        XCTAssertEqual(AppIdentity.name(from: nil), AppIdentity.fallbackName)
        XCTAssertEqual(AppIdentity.settingsPath("Photos"), "Settings \u{203A} Privacy & Security \u{203A} Photos")
        XCTAssertFalse(AppIdentity.displayName.isEmpty)
    }

    func testNoMessageNamesAnOldAppName() {
        let message = PhotoExportError.accessDenied.errorDescription ?? ""
        XCTAssertFalse(message.contains("Camera Transfer"))
        XCTAssertTrue(message.contains(AppIdentity.displayName))
    }

    func testDefaultAlbumKeepsTheOldAlbumOnlyWhenItExists() {
        XCTAssertEqual(PhotoAlbums.defaultAlbumTitle(legacyAlbumExists: true, displayName: "Sample App"), "Multi-Camera Transfer Imports")
        XCTAssertEqual(PhotoAlbums.defaultAlbumTitle(legacyAlbumExists: false, displayName: "Sample App"), "Sample App Imports")
    }

    // MARK: Forget all decisions can be undone

    func testForgetAllDecisionsCanBeUndone() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("forget-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CullDecisionStore(directory: directory)
        store.set(.keep, for: [id(1)])
        store.set(.reject, for: [id(2)])
        let snapshot = store.snapshot()
        store.clearAll()
        XCTAssertEqual(store.count, 0)
        store.set(.keep, for: [id(3)])
        store.restore(snapshot)
        XCTAssertEqual(store.decision(for: id(1)), .keep)
        XCTAssertEqual(store.decision(for: id(2)), .reject)
        XCTAssertEqual(store.decision(for: id(3)), .keep, "decisions made after forgetting are kept")
        XCTAssertEqual(CullDecisionStore(directory: directory).decision(for: id(2)), .reject, "restored decisions are written")
    }
}
