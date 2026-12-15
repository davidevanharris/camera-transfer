import XCTest
import Photos
import CoreLocation
@testable import CameraTransfer

/// End to end in the simulator's real Photos library (qa-deep workflow only; QA_DEEP=1 and Photos
/// access granted with simctl privacy). The library is seeded once with 2,000 generated items
/// (QASupport.swift). After each flow: the asset count is unchanged, nothing was deleted and nothing
/// appears twice.
final class QAPhotosE2ETests: XCTestCase {
    override func setUp() async throws {
        try QA.requireDeep()
        try XCTSkipUnless(QALibrary.authorized, "Photos access was not granted to the test host")
        PhotoAccess.setMode(.fullLibrary)
        executionTimeAllowance = 900
    }

    private func names() -> [String: Int] { QALibrary.primaryNames() }

    /// Count, deletions and duplicates after a flow.
    private func assertLibraryIntact(_ countBefore: Int, _ namesBefore: [String: Int], _ flow: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let countAfter = QALibrary.count()
        XCTAssertEqual(countAfter, countBefore, "\(flow): the asset count changed", file: file, line: line)
        let namesAfter = names()
        let lost = namesBefore.filter { (namesAfter[$0.key] ?? 0) < $0.value }.map(\.key)
        let doubled = namesAfter.filter { $0.value > (namesBefore[$0.key] ?? 0) }.map(\.key)
        XCTAssertEqual(lost, [], "\(flow): items no longer in Photos", file: file, line: line)
        XCTAssertEqual(doubled, [], "\(flow): items now in Photos more than once", file: file, line: line)
        QA.emit("photos", flow, [("assets", countAfter), ("lost", lost.count), ("doubled", doubled.count)])
    }

    private func albumIDs(_ title: String) -> (albums: Int, members: Set<String>) {
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var count = 0
        var members: Set<String> = []
        albums.enumerateObjects { album, _, _ in
            guard album.localizedTitle == title else { return }
            count += 1
            PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { asset, _, _ in members.insert(asset.localIdentifier) }
        }
        return (count, members)
    }

    func test01SeedTwoThousandItems() async throws {
        let seeded = try await QALibrary.seedIfNeeded()
        let count = QALibrary.count()
        QA.emit("photos", "seed", [("assets", count), ("seconds", String(format: "%.1f", seeded.seconds)), ("plain", seeded.plain),
                                   ("pairs", seeded.pairs), ("videos", seeded.videos), ("favourites", seeded.favourites),
                                   ("edited", seeded.edited), ("duplicates", seeded.duplicates), ("lookAlikes", seeded.lookAlikes),
                                   ("located", seeded.located), ("reused", seeded.alreadyThere), ("errors", seeded.errors.count)])
        XCTAssertGreaterThanOrEqual(count, QALibrary.target - 50, "the synthetic library was not created")
        XCTAssertGreaterThan(seeded.alreadyThere ? 1 : seeded.edited, 0, "no edited item could be made")
    }

    // MARK: Adjust Capture Time + Undo

