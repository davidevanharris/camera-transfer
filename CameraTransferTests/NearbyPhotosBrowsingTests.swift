import XCTest
import Photos
@testable import CameraTransfer

final class NearbyPhotosBrowsingTests: XCTestCase {
    private let ids = ["a", "b", "c", "d"]

    // MARK: Which photo opens, next and previous

    func testOpensOnTappedPhoto() throws {
        let position = try XCTUnwrap(NearbyViewerPosition(ids: ids, opening: "c"))
        XCTAssertEqual(position.current, "c")
        XCTAssertEqual(position.index, 2)
        XCTAssertEqual(position.previousID, "b")
        XCTAssertEqual(position.nextID, "d")
        XCTAssertEqual(position.positionText, "3 of 4")
    }

    func testOpeningMissingPhotoGivesNil() {
        XCTAssertNil(NearbyViewerPosition(ids: ids, opening: "z"))
        XCTAssertNil(NearbyViewerPosition(ids: [], opening: "a"))
    }

    func testNextAndPreviousStopAtEnds() throws {
        var position = try XCTUnwrap(NearbyViewerPosition(ids: ids, opening: "d"))
        XCTAssertFalse(position.canGoNext)
        XCTAssertNil(position.nextID)
        XCTAssertFalse(position.next())
        XCTAssertEqual(position.current, "d")
        XCTAssertTrue(position.previous())
        XCTAssertEqual(position.current, "c")

        position = try XCTUnwrap(NearbyViewerPosition(ids: ids, opening: "a"))
        XCTAssertFalse(position.canGoPrevious)
        XCTAssertFalse(position.previous())
        XCTAssertEqual(position.current, "a")
        XCTAssertTrue(position.next())
        XCTAssertEqual(position.current, "b")
    }

    func testSelectJumpsOnlyToOtherKnownPhoto() throws {
        var position = try XCTUnwrap(NearbyViewerPosition(ids: ids, opening: "a"))
        XCTAssertTrue(position.select("d"))
        XCTAssertEqual(position.current, "d")
        XCTAssertFalse(position.select("d"), "already shown")
        XCTAssertFalse(position.select("zz"))
        XCTAssertEqual(position.current, "d")
    }

    func testSinglePhotoHasNoNeighbours() throws {
        let position = try XCTUnwrap(NearbyViewerPosition(ids: ["only"], opening: "only"))
        XCTAssertFalse(position.canGoNext)
        XCTAssertFalse(position.canGoPrevious)
        XCTAssertEqual(position.positionText, "1 of 1")
    }

    // MARK: What the heart may do under each access level

    func testAccessFromAuthorizationStatus() {
        XCTAssertEqual(NearbyFavoriteAccess(.authorized), .allowed)
        XCTAssertEqual(NearbyFavoriteAccess(.limited), .allowed)
        XCTAssertEqual(NearbyFavoriteAccess(.denied), .denied)
        XCTAssertEqual(NearbyFavoriteAccess(.restricted), .denied)
        XCTAssertEqual(NearbyFavoriteAccess(.notDetermined), .notAsked)
    }

    func testAddOnlyAccessIsNamed() {
        XCTAssertEqual(NearbyFavoriteAccess(readWrite: .denied, addOnly: .authorized), .addOnly)
        XCTAssertEqual(NearbyFavoriteAccess(readWrite: .notDetermined, addOnly: .authorized), .addOnly)
        XCTAssertEqual(NearbyFavoriteAccess(readWrite: .limited, addOnly: .authorized), .allowed)
        XCTAssertEqual(NearbyFavoriteAccess(readWrite: .denied, addOnly: .denied), .denied)
    }

    func testOnlyAllowedCanChangeAndOthersSayWhy() {
        XCTAssertTrue(NearbyFavoriteAccess.allowed.canChange)
        XCTAssertNil(NearbyFavoriteAccess.allowed.reason)
        for access in [NearbyFavoriteAccess.addOnly, .denied, .notAsked] {
            XCTAssertFalse(access.canChange)
            XCTAssertFalse((access.reason ?? "").isEmpty, "\(access) needs a plain reason")
        }
        XCTAssertTrue(NearbyFavoriteAccess.addOnly.reason?.contains("only add") == true)
    }

    // MARK: Favorite toggle state

    func testToggleShowsAtOnceAndStaysOnSuccess() {
        var state = NearbyFavoriteState(confirmed: ["a": false])
        XCTAssertEqual(state.begin("a", access: .allowed), true)
        XCTAssertTrue(state.isFavorite("a"))
        XCTAssertTrue(state.isPending("a"))
        state.finish("a", succeeded: true)
        XCTAssertTrue(state.isFavorite("a"))
        XCTAssertFalse(state.isPending("a"))
    }

