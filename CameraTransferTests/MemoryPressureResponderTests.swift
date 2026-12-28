import XCTest
import UIKit
import CoreImage
@testable import CameraTransfer

/// The one memory-pressure responder (`ImageCacheRegistry`): a memory warning, the system memory-pressure
/// event and going to the background empty every registered cache and let every registered holder (models,
/// Core Image caches, a video renderer's decoded stills) go of what it can rebuild; the next request rebuilds
/// the same result.
final class MemoryPressureResponderTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    private final class Holder {}

    /// RGBA8 pixels of `image`, to compare two renders of the same thing.
    private static func pixels(_ image: CGImage) -> Data {
        let width = image.width, height = image.height
        var data = Data(count: width * height * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return data
    }

    private static func solid(side: Int) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()!
    }

    // MARK: The responder

    func testTheSharedResponderListensToTheSystemMemoryPressureEvent() {
        XCTAssertTrue(ImageCacheRegistry.shared.listensToSystemPressure,
                      "the system event comes in the background, before iOS ends the app")
        XCTAssertFalse(ImageCacheRegistry(center: NotificationCenter()).listensToSystemPressure, "a test registry does not")
    }

    func testAHolderIsReleasedOnAWarningAndInTheBackgroundForAsLongAsItLives() {
        let center = NotificationCenter()
        let registry = ImageCacheRegistry(center: center)
        let released = Counter()
        var holder: Holder? = Holder()
        registry.register(owner: holder!, name: "holder") { released.increment() }
        XCTAssertEqual(registry.registeredNames, ["holder"])
        XCTAssertEqual(registry.registered.count, 0, "a holder is not a cache with a byte limit")

        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertEqual(released.count, 1)
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(released.count, 2)
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertEqual(released.count, 2, "coming back loads nothing by itself")
        XCTAssertEqual(registry.releaseCount, 2)

        holder = nil
        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertEqual(released.count, 2, "a holder that is gone is not called")
        XCTAssertTrue(registry.registeredNames.isEmpty)
    }

    func testRegisteringTheSameHolderTwiceKeepsOneEntry() {
        let registry = ImageCacheRegistry(center: NotificationCenter())
        let holder = Holder()
        let released = Counter()
        registry.register(owner: holder, name: "h") { released.increment() }
        registry.register(owner: holder, name: "h") { released.increment() }
        registry.releaseAll()
        XCTAssertEqual(released.count, 1)
    }

    // MARK: Photo editor caches

    func testEditorBrushMasksAreBoundedEmptiedAndDrawnAgainTheSame() throws {
        let stroke = PhotoEditBrushStroke(points: [PhotoEditBrushPoint(x: 0.1, y: 0.5), PhotoEditBrushPoint(x: 0.9, y: 0.5)],
                                          radius: 0.08, feather: 0.2, flow: 1)
        let size = CGSize(width: 300, height: 200)
        let first = try XCTUnwrap(PhotoEditBrushRaster.image(strokes: [stroke], size: size))
        XCTAssertTrue(PhotoEditBrushRaster.image(strokes: [stroke], size: size) === first, "kept while memory is free")
        XCTAssertTrue(ImageCacheRegistry.shared.registered.contains { $0.name == "Editor brush masks" && $0.costLimit == PhotoEditBrushRaster.cacheCostLimit })

        ImageCacheRegistry.shared.releaseAll()
        let again = try XCTUnwrap(PhotoEditBrushRaster.image(strokes: [stroke], size: size))
        XCTAssertFalse(again === first, "let go, then drawn again")
        XCTAssertEqual(Self.pixels(again), Self.pixels(first), "the same mask")
    }

    func testEditorTextLayersAreBoundedInBytesEmptiedAndDrawnAgainTheSame() throws {
        let content = PhotoEditTextContent(text: "Hello", size: 0.2)
        let size = CGSize(width: 200, height: 60)
        let first = try XCTUnwrap(PhotoEditLayerDrawing.text(content, size: size, photoShortSide: 300))
        XCTAssertTrue(PhotoEditLayerDrawing.text(content, size: size, photoShortSide: 300) === first)
        // Before: 32 layers of up to 4096 px (64 MB each), with no limit in bytes.
        XCTAssertTrue(ImageCacheRegistry.shared.registered.contains { $0.name == "Editor text and shapes" && $0.costLimit == 128 * 1_048_576 })
        XCTAssertEqual(PhotoEditLayerDrawing.cost(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 10, height: 5))), 200)

        ImageCacheRegistry.shared.releaseAll()
        let again = try XCTUnwrap(PhotoEditLayerDrawing.text(content, size: size, photoShortSide: 300))
        XCTAssertFalse(again === first, "let go, then drawn again")
        XCTAssertEqual(again.extent, first.extent)
        let context = CIContext()
        let a = try XCTUnwrap(context.createCGImage(first, from: first.extent))
        let b = try XCTUnwrap(context.createCGImage(again, from: again.extent))
        XCTAssertEqual(Self.pixels(a), Self.pixels(b), "the same drawing")
    }

    func testEditorColourTablesAreEmptiedAndMadeAgainTheSame() {
        let made = Counter()
        let key = "pressure-test-\(UUID().uuidString)"
        let make: () -> Data = { made.increment(); return Data(repeating: 7, count: 1024) }
        let first = PhotoEditLUT.cached(key: key, dimension: 8, make: make)
        _ = PhotoEditLUT.cached(key: key, dimension: 8, make: make)
        XCTAssertEqual(made.count, 1)
        XCTAssertTrue(ImageCacheRegistry.shared.registered.contains { $0.name == "Editor colour tables" })

        ImageCacheRegistry.shared.releaseAll()
        let again = PhotoEditLUT.cached(key: key, dimension: 8, make: make)
        XCTAssertEqual(made.count, 2, "made again after the memory went")
        XCTAssertEqual(again, first)
    }

    func testPhotoEditorRenderCachesAreClearedAndTheNextRenderIsTheSame() throws {
        let service = PhotoEditRenderService(context: CIContext())
        let image = CIImage(cgImage: Self.solid(side: 16))
        let before = try XCTUnwrap(service.bitmap(image, measure: false))
        let clears = service.cacheClears
        ImageCacheRegistry.shared.releaseAll()
        XCTAssertEqual(service.cacheClears, clears + 1)
        let after = try XCTUnwrap(service.bitmap(image, measure: false))
        XCTAssertEqual(after.pixels, before.pixels)
    }

    // MARK: Video editor

    func testTheVideoRendererLetsDecodedStillsGoAndDecodesTheSameAgain() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Pressure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = EditorFrameRenderer()
        let decoded = Counter()
        renderer.decodeStill = { url in
            decoded.increment()
            return EditorStillFiles.decode(url)
        }
        let ref = EditorMediaRef.file(folder.appendingPathComponent("photo.jpg").path)
        let url = try EditorStillFiles.write(Self.solid(side: 32), named: "still", in: folder)
        renderer.setStill(file: EditorStillFiles.File(url: url, owned: false), for: ref)
        let first = try XCTUnwrap(renderer.still(ref))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(renderer.decodedStillCount, 1)

        ImageCacheRegistry.shared.releaseAll()
        XCTAssertEqual(renderer.decodedStillCount, 0, "let go on memory pressure and in the background")
        XCTAssertEqual(renderer.drawnTextCount, 0)
        let again = try XCTUnwrap(renderer.still(ref))
        XCTAssertEqual(decoded.count, 2, "decoded again from its file")
        XCTAssertEqual(again.extent, first.extent)
        withExtendedLifetime(renderer) {}
    }

    // MARK: Models

    func testAnAssessmentModelIsLetGoAndLoadsAgainForTheSameScore() throws {
        let model = AssessmentModel(info: .nimaAesthetic)
        guard model.isAvailable else { throw XCTSkip("model not in this build") }
        let grey = try XCTUnwrap(AssessmentModels.greyImage())
        let first = model.score(grey)
        guard model.isLoaded else { throw XCTSkip("the model does not load on this simulator") }

        ImageCacheRegistry.shared.releaseAll()
        XCTAssertFalse(model.isLoaded, "let go when no photo is being scored")
        let again = model.score(grey)
        XCTAssertTrue(model.isLoaded, "loaded again for the next photo")
        XCTAssertEqual(again, first)
        XCTAssertFalse(model.unloadIfIdle() && model.unloadIfIdle(), "a second release has nothing to let go")
    }
}