    func testAdjustCaptureTimeAndUndoRestoresTimesExactly() async throws {
        _ = try await QALibrary.seedIfNeeded()
        let countBefore = QALibrary.count()
        let namesBefore = names()
        let ids = Array(QALibrary.imageIDs().prefix(300))
        var original: [String: Date] = [:]
        for asset in ImportPhotosMetadata.assets(ids) { original[asset.localIdentifier] = asset.creationDate }
        let shift: TimeInterval = 3 * 3600 + 7 * 60
        var target: [String: Date] = [:]
        for (id, date) in original { target[id] = date.addingTimeInterval(shift) }
        let started = Date()
        let previous = try await ImportPhotosMetadata.setDates(target)
        let applySeconds = Date().timeIntervalSince(started)
        var wrongAfterShift = 0
        for asset in ImportPhotosMetadata.assets(ids) {
            guard let was = original[asset.localIdentifier], let now = asset.creationDate else { wrongAfterShift += 1; continue }
            if abs(now.timeIntervalSince(was) - shift) > 0.0005 { wrongAfterShift += 1 }
        }
        XCTAssertEqual(wrongAfterShift, 0, "every photo moves by exactly the shift")
        // Undo exactly as the Undo banner runs it (UndoCenter, then a Task that restores `previous`).
        await MainActor.run {
            UndoCenter.shared.post("QA capture time") {
                Task { _ = try? await ImportPhotosMetadata.setDates(previous) }
            }
            UndoCenter.shared.undoCurrent()
        }
        var differences: [Double] = []
        let deadline = Date().addingTimeInterval(60)
        repeat {
            try await Task.sleep(nanoseconds: 500_000_000)
            differences = ImportPhotosMetadata.assets(ids).compactMap { asset -> Double? in
                guard let was = original[asset.localIdentifier], let now = asset.creationDate else { return nil }
                let difference = now.timeIntervalSince(was)
                return abs(difference) > 0.0005 ? difference : nil
            }
        } while !differences.isEmpty && Date() < deadline
        XCTAssertEqual(differences.count, 0, "times restored exactly by Undo; differences e.g. \(differences.prefix(3))")
        QA.emit("photos", "captureTime", [("photos", ids.count), ("applySeconds", String(format: "%.2f", applySeconds)),
                                          ("notRestored", differences.count)])
        assertLibraryIntact(countBefore, namesBefore, "captureTime")
    }

    // MARK: Match Locations + Undo