    func testToggleGoesBackOnFailure() {
        var state = NearbyFavoriteState(confirmed: ["a": true])
        XCTAssertEqual(state.begin("a", access: .allowed), false)
        XCTAssertFalse(state.isFavorite("a"))
        state.finish("a", succeeded: false)
        XCTAssertTrue(state.isFavorite("a"))
    }

    func testSecondTapWaitsAndNoAccessDoesNothing() {
        var state = NearbyFavoriteState(confirmed: ["a": false])
        XCTAssertNotNil(state.begin("a", access: .allowed))
        XCTAssertNil(state.begin("a", access: .allowed), "a change is still on its way")
        XCTAssertNil(state.begin("b", access: .addOnly))
        XCTAssertNil(state.begin("b", access: .denied))
        XCTAssertFalse(state.isFavorite("b"))
        XCTAssertFalse(state.isPending("b"))
    }

    func testRefreshKeepsPendingHeart() {
        var state = NearbyFavoriteState(confirmed: ["a": false, "b": false])
        _ = state.begin("a", access: .allowed)
        state.refresh(["a": false, "b": true])
        XCTAssertTrue(state.isFavorite("a"), "pending change wins until Photos answers")
        XCTAssertTrue(state.isFavorite("b"), "a Favorite made elsewhere shows")
    }

    func testFavoriteWording() {
        XCTAssertEqual(NearbyFavoriteWording.label(isFavorite: false), "Favorite")
        XCTAssertEqual(NearbyFavoriteWording.label(isFavorite: true), "Remove from Favorites")
        XCTAssertEqual(NearbyFavoriteWording.symbol(isFavorite: true), "heart.fill")
        XCTAssertEqual(NearbyFavoriteWording.symbol(isFavorite: false), "heart")
        XCTAssertEqual(NearbyFavoriteWording.failure(adding: true, detail: nil), "Could not add this photo to Favorites.")
        XCTAssertEqual(NearbyFavoriteWording.failure(adding: false, detail: "Busy."),
                       "Could not remove this photo from Favorites. Busy.")
    }

    // MARK: Badges, labels and title

    func testDurationText() {
        XCTAssertEqual(NearbyBadgeText.duration(0), "0:00")
        XCTAssertEqual(NearbyBadgeText.duration(15.4), "0:15")
        XCTAssertEqual(NearbyBadgeText.duration(723), "12:03")
        XCTAssertEqual(NearbyBadgeText.duration(3723), "1:02:03")
        XCTAssertEqual(NearbyBadgeText.duration(-3), "0:00")
    }

    func testCellLabel() {
        var info = NearbyItemInfo()
        info.isFavorite = true
        XCTAssertEqual(NearbyBadgeText.cellLabel(info: info, isTarget: true, time: "14:05"), "This photo, Favorite, 14:05")
        info.isFavorite = false
        info.isVideo = true
        info.duration = 15
        XCTAssertEqual(NearbyBadgeText.cellLabel(info: info, isTarget: false, time: nil), "Video, 0:15")
        XCTAssertEqual(NearbyBadgeText.cellLabel(info: NearbyItemInfo(isBurst: true), isTarget: false, time: nil), "Burst photo")
        XCTAssertEqual(NearbyBadgeText.cellLabel(info: nil, isTarget: false, time: nil), "Photo")
    }

    func testVideosCannotBeEdited() {
        XCTAssertTrue(NearbyItemInfo().canEdit)
        XCTAssertFalse(NearbyItemInfo(isVideo: true).canEdit)
    }

    func testViewerTitle() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US_POSIX")
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 18)))
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 9, minute: 5)))
        let yesterday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 9, hour: 9)))
        let earlier = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 9)))

        let first = NearbyViewerTitle.parts(date: today, now: now, calendar: calendar, locale: locale)
        XCTAssertEqual(first.title, "Today")
        XCTAssertFalse(first.subtitle.isEmpty)
        XCTAssertEqual(NearbyViewerTitle.parts(date: yesterday, now: now, calendar: calendar, locale: locale).title, "Yesterday")
        let old = NearbyViewerTitle.parts(date: earlier, now: now, calendar: calendar, locale: locale)
        XCTAssertTrue(old.title.contains("2026"), old.title)
        XCTAssertTrue(old.title.contains("March"), old.title)
        XCTAssertEqual(NearbyViewerTitle.parts(date: nil, now: now).title, "Photo")
    }

    func testSampleScreensExist() {
        XCTAssertEqual(SampleScreen(rawValue: "nearby-photos"), .nearbyPhotos)
        XCTAssertEqual(SampleScreen(rawValue: "nearby-viewer"), .nearbyViewer)
    }
}
