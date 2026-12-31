import XCTest
@testable import CameraTransfer

/// Cull's shares through the one sharing flow: the iCloud download rule (Cull's setting) and opening
/// straight on Review Before Sharing. Synthetic identifiers only.
final class ShareFlowOptionsTests: XCTestCase {
    private let photo = ShareItem.asset("ASSET-1/L0/001", isVideo: false)
    private let video = ShareItem.asset("ASSET-2/L0/001", isVideo: true)
    private let file = ShareItem.file(URL(fileURLWithPath: "/tmp/sample/P0000001.JPG"), isVideo: false)

    func testPhotoDownloadsOnlyWhenTheSettingIsOn() {
        XCTAssertTrue(ShareICloudRule.downloads(photo, allowed: true))
        XCTAssertFalse(ShareICloudRule.downloads(photo, allowed: false))
    }

    func testVideosFilesAndTextNeverDownload() {
        XCTAssertFalse(ShareICloudRule.downloads(video, allowed: true))
        XCTAssertFalse(ShareICloudRule.downloads(file, allowed: true))
        XCTAssertFalse(ShareICloudRule.downloads(.text("A list"), allowed: true))
    }

    func testMissingWordingSaysWhy() {
        XCTAssertEqual(ShareICloudRule.missing("P0000001.JPG", triedICloud: false), "P0000001.JPG: not on this device")
        XCTAssertEqual(ShareICloudRule.missing("P0000001.JPG", triedICloud: true), "P0000001.JPG: could not be downloaded from iCloud")
    }

    private let shared = [(id: "ALBUM-1", title: "First Album"), (id: "ALBUM-2", title: "Second Album")]
    private let plain = [(id: "ALBUM-3", title: "Plain Album")]

    func testNothingIsSelectedWithoutALastUsedAlbum() {
        XCTAssertNil(ShareFlowStart.initialDestination(hasMedia: true, lastUsed: nil, sharedAlbums: shared, albums: plain),
                     "the first album in the list is never chosen for you")
        XCTAssertEqual(ShareFlowStart.reviewButtonTitle(chosen: false), "Choose Where to Share")
        XCTAssertEqual(ShareFlowStart.reviewButtonTitle(chosen: true), "Review Before Sharing")
    }

    func testTheLastUsedAlbumIsSelectedWhenItStillExists() {
        XCTAssertEqual(ShareFlowStart.initialDestination(hasMedia: true, lastUsed: ShareLastUsed(id: "ALBUM-2", shared: true),
                                                         sharedAlbums: shared, albums: plain),
                       .sharedAlbum(id: "ALBUM-2", title: "Second Album"))
        XCTAssertEqual(ShareFlowStart.initialDestination(hasMedia: true, lastUsed: ShareLastUsed(id: "ALBUM-3", shared: false),
                                                         sharedAlbums: shared, albums: plain),
                       .photosAlbum(id: "ALBUM-3", title: "Plain Album"))
        XCTAssertNil(ShareFlowStart.initialDestination(hasMedia: true, lastUsed: ShareLastUsed(id: "GONE", shared: true),
                                                       sharedAlbums: shared, albums: plain), "a deleted album is not selected")
        XCTAssertNil(ShareFlowStart.initialDestination(hasMedia: true, lastUsed: ShareLastUsed(id: "ALBUM-3", shared: true),
                                                       sharedAlbums: shared, albums: plain), "a plain album is not a Shared Album")
        XCTAssertEqual(ShareFlowStart.initialDestination(hasMedia: false, lastUsed: nil, sharedAlbums: shared, albums: plain), .otherApps)
    }

    func testOnlyExistingAlbumsAreRemembered() {
        let suite = "ShareFlowOptionsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        ShareLastUsed.save(.otherApps, to: defaults)
        ShareLastUsed.save(.newSharedAlbum, to: defaults)
        ShareLastUsed.save(.newPhotosAlbum(title: "Sample"), to: defaults)
        XCTAssertNil(ShareLastUsed.load(defaults))
        ShareLastUsed.save(.sharedAlbum(id: "ALBUM-1", title: "First Album"), to: defaults)
        XCTAssertEqual(ShareLastUsed.load(defaults), ShareLastUsed(id: "ALBUM-1", shared: true))
        ShareLastUsed.save(.photosAlbum(id: "ALBUM-3", title: "Plain Album"), to: defaults)
        XCTAssertEqual(ShareLastUsed.load(defaults), ShareLastUsed(id: "ALBUM-3", shared: false))
    }
}