    func testMatchLocationsAndUndoLeavesNoLocationBehind() async throws {
        _ = try await QALibrary.seedIfNeeded()
        let countBefore = QALibrary.count()
        let namesBefore = names()
        let withoutIDs = Array(QALibrary.imageIDs(location: false).prefix(400))
        let withIDs = QALibrary.imageIDs(location: true)
        let without = ImportPhotosMetadata.assets(withoutIDs)
        let with = ImportPhotosMetadata.assets(withIDs)
        var hadBefore: [String: CLLocationCoordinate2D] = [:]
        for asset in with { if let location = asset.location { hadBefore[asset.localIdentifier] = location.coordinate } }
        let photos = without.compactMap { asset in asset.creationDate.map { (id: asset.localIdentifier, date: $0) } }
        let phone = with.compactMap { asset -> LocationPoint? in
            guard let date = asset.creationDate, let location = asset.location else { return nil }
            return LocationPoint(date: date, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        }
        let (result, matchSeconds) = QA.time { LocationMatcher.match(photos: photos, phone: phone) }
        var locations: [String: CLLocation?] = [:]
        for group in result.groups {
            for match in group.matches {
                locations[match.photoID] = CLLocation(latitude: match.point.latitude, longitude: match.point.longitude)
            }
        }
        XCTAssertGreaterThan(locations.count, 0, "the seeded library has photos within 30 minutes of located ones")
        XCTAssertTrue(Set(locations.keys).isDisjoint(with: Set(hadBefore.keys)), "only photos without a location are matched")
        try await ImportPhotosMetadata.setLocations(locations)
        let located = ImportPhotosMetadata.assets(Array(locations.keys)).filter { $0.location != nil }.count
        XCTAssertEqual(located, locations.count, "every matched photo got its location")
        // Undo, as the banner runs it: the matched photos had no location, so it is removed again.
        let ids = Array(locations.keys)
        var cleared: [String: CLLocation?] = [:]
        for id in ids { cleared[id] = .some(nil) }
        try await ImportPhotosMetadata.setLocations(cleared)
        let leftBehind = ImportPhotosMetadata.assets(ids).filter { $0.location != nil }.count
        XCTAssertEqual(leftBehind, 0, "no location left behind after Undo")
        var touched = 0
        for asset in ImportPhotosMetadata.assets(Array(hadBefore.keys)) {
            guard let was = hadBefore[asset.localIdentifier], let now = asset.location?.coordinate else { touched += 1; continue }
            if abs(now.latitude - was.latitude) > 1e-9 || abs(now.longitude - was.longitude) > 1e-9 { touched += 1 }
        }
        XCTAssertEqual(touched, 0, "photos that had a location are untouched")
        QA.emit("photos", "matchLocations", [("candidates", photos.count), ("phonePoints", phone.count), ("matched", locations.count),
                                             ("groups", result.groups.count), ("unmatched", result.unmatched),
                                             ("matchSeconds", String(format: "%.3f", matchSeconds)), ("leftBehind", leftBehind),
                                             ("othersTouched", touched)])
        assertLibraryIntact(countBefore, namesBefore, "matchLocations")
    }

    // MARK: Library Tools: index, Similar Photos, Library Check

    func testLibraryToolsIndexSimilarPhotosAndLibraryCheck() async throws {
        _ = try await QALibrary.seedIfNeeded()
        let countBefore = QALibrary.count()
        let namesBefore = names()
        let folder = try QA.temporaryFolder("library-tools")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LTIndexStore(directory: folder)
        let expected = PHAsset.fetchAssets(with: LTPhotoKit.fetchOptions()).count
        let memoryBefore = QA.footprintMB()
        struct Numbers: Sendable {
            var total = 0, again = 0, exact = 0, similar = 0, compared = 0, unreadable = 0
            var indexSeconds = 0.0, againSeconds = 0.0, printsSeconds = 0.0, groupSeconds = 0.0, checkSeconds = 0.0
            var report = LTHealthReport()
            var exactMembersNamed: [String] = []
        }
        let numbers: Numbers = try await Task.detached(priority: .userInitiated) { () throws -> Numbers in
            var n = Numbers()
            let control = LTRunControl(report: { _ in })
            var start = Date()
            n.total = try LTIndexer.update(store: store, control: control).total
            n.indexSeconds = Date().timeIntervalSince(start)
            start = Date()
            n.again = try LTIndexer.update(store: store, control: control).total
            n.againSeconds = Date().timeIntervalSince(start)
            start = Date()
            try LTAnalyzer.run(.prints, scope: .whole, store: store, control: control)
            n.printsSeconds = Date().timeIntervalSince(start)
            start = Date()
            let outcome = try LTDuplicateScan.run(scope: .whole, settings: LTDuplicateSettings(), store: store)
            n.groupSeconds = Date().timeIntervalSince(start)
            n.exact = outcome.groups.filter { $0.kind == .exact }.count
            n.similar = outcome.groups.filter { $0.kind == .lookAlike }.count
            n.compared = outcome.compared
            n.unreadable = outcome.unreadable
            n.exactMembersNamed = outcome.groups.filter { $0.kind == .exact }.flatMap(\.members).compactMap { outcome.assets[$0]?.name }
            start = Date()
            let accumulator = try LTHealthScan.accumulate(store: store, now: Int64(Date().timeIntervalSince1970))
            n.report = accumulator.report(cameras: [:], onlyInApp: [])
            n.checkSeconds = Date().timeIntervalSince(start)
            return n
        }.value
        XCTAssertEqual(numbers.total, expected, "the index holds every item once")
        XCTAssertEqual(numbers.again, numbers.total, "a second update changes nothing")
        let seededDuplicatesFound = numbers.exactMembersNamed.filter { $0.hasPrefix("QAD_") }.count
        XCTAssertGreaterThanOrEqual(numbers.exact, 30, "the 60 seeded exact duplicates are found as identical groups")
        QA.emit("photos", "libraryTools", [
            ("items", numbers.total), ("indexSeconds", String(format: "%.2f", numbers.indexSeconds)),
            ("updateAgainSeconds", String(format: "%.2f", numbers.againSeconds)), ("printsSeconds", String(format: "%.2f", numbers.printsSeconds)),
            ("groupSeconds", String(format: "%.2f", numbers.groupSeconds)), ("exactGroups", numbers.exact),
            ("similarGroups", numbers.similar), ("seededDuplicatesInExactGroups", seededDuplicatesFound), ("compared", numbers.compared),
            ("unreadable", numbers.unreadable), ("checkSeconds", String(format: "%.2f", numbers.checkSeconds)),
            ("memoryDeltaMB", String(format: "%.1f", QA.footprintMB() - memoryBefore))
        ])
        for category in LTHealthCategory.allCases {
            QA.emit("photos", "libraryCheck", [("list", category.rawValue), ("items", numbers.report.count(category))])
        }
        XCTAssertEqual(numbers.report.count(.badDates), 0, "every seeded item has a plain date")
        assertLibraryIntact(countBefore, namesBefore, "libraryTools")
    }

    // MARK: Subject Albums / Similar Photos album adds: idempotent, and Undo takes out exactly what was added

    func testSubjectAlbumAddIsIdempotentAndUndoIsExact() async throws {
        _ = try await QALibrary.seedIfNeeded()
        let countBefore = QALibrary.count()
        let namesBefore = names()
        let ids = Array(QALibrary.imageIDs().prefix(450))
        let title = "QA Subject Album"
        let writer = LTLiveAlbumWriter()
        let first = try await LTAlbumAdder.add(ids, toAlbumTitled: title, writer: writer)
        XCTAssertEqual(first.added, ids.count)
        let second = try await LTAlbumAdder.add(ids + Array(ids.prefix(10)), toAlbumTitled: title, writer: writer)
        XCTAssertEqual(second.added, 0, "running it again adds nothing twice")
        XCTAssertEqual(second.alreadyThere, ids.count)
        XCTAssertFalse(second.createdAlbum, "the second run uses the same album")
        var state = albumIDs(title)
        XCTAssertEqual(state.albums, 1)
        XCTAssertEqual(state.members, Set(ids))
        let removedBySecondUndo = try await LTAlbumAdder.undo([second], writer: writer)
        XCTAssertEqual(removedBySecondUndo, 0, "undoing a run that added nothing removes nothing")
        XCTAssertEqual(albumIDs(title).members.count, ids.count)
        let removed = try await LTAlbumAdder.undo([first], writer: writer)
        XCTAssertEqual(removed, ids.count)
        state = albumIDs(title)
        XCTAssertEqual(state.members.count, 0, "Undo takes out exactly the photos the run added")
        QA.emit("photos", "subjectAlbums", [("photos", ids.count), ("secondRunAdded", second.added), ("undoRemoved", removed),
                                            ("albumsLeftAfterUndo", state.albums), ("createdByFirstRun", first.createdAlbum)])
        if first.createdAlbum {
            XCTExpectFailure("QA finding (low): Undo of an album add takes the photos out but leaves the album it created, empty, in Photos",
                             options: .nonStrict())
            XCTAssertEqual(state.albums, 0, "the album the undone run created is left behind, empty")
        }
        assertLibraryIntact(countBefore, namesBefore, "subjectAlbums")
    }

    // MARK: Subject classification at library scale (time-limited)

    func testSubjectClassificationFinishesWithinItsTimeLimit() async throws {
        _ = try await QALibrary.seedIfNeeded()
        let folder = try QA.temporaryFolder("subjects")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LTIndexStore(directory: folder)
        let control = LTRunControl(report: { _ in })
        let day = Int64(QALibrary.base.timeIntervalSince1970)
        let watchdog = Task.detached {
            try? await Task.sleep(nanoseconds: 240_000_000_000)
            control.cancel()
        }
        let started = Date()
        let outcome: (count: Int, error: String?) = await Task.detached(priority: .userInitiated) { () -> (count: Int, error: String?) in
            do {
                _ = try LTIndexer.update(store: store, control: control)
                try LTAnalyzer.run(.subjects, scope: .range(day...(day + 86_400)), store: store, control: control)
                return (LTSubjectScan.load(scope: .whole, store: store).results.count, nil)
            } catch {
                return (0, String(describing: error))
            }
        }.value
        watchdog.cancel()
        let seconds = Date().timeIntervalSince(started)
        QA.emit("photos", "subjects", [("classified", outcome.count), ("seconds", String(format: "%.1f", seconds)),
                                       ("error", outcome.error ?? "none")])
        XCTAssertNil(outcome.error, "subject classification of one day (200 photos) finishes in 4 minutes")
    }

    // MARK: Cull decisions: album moves and Favorites

    func testCullAlbumMovesAndFavourites() async throws {
        _ = try await QALibrary.seedIfNeeded()
        let countBefore = QALibrary.count()
        let namesBefore = names()
        let ids = Array(QALibrary.imageIDs(favourite: false).dropFirst(500).prefix(30))
        let title = "QA Cull Picks"
        try await CullPhotosActions.addToAlbum(titled: title, identifiers: ids)
        try await CullPhotosActions.addToAlbum(titled: title, identifiers: ids)
        var state = albumIDs(title)
        XCTAssertEqual(state.albums, 1, "adding twice uses one album")
        XCTAssertEqual(state.members, Set(ids))
        try await CullPhotosActions.removeFromAlbum(titled: title, identifiers: Array(ids.prefix(10)))
        state = albumIDs(title)
        XCTAssertEqual(state.members, Set(ids.dropFirst(10)), "the moved-out photos leave the album only")
        var marks: [String: CullPhotoMark] = [:]
        for id in ids.prefix(5) { marks[id] = CullPhotoMark(stars: 5, favorite: true) }
        let applied = try await CullPhotosActions.applyMarks(marks)
        XCTAssertEqual(applied.favorited, 5)
        var lowered: [String: CullPhotoMark] = [:]
        for id in ids.prefix(5) { lowered[id] = CullPhotoMark(stars: 1, favorite: false) }
        _ = try await CullPhotosActions.applyMarks(lowered)
        let stillFavourite = ImportPhotosMetadata.assets(Array(ids.prefix(5))).filter(\.isFavorite).count
        XCTAssertEqual(stillFavourite, 5, "applying picks never clears a Favorite")
        QA.emit("photos", "cullMoves", [("photos", ids.count), ("albumAfterMoveOut", state.members.count), ("favourited", applied.favorited),
                                        ("stillFavourite", stillFavourite)])
        assertLibraryIntact(countBefore, namesBefore, "cullMoves")
    }

    // MARK: Edited items: the original resource is never changed

    func testEditedItemsKeepTheirOriginalBytes() async throws {
        _ = try await QALibrary.seedIfNeeded()
        let ids = Array(QALibrary.imageIDs(favourite: false).dropFirst(700).prefix(3))
        var unchanged = 0, checked = 0
        for asset in ImportPhotosMetadata.assets(ids) {
            guard let before = await QALibrary.resourceHash(asset, original: true) else { continue }
            guard (try? await QALibrary.edit(asset)) == true,
                  let refreshed = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject else { continue }
            checked += 1
            let after = await QALibrary.resourceHash(refreshed, original: true)
            if after == before { unchanged += 1 }
            // Revert (what a "Revert to Original" does): the edit goes, the original stays.
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest(for: refreshed).revertAssetContentToOriginal()
            }
            if let reverted = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject {
                let afterRevert = await QALibrary.resourceHash(reverted, original: true)
                XCTAssertEqual(afterRevert, before, "the original after Revert")
            }
        }
        QA.emit("photos", "originalsAfterEdit", [("checked", checked), ("originalUnchanged", unchanged)])
        XCTAssertEqual(unchanged, checked, "saving an edit never changes the original resource")
    }
}
