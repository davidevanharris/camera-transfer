import XCTest
import AVFoundation
import CoreImage
@testable import CameraTransfer

/// Photos in a video project (a slideshow) are never all decoded at once: the builder fetches them one at a
/// time into files at the output's size, and the renderer decodes a photo only when a frame shows it,
/// keeping at most `EditorFrameRenderer.stillCacheLimit` decoded. Synthetic images only.
final class VideoEditorStillMemoryTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("editor-stills-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    /// Hands out small solid images and counts how many are asked for, and how many at the same time.
    private final class CountingProvider: EditorAssetProviding, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var calls = 0
        private(set) var maxInFlight = 0
        private var inFlight = 0
        let version: String?

        init(version: String?) { self.version = version }

        func asset(for ref: EditorMediaRef, reversed: Bool, preview: Bool) async throws -> AVAsset {
            throw EditorMediaError.noVideo
        }

        func still(for ref: EditorMediaRef, maxPixelSize: CGFloat) async throws -> CGImage {
            lock.lock()
            calls += 1
            inFlight += 1
            maxInFlight = max(maxInFlight, inFlight)
            lock.unlock()
            await Task.yield()
            lock.lock()
            inFlight -= 1
            lock.unlock()
            return VideoEditorStillMemoryTests.solid(side: Int(min(maxPixelSize, 64)))
        }

        func stillVersion(for ref: EditorMediaRef) -> String? { version }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// An opaque image (no alpha channel), like a camera photo.
    static func solid(side: Int) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()!
    }

    private func refs(_ count: Int) -> [EditorMediaRef] {
        (0..<count).map { .file(folder.appendingPathComponent("photo-\($0).jpg").path) }
    }

    func testRendererDecodesStillFilesOnlyWhenShownAndKeepsAFew() throws {
        let renderer = EditorFrameRenderer()
        let decoded = Counter()
        renderer.decodeStill = { url in
            decoded.increment()
            return EditorStillFiles.decode(url)
        }
        let photos = refs(40)
        for (index, ref) in photos.enumerated() {
            let url = try EditorStillFiles.write(Self.solid(side: 32), named: "still-\(index)", in: folder)
            renderer.setStill(file: EditorStillFiles.File(url: url, owned: false), for: ref)
        }
        XCTAssertEqual(decoded.count, 0, "nothing is decoded until a frame needs it")
        XCTAssertEqual(renderer.decodedStillCount, 0)

        // A slideshow played through: many frames per photo, photos in order.
        for ref in photos {
            for _ in 0..<5 {
                XCTAssertNotNil(renderer.still(ref))
                XCTAssertLessThanOrEqual(renderer.decodedStillCount, EditorFrameRenderer.stillCacheLimit)
            }
        }
        XCTAssertEqual(decoded.count, 40, "each photo is decoded once while it is on screen, not once per frame")
        XCTAssertEqual(renderer.decodedStillCount, EditorFrameRenderer.stillCacheLimit)

        // A photo shown long ago was let go and is decoded again from its file.
        XCTAssertNotNil(renderer.still(photos[0]))
        XCTAssertEqual(decoded.count, 41)
    }

    func testOwnedStillFilesGoWithTheirRenderer() throws {
        let url = try EditorStillFiles.write(Self.solid(side: 16), named: "owned", in: folder)
        do {
            let renderer = EditorFrameRenderer()
            renderer.setStill(file: EditorStillFiles.File(url: url, owned: true), for: refs(1)[0])
            XCTAssertNotNil(renderer.still(refs(1)[0]))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "a file written for one build is removed with it")
    }

    func testStillWithTransparencyKeepsIt() throws {
        let image = CIImage(color: CIColor(red: 1, green: 0, blue: 0, alpha: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        let cg = try XCTUnwrap(CIContext().createCGImage(image, from: image.extent))
        let url = try EditorStillFiles.write(cg, named: "overlay", in: folder)
        XCTAssertEqual(url.pathExtension, "png", "an overlay photo keeps its transparency")
        let opaque = try EditorStillFiles.write(Self.solid(side: 8), named: "opaque", in: folder)
        XCTAssertEqual(opaque.pathExtension, "jpg")
        // An alpha channel that is fully opaque (how Photos hands over a rotated photo) is still a JPEG.
        let opaqueWithAlpha = CIImage(color: CIColor(red: 0, green: 1, blue: 0, alpha: 1)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        let cgOpaqueWithAlpha = try XCTUnwrap(CIContext().createCGImage(opaqueWithAlpha, from: opaqueWithAlpha.extent))
        XCTAssertTrue(EditorStillFiles.isOpaque(cgOpaqueWithAlpha))
        XCTAssertFalse(EditorStillFiles.isOpaque(cg))
        XCTAssertEqual(try EditorStillFiles.write(cgOpaqueWithAlpha, named: "opaque-alpha", in: folder).pathExtension, "jpg")
    }

    func testBuildingAFortyPhotoSlideshowFetchesOneAtATimeAndHoldsNoneDecoded() async throws {
        var project = EditorProject(title: "Slideshow")
        project.settings.renderWidth = 128
        project.settings.renderHeight = 96
        let photos = refs(40)
        project.clips = photos.map { EditorClip.photo($0, duration: EditorTime(seconds: 0.5)) }
        let plan = EditorRenderPlanner.plan(project)
        XCTAssertEqual(Set(plan.stills.map(\.cacheKey)).count, 40)

        let version = "test-\(UUID().uuidString)"
        let stillSize = EditorCompositionBuilder.stillPixelSize(renderSize: CGSize(width: 128, height: 96), preview: false)
        defer {
            for ref in photos {
                let name = EditorStillFiles.name(for: ref, version: version, maxPixelSize: stillSize)
                for ext in ["jpg", "png"] {
                    try? FileManager.default.removeItem(at: EditorStillFiles.folder.appendingPathComponent(name).appendingPathExtension(ext))
                }
            }
        }
        let provider = CountingProvider(version: version)
        let built = try await EditorCompositionBuilder.build(plan, provider: provider, preview: false)
        XCTAssertEqual(built.warnings, [])
        XCTAssertEqual(provider.calls, 40)
        XCTAssertEqual(provider.maxInFlight, 1, "photos are fetched one at a time")
        XCTAssertEqual(built.renderer.decodedStillCount, 0, "building keeps no photo decoded")
        for ref in photos { XCTAssertTrue(built.renderer.hasStill(ref)) }

        // Rendering the slideshow decodes photos as they come and never holds more than a few.
        for ref in photos {
            XCTAssertNotNil(built.renderer.still(ref))
            XCTAssertLessThanOrEqual(built.renderer.decodedStillCount, EditorFrameRenderer.stillCacheLimit)
        }

        // A rebuild (every edit makes one) reuses the files of unchanged photos.
        let again = try await EditorCompositionBuilder.build(plan, provider: provider, preview: false)
        XCTAssertEqual(provider.calls, 40, "unchanged photos are not fetched again")
        XCTAssertNotNil(again.renderer.still(photos[39]))
    }
}
