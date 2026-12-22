import XCTest
@testable import CameraTransfer

/// The Cull image store is shared by every session (the Cull tab, Best Photos, Print Picks, Wildlife Log).
/// Closing one session removes its own images only; a memory warning still empties everything.
@MainActor
final class CullImageStoreSessionTests: XCTestCase {
    private func item() -> CullItem {
        CullTestSupport.item("STORE-\(UUID().uuidString)")
    }

    func testClosingOneSessionKeepsTheOtherSessionsImages() async {
        let cullTab = CullImageCache()
        let bestPhotos = CullImageCache()
        let mine = item()
        let theirs = item()
        let source = FakeCullSource(items: [mine, theirs])
        _ = await cullTab.thumbnail(for: mine, source: source)
        let shown = await cullTab.display(for: mine, source: source)
        XCTAssertNotNil(shown)
        _ = await cullTab.reducedImage(for: mine, source: source)
        _ = await bestPhotos.thumbnail(for: theirs, source: source)
        _ = await bestPhotos.display(for: theirs, source: source)

        bestPhotos.removeAll()
        XCTAssertNil(bestPhotos.cachedThumbnail(theirs.id), "the closed session's images go")
        XCTAssertNil(bestPhotos.cachedDisplay(theirs.id))
        XCTAssertNotNil(cullTab.cachedThumbnail(mine.id), "the Cull tab keeps its thumbnails")
        XCTAssertNotNil(cullTab.cachedDisplay(mine.id), "and the photo it shows")
        XCTAssertNotNil(cullTab.cachedReduced(mine.id))

        bestPhotos.releaseNeighbours()
        XCTAssertNotNil(cullTab.cachedReduced(mine.id), "another screen's neighbours stay")
        cullTab.releaseNeighbours()
        XCTAssertNil(cullTab.cachedReduced(mine.id))
        cullTab.removeAll()
        XCTAssertNil(cullTab.cachedThumbnail(mine.id))
    }

    func testAMemoryWarningStillEmptiesTheWholeStore() async {
        let cache = CullImageCache()
        let photo = item()
        let source = FakeCullSource(items: [photo])
        _ = await cache.thumbnail(for: photo, source: source)
        _ = await cache.display(for: photo, source: source)
        XCTAssertNotNil(cache.cachedDisplay(photo.id))
        CullImageStore.shared.releaseForMemoryWarning()
        XCTAssertNil(cache.cachedDisplay(photo.id))
        XCTAssertNil(cache.cachedThumbnail(photo.id))
    }
}
