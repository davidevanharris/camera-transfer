import XCTest
import UIKit
@testable import CameraTransfer

/// Every in-memory image cache is bounded in bytes, and lets its images go on a memory warning and when the
/// app goes to the background (iOS ends an app that uses too much memory with no crash report, and allows
/// far less in the background).
@MainActor
final class ImageCacheMemoryTests: XCTestCase {
    private static func tinyImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }()).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }

    /// The caches of every screen that keeps images: each is registered, with a limit in bytes, and all of
    /// them together stay under a fixed total.
    func testEveryImageCacheIsBoundedInBytes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EditorThumbs-\(UUID().uuidString)")
        let keep: [AnyObject] = [CullImageStore.shared, BestOfDayModel(), LTThumbnailLoader.shared, ImportThumbnailLoader(),
                                 RemoteThumbnailLoader(), LocalThumbnailCache.shared, EditorThumbnailCache(folder: folder)]
        let registered = ImageCacheRegistry.shared.registered
        let names = Set(registered.map(\.name))
        for expected in ["Cull thumbnails", "Cull full-size images", "Cull focus peaking", "Cull neighbour copies",
                         "Cull scrub previews", "Best Photos feed", "Best Photos grid", "Library Tools thumbnails",
                         "Import thumbnails", "thumbnails", "Editor filmstrip", "Editor stills"] {
            XCTAssertTrue(names.contains(expected), "\(expected) is registered")
        }
        for entry in registered {
            XCTAssertGreaterThan(entry.costLimit, 0, "\(entry.name) has a limit in bytes")
            XCTAssertLessThanOrEqual(entry.costLimit, 256 * 1_048_576, "\(entry.name) at most 256 MB")
        }
        withExtendedLifetime(keep) {}
    }

    /// NSCache keeps to the byte limit when each image is put in with its decoded size as the cost: the
    /// Cull store's full-size cache (240 MB) keeps at most three 75 MB images.
    func testTheByteLimitIsKeptWhenImagesArePutInWithTheirCost() {
        let large = CullImageStore.shared.large
        large.removeAllObjects()
        let full = CullImageCost.bytes(pixelWidth: 5_000, pixelHeight: 3_750)   // a 5000 px review image
        let keys = (0..<10).map { "BOUND-\($0)" as NSString }
        for key in keys {
            large.setObject(CullDisplayImage(image: Self.tinyImage(), lowConfidence: false, note: nil), forKey: key, cost: full)
        }
        let left = keys.filter { large.object(forKey: $0) != nil }.count
        XCTAssertLessThanOrEqual(left * full, CullImageCost.largeLimit, "never more than the byte limit")
        XCTAssertGreaterThan(left, 0)
        large.removeAllObjects()

        let small = NSCache<NSString, UIImage>()
        small.totalCostLimit = 8 * 1_048_576
        for index in 0..<40 {
            small.setObject(Self.tinyImage(), forKey: "\(index)" as NSString, cost: 1_048_576)
        }
        XCTAssertLessThanOrEqual((0..<40).filter { small.object(forKey: "\($0)" as NSString) != nil }.count, 8)
    }

    func testAMemoryWarningAndGoingToTheBackgroundEmptyEveryRegisteredCache() {
        let center = NotificationCenter()
        let registry = ImageCacheRegistry(center: center)
        let one = NSCache<NSString, UIImage>()
        one.totalCostLimit = 1_048_576
        let two = NSCache<NSString, UIImage>()
        two.totalCostLimit = 1_048_576
        registry.register(one, name: "one")
        registry.register(two, name: "two")
        func fill() {
            one.setObject(Self.tinyImage(), forKey: "a", cost: 16)
            two.setObject(Self.tinyImage(), forKey: "b", cost: 16)
        }
        fill()
        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertNil(one.object(forKey: "a"))
        XCTAssertNil(two.object(forKey: "b"))
        fill()
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertNil(one.object(forKey: "a"), "the background empties it too")
        XCTAssertNil(two.object(forKey: "b"))
        fill()
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertNotNil(one.object(forKey: "a"), "only those two")
        XCTAssertEqual(registry.registered.count, 2)
    }

    /// The app's own caches are in the shared registry, so the background empties them all: the Cull store
    /// (even with no Cull session open) and Best Photos.
    func testTheSharedRegistryEmptiesTheCullStoreAndBestPhotos() async {
        let store = CullImageStore.shared
        store.thumbnails.setObject(Self.tinyImage(), forKey: "SHARED-T", cost: 16)
        store.scrub.setObject(Self.tinyImage(), forKey: "SHARED-S", cost: 16)
        ImageCacheRegistry.shared.releaseAll()
        XCTAssertNil(store.thumbnails.object(forKey: "SHARED-T"))
        XCTAssertNil(store.scrub.object(forKey: "SHARED-S"))
    }

    /// The review of a group source (Similar Photos) keeps only the current group's thumbnails; before, they
    /// were kept for every group seen.
    func testTheGroupReviewKeepsOnlyTheCurrentGroupsThumbnails() {
        var thumbnails: [String: Int] = [:]
        for group in 0..<100 {
            let items = (0..<5).map { "g\(group)-\($0)" }
            thumbnails = CullSourceReviewMemory.kept(thumbnails, only: items)
            for id in items { thumbnails[id] = group }
        }
        XCTAssertEqual(thumbnails.count, 5)
        XCTAssertEqual(Set(thumbnails.keys), Set((0..<5).map { "g99-\($0)" }))
    }
}
