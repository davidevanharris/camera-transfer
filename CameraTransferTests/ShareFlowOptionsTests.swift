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

    func testOpensReviewOnceWhenASharedAlbumIsPreselected() {
        let album = ShareDestination.sharedAlbum(id: "ALBUM-1", title: "Sample Album")
        XCTAssertTrue(ShareFlowStart.opensReview(asked: true, destination: album, alreadyOpened: false))
        XCTAssertFalse(ShareFlowStart.opensReview(asked: true, destination: album, alreadyOpened: true), "Back must not reopen it")
        XCTAssertFalse(ShareFlowStart.opensReview(asked: false, destination: album, alreadyOpened: false))
    }

    func testStaysOnTheChoiceWithoutASharedAlbum() {
        XCTAssertFalse(ShareFlowStart.opensReview(asked: true, destination: nil, alreadyOpened: false))
        XCTAssertFalse(ShareFlowStart.opensReview(asked: true, destination: .otherApps, alreadyOpened: false))
        XCTAssertFalse(ShareFlowStart.opensReview(asked: true, destination: .newSharedAlbum, alreadyOpened: false))
        XCTAssertFalse(ShareFlowStart.opensReview(asked: true, destination: .photosAlbum(id: "ALBUM-2", title: "Sample"), alreadyOpened: false))
    }
}
