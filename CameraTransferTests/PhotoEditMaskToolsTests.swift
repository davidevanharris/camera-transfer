import XCTest
import CoreImage
import simd
@testable import CameraTransfer

/// Sky estimate, mask overlay, brush pressure and AI mask plumbing on generated images.
final class PhotoEditMaskToolsTests: XCTestCase {
    private let context = PhotoEditRenderService.shared.context
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private let size = CGSize(width: 90, height: 120)

    private func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIColor {
        CIColor(red: r, green: g, blue: b, alpha: 1, colorSpace: srgb)!
    }

    /// Blue sky over a green field (the top 40% is sky).
    private func landscape() -> CIImage {
        let field = CIImage(color: colour(0.25, 0.45, 0.15)).cropped(to: CGRect(origin: .zero, size: size))
        let sky = CIImage(color: colour(0.45, 0.65, 0.95)).cropped(to: CGRect(x: 0, y: size.height * 0.6, width: size.width, height: size.height * 0.4))
        return sky.composited(over: field)
    }

    private func value(_ image: CIImage, x: CGFloat, y: CGFloat) -> Float {
        // x, y normalised with y from the top.
        var pixel = [Float](repeating: 0, count: 4)
        let e = image.extent
        let px = e.minX + x * e.width, py = e.minY + (1 - y) * e.height
        pixel.withUnsafeMutableBytes { raw in
            context.render(image, toBitmap: raw.baseAddress!, rowBytes: 16, bounds: CGRect(x: px, y: py, width: 1, height: 1),
                           format: .RGBAf, colorSpace: srgb)
        }
        return pixel[0]
    }

    func testSkyColourWeight() {
        XCTAssertGreaterThan(PhotoEditAIMaskFinder.skyColorWeight(SIMD3(0.45, 0.65, 0.95)), 0.8, "blue sky")
        XCTAssertGreaterThan(PhotoEditAIMaskFinder.skyColorWeight(SIMD3(0.8, 0.8, 0.82)), 0.8, "overcast")
        XCTAssertLessThan(PhotoEditAIMaskFinder.skyColorWeight(SIMD3(0.25, 0.45, 0.15)), 0.05, "grass")
        XCTAssertLessThan(PhotoEditAIMaskFinder.skyColorWeight(SIMD3(0.9, 0.5, 0.2)), 0.05, "orange")
        XCTAssertLessThan(PhotoEditAIMaskFinder.skyColorWeight(SIMD3(0.05, 0.08, 0.2)), 0.05, "too dark")
    }

