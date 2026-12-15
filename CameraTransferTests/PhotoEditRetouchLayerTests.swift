import XCTest
import CoreImage
import simd
@testable import CameraTransfer

/// Retouching and layers on generated images.
final class PhotoEditRetouchLayerTests: XCTestCase {
    private let context = PhotoEditRenderService.shared.context
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private let size = CGSize(width: 120, height: 80)

    private func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CIColor {
        CIColor(red: r, green: g, blue: b, alpha: a, colorSpace: srgb)!
    }

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
        CIImage(color: colour(r, g, b)).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Grey with a dark spot at (0.3, 0.5).
    private func spotted() -> CIImage {
        let spot = CIImage(color: colour(0.05, 0.05, 0.05)).cropped(to: CGRect(x: 32, y: 36, width: 8, height: 8))
        return spot.composited(over: solid(0.6, 0.6, 0.6))
    }

    private func pixel(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> SIMD4<Float> {
        var p = [Float](repeating: 0, count: 4)
        let e = image.extent
        p.withUnsafeMutableBytes { raw in
            context.render(image, toBitmap: raw.baseAddress!, rowBytes: 16, bounds: CGRect(x: e.minX + x * e.width, y: e.minY + (1 - y) * e.height, width: 1, height: 1),
                           format: .RGBAf, colorSpace: srgb)
        }
        return SIMD4(p[0], p[1], p[2], p[3])
    }

    private func render(_ image: CIImage, layerImages: [String: CIImage] = [:], _ edit: (inout PhotoEditDocument) -> Void) -> CIImage {
        var doc = PhotoEditDocument()
        edit(&doc)
        var options = PhotoEditRenderOptions(fullSize: image.extent.size)
        options.layerImages = layerImages
        return PhotoEditRenderer.render(doc, source: image, options: options)
    }

    // MARK: Retouch

    func testCloneAndHealCoverASpot() {
        let image = spotted()
        XCTAssertLessThan(pixel(image, 0.3, 0.5).x, 0.1)
        for kind in [PhotoEditRetouchOperation.Kind.clone, .heal, .spot] {
            let out = render(image) {
                $0.retouch = [PhotoEditRetouchOperation(kind: kind, target: PhotoEditPoint(0.3, 0.5), source: PhotoEditPoint(0.7, 0.5), radius: 0.06, feather: 0.3)]
            }
            XCTAssertEqual(pixel(out, 0.3, 0.5).x, 0.6, accuracy: 0.06, "\(kind)")
            XCTAssertEqual(pixel(out, 0.9, 0.1).x, 0.6, accuracy: 0.01, "\(kind): elsewhere unchanged")
            XCTAssertEqual(out.extent, image.extent)
        }
    }

    func testHealKeepsTheTargetsBrightness() {
        // Source area is brighter than the target area: clone copies its brightness, heal does not.
        let bright = CIImage(color: colour(0.9, 0.9, 0.9)).cropped(to: CGRect(x: 60, y: 0, width: 60, height: 80))
        let image = bright.composited(over: solid(0.4, 0.4, 0.4))
        let op = { (kind: PhotoEditRetouchOperation.Kind) in
            PhotoEditRetouchOperation(kind: kind, target: PhotoEditPoint(0.25, 0.5), source: PhotoEditPoint(0.75, 0.5), radius: 0.06, feather: 0.2)
        }
        let cloned = render(image) { $0.retouch = [op(.clone)] }
        let healed = render(image) { $0.retouch = [op(.heal)] }
        XCTAssertGreaterThan(pixel(cloned, 0.25, 0.5).x, 0.8)
        XCTAssertEqual(pixel(healed, 0.25, 0.5).x, 0.4, accuracy: 0.08)
    }

    func testRedEyeRemovesOnlyRed() {
        let pupil = CIImage(color: colour(0.8, 0.1, 0.1)).cropped(to: CGRect(x: 56, y: 36, width: 8, height: 8))
        let image = pupil.composited(over: solid(0.3, 0.5, 0.7))
        let out = render(image) {
            $0.retouch = [PhotoEditRetouchOperation(kind: .redEye, target: PhotoEditPoint(0.5, 0.5), radius: 0.08, feather: 0.2)]
        }
        let fixed = pixel(out, 0.5, 0.5)
        XCTAssertLessThan(fixed.x, 0.3, "red gone")
        let around = pixel(out, 0.5 + 0.06, 0.5)
        XCTAssertEqual(around.z, pixel(image, 0.56, 0.5).z, accuracy: 0.02, "blue surroundings inside the circle unchanged")
        XCTAssertEqual(PhotoEditRetouchRenderer.redness(SIMD3(0.8, 0.1, 0.1)), 1, accuracy: 1e-5)
        XCTAssertEqual(PhotoEditRetouchRenderer.redness(SIMD3(0.5, 0.45, 0.4)), 0, accuracy: 1e-5)
    }

    func testSpotSourceAvoidsBusyAreas() {
        // Left half striped (busy), right half smooth; the spot sits on the boundary's smooth side.
        let w = 100, h = 100
        var pixels = Data(count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let v: UInt8 = x < 50 ? ((x / 2) % 2 == 0 ? 20 : 230) : 128
                pixels[i] = v; pixels[i + 1] = v; pixels[i + 2] = v; pixels[i + 3] = 255
            }
        }
        let chosen = PhotoEditSpotSource.choose(pixels: pixels, width: w, height: h, centre: PhotoEditPoint(0.65, 0.5), radius: 5)
        XCTAssertGreaterThan(chosen.x, 0.55, "the source is in the smooth half")
        XCTAssertGreaterThan(chosen.distance(to: PhotoEditPoint(0.65, 0.5)), 0.05, "not the spot itself")
    }

    // MARK: Layers

    func testShapeAndTextLayersDrawOnThePhoto() {
        let image = solid(0.2, 0.2, 0.2)
        let rect = PhotoEditLayer(name: "Box", content: .shape(PhotoEditShapeContent(kind: .rectangle, stroke: .white, fill: .white, lineWidth: 0.01)),
                                  centre: PhotoEditPoint(0.5, 0.5), width: 0.4, height: 0.4)
        let out = render(image) { $0.layers = [rect] }
        XCTAssertGreaterThan(pixel(out, 0.5, 0.5).x, 0.9)
        XCTAssertEqual(pixel(out, 0.1, 0.1).x, 0.2, accuracy: 0.01)
        var faded = rect
        faded.opacity = 0.5
        let half = pixel(render(image) { $0.layers = [faded] }, 0.5, 0.5).x
        XCTAssertGreaterThan(half, 0.3)
        XCTAssertLessThan(half, 0.9)
        var hidden = rect
        hidden.isVisible = false
        XCTAssertEqual(pixel(render(image) { $0.layers = [hidden] }, 0.5, 0.5).x, 0.2, accuracy: 0.01)
        let text = PhotoEditLayerDrawing.text(PhotoEditTextContent(text: "Hello", size: 0.2), size: CGSize(width: 200, height: 60), photoShortSide: 300)
        XCTAssertNotNil(text)
        XCTAssertEqual(text?.extent.size, CGSize(width: 200, height: 60))
    }

    func testBlendModesAndImageLayers() {
        let image = solid(0.5, 0.5, 0.5)
        let red = CIImage(color: colour(1, 0, 0)).cropped(to: CGRect(x: 0, y: 0, width: 30, height: 30))
        var layer = PhotoEditLayer(name: "Red", content: .image(PhotoEditImageContent(fileName: "red.png")), centre: .centre, width: 1, height: 1)
        let normal = pixel(render(image, layerImages: ["red.png": red]) { $0.layers = [layer] }, 0.5, 0.5)
        XCTAssertGreaterThan(normal.x, 0.95)
        XCTAssertLessThan(normal.y, 0.05)
        layer.blendMode = .multiply
        let multiplied = pixel(render(image, layerImages: ["red.png": red]) { $0.layers = [layer] }, 0.5, 0.5)
        XCTAssertEqual(multiplied.x, 0.5, accuracy: 0.03)
        XCTAssertLessThan(multiplied.y, 0.05)
        layer.blendMode = .screen
        let screened = pixel(render(image, layerImages: ["red.png": red]) { $0.layers = [layer] }, 0.5, 0.5)
        XCTAssertGreaterThan(screened.x, 0.95)
        XCTAssertEqual(screened.y, 0.5, accuracy: 0.03)
        // A missing image is skipped, not drawn as black.
        XCTAssertEqual(pixel(render(image) { $0.layers = [layer] }, 0.5, 0.5).x, 0.5, accuracy: 0.01)
    }

    func testRotatedLayer() {
        let image = solid(0, 0, 0)
        let bar = PhotoEditLayer(name: "Bar", content: .shape(PhotoEditShapeContent(kind: .rectangle, stroke: .white, fill: .white, lineWidth: 0.001)),
                                 centre: .centre, width: 0.9, height: 0.06, rotation: 90)
        let out = render(image) { $0.layers = [bar] }
        XCTAssertGreaterThan(pixel(out, 0.5, 0.2).x, 0.9, "turned upright")
        XCTAssertLessThan(pixel(out, 0.2, 0.5).x, 0.1)
    }

    func testCutoutMakesTheBackgroundTransparent() {
        let image = solid(0.2, 0.6, 0.9)
        let mask = CIImage(color: colour(1, 1, 1)).cropped(to: CGRect(x: 0, y: 0, width: 30, height: 40))
            .composited(over: CIImage(color: colour(0, 0, 0)).cropped(to: CGRect(x: 0, y: 0, width: 60, height: 40)))
        let cut = PhotoEditCutout.apply(mask: mask, to: image)
        XCTAssertEqual(cut.extent.size, size)
        XCTAssertGreaterThan(pixel(cut, 0.25, 0.5).w, 0.95)
        XCTAssertLessThan(pixel(cut, 0.75, 0.5).w, 0.05)
    }

    func testRetouchAndLayersSurviveARecipeRoundTrip() throws {
        var doc = PhotoEditDocument()
        doc.retouch = [PhotoEditRetouchOperation(kind: .spot, target: PhotoEditPoint(0.2, 0.2), source: PhotoEditPoint(0.3, 0.2))]
        doc.layers = [PhotoEditLayer(name: "T", blendMode: .softLight, content: .text(PhotoEditTextContent(text: "x", italic: true)), rotation: 12),
                      PhotoEditLayer(name: "I", content: .image(PhotoEditImageContent(fileName: "a.heic", removeBackground: true)))]
        XCTAssertEqual(try PhotoEditDocument.decode(try doc.encoded()), doc)
    }
}