    func testSkyEstimateFindsTheUpperBlueArea() {
        let mask = PhotoEditAIMaskFinder.sky(in: landscape(), subject: nil)
        XCTAssertEqual(mask.extent, CGRect(origin: .zero, size: size))
        XCTAssertGreaterThan(value(mask, x: 0.5, y: 0.1), 0.7)
        XCTAssertLessThan(value(mask, x: 0.5, y: 0.8), 0.05)
        // The subject is left out of the sky.
        let subject = CIImage(color: colour(1, 1, 1)).cropped(to: CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
            .composited(over: CIImage(color: colour(0, 0, 0)).cropped(to: CGRect(origin: .zero, size: size)))
        let withSubject = PhotoEditAIMaskFinder.sky(in: landscape(), subject: subject)
        XCTAssertLessThan(value(withSubject, x: 0.2, y: 0.1), 0.1)
        XCTAssertGreaterThan(value(withSubject, x: 0.85, y: 0.1), 0.7)
    }

    func testFoundMasksDriveSubjectBackgroundAndSky() {
        let half = CIImage(color: colour(1, 1, 1)).cropped(to: CGRect(x: 0, y: 0, width: 45, height: 120))
            .composited(over: CIImage(color: colour(0, 0, 0)).cropped(to: CGRect(origin: .zero, size: size)))
        var options = PhotoEditRenderOptions(fullSize: size)
        options.aiMasks[.subject] = half
        let reference = landscape()
        let subject = PhotoEditMaskRenderer.render(PhotoEditMask(components: [PhotoEditMaskComponent(shape: .ai(.subject))]), size: size, reference: reference, options: options)!
        let background = PhotoEditMaskRenderer.render(PhotoEditMask(components: [PhotoEditMaskComponent(shape: .ai(.background))]), size: size, reference: reference, options: options)!
        XCTAssertGreaterThan(value(subject, x: 0.2, y: 0.5), 0.9)
        XCTAssertLessThan(value(background, x: 0.2, y: 0.5), 0.1)
        XCTAssertGreaterThan(value(background, x: 0.8, y: 0.5), 0.9)
        // A mask found on a smaller proxy is stretched over the photo.
        options.aiMasks[.people] = half.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let people = PhotoEditMaskRenderer.render(PhotoEditMask(components: [PhotoEditMaskComponent(shape: .ai(.people))]), size: size, reference: reference, options: options)!
        XCTAssertEqual(people.extent, CGRect(origin: .zero, size: size))
        XCTAssertGreaterThan(value(people, x: 0.2, y: 0.5), 0.9)
        XCTAssertLessThan(value(people, x: 0.8, y: 0.5), 0.1)
    }

    func testMaskOverlayFollowsTheGeometry() throws {
        var doc = PhotoEditDocument()
        var group = PhotoEditAdjustmentGroup(name: "Left")
        group[.exposure] = 1
        group.mask = PhotoEditMask(components: [PhotoEditMaskComponent(shape: .linear(start: PhotoEditPoint(0.4, 0.5), end: PhotoEditPoint(0.6, 0.5)))])
        doc.groups.append(group)
        let options = PhotoEditRenderOptions(fullSize: size)
        XCTAssertNil(PhotoEditRenderer.maskOverlay(doc, groupIndex: 0, source: landscape(), options: options), "the whole photo has no mask")
        let overlay = try XCTUnwrap(PhotoEditRenderer.maskOverlay(doc, groupIndex: 1, source: landscape(), options: options))
        XCTAssertEqual(overlay.extent.size, size)
        func alpha(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> Float {
            var pixel = [Float](repeating: 0, count: 4)
            let e = image.extent
            pixel.withUnsafeMutableBytes { raw in
                context.render(image, toBitmap: raw.baseAddress!, rowBytes: 16, bounds: CGRect(x: e.minX + x * e.width, y: e.minY + (1 - y) * e.height, width: 1, height: 1),
                               format: .RGBAf, colorSpace: srgb)
            }
            return pixel[3]
        }
        XCTAssertGreaterThan(alpha(overlay, 0.1, 0.5), 0.4)
        XCTAssertLessThan(alpha(overlay, 0.9, 0.5), 0.05)
        // Turned clockwise, the masked left side is at the top.
        doc.geometry.quarterTurns = 1
        let turned = try XCTUnwrap(PhotoEditRenderer.maskOverlay(doc, groupIndex: 1, source: landscape(), options: options))
        XCTAssertEqual(turned.extent.size, CGSize(width: size.height, height: size.width))
        XCTAssertGreaterThan(alpha(turned, 0.5, 0.1), 0.4)
        XCTAssertLessThan(alpha(turned, 0.5, 0.9), 0.05)
    }

    func testBrushPressureChangesTheSize() {
        let light = PhotoEditBrushStroke(points: [PhotoEditBrushPoint(x: 0.5, y: 0.5, pressure: 0.1)], radius: 0.1, feather: 0, flow: 1)
        let firm = PhotoEditBrushStroke(points: [PhotoEditBrushPoint(x: 0.5, y: 0.5, pressure: 1)], radius: 0.1, feather: 0, flow: 1)
        let dabLight = PhotoEditBrushRaster.interpolated(light, longSide: 100, width: 100, height: 100)
        let dabFirm = PhotoEditBrushRaster.interpolated(firm, longSide: 100, width: 100, height: 100)
        XCTAssertLessThan(dabLight[0].1, dabFirm[0].1)
        var ignoresPressure = light
        ignoresPressure.pressureSize = false
        XCTAssertEqual(PhotoEditBrushRaster.interpolated(ignoresPressure, longSide: 100, width: 100, height: 100)[0].1, dabFirm[0].1)
        let long = PhotoEditBrushStroke(points: [PhotoEditBrushPoint(x: 0, y: 0.5), PhotoEditBrushPoint(x: 1, y: 0.5)], radius: 0.05)
        let dabs = PhotoEditBrushRaster.interpolated(long, longSide: 200, width: 200, height: 100)
        XCTAssertGreaterThan(dabs.count, 30, "dabs are spaced a quarter radius apart")
        XCTAssertEqual(Double(dabs.last!.0.x), 200, accuracy: 0.01)
    }

    func testAIMaskKindsInARecipe() {
        let mask = PhotoEditMask(components: [PhotoEditMaskComponent(shape: .ai(.sky)), PhotoEditMaskComponent(operation: .subtract, shape: .ai(.people))])
        XCTAssertEqual(mask.aiKinds, [.sky, .people, .subject], "the sky estimate leaves the subject out, so it needs it")
        XCTAssertEqual(PhotoEditMask(components: [PhotoEditMaskComponent(shape: .ai(.background))]).aiKinds, [.background, .subject])
        XCTAssertTrue(PhotoEditMask(components: [PhotoEditMaskComponent(shape: .brush(strokes: []))]).aiKinds.isEmpty)
        XCTAssertTrue(PhotoEditAIMaskKind.sky.title.contains("Estimated"))
    }
}
