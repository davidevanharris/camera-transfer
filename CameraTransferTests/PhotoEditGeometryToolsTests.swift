import XCTest
import CoreImage
import CoreGraphics
import simd
@testable import CameraTransfer

/// Crop handles, quarter turns and flips as seen on screen, and the automatic straighten and
/// perspective estimates on generated images.
final class PhotoEditGeometryToolsTests: XCTestCase {
    private let frame = CGSize(width: 4000, height: 3000)

    // MARK: Crop handles

    func testFreeformHandles() {
        let start = PhotoEditRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        let right = PhotoEditCropMath.drag(start, handle: .right, dx: 0.1, dy: 0.3, ratio: nil, frame: frame)
        XCTAssertEqual(right.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(right.width, 0.6, accuracy: 1e-9)
        XCTAssertEqual(right.height, 0.5, accuracy: 1e-9)
        let topLeft = PhotoEditCropMath.drag(start, handle: .topLeft, dx: -0.1, dy: 0.1, ratio: nil, frame: frame)
        XCTAssertEqual(topLeft.x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(topLeft.y, 0.3, accuracy: 1e-9)
        XCTAssertEqual(topLeft.maxX, 0.7, accuracy: 1e-9)
        XCTAssertEqual(topLeft.maxY, 0.7, accuracy: 1e-9)
        let moved = PhotoEditCropMath.drag(start, handle: .move, dx: 0.9, dy: -0.9, ratio: nil, frame: frame)
        XCTAssertEqual(moved, PhotoEditRect(x: 0.5, y: 0, width: 0.5, height: 0.5), "moving stops at the frame")
        let collapsed = PhotoEditCropMath.drag(start, handle: .left, dx: 0.9, dy: 0, ratio: nil, frame: frame)
        XCTAssertEqual(collapsed.width, PhotoEditCropMath.minimumSize, accuracy: 1e-9)
        let outside = PhotoEditCropMath.drag(start, handle: .bottomRight, dx: 2, dy: 2, ratio: nil, frame: frame)
        XCTAssertEqual(outside.maxX, 1, accuracy: 1e-9)
        XCTAssertEqual(outside.maxY, 1, accuracy: 1e-9)
    }

    private func pixelRatio(_ r: PhotoEditRect) -> Double { r.width * Double(frame.width) / (r.height * Double(frame.height)) }

    func testFixedRatioHandles() {
        let start = PhotoEditGeometryMath.centredCrop(ratio: 1, frame: frame)
        for handle in PhotoEditCropHandle.allCases where handle != .move {
            let r = PhotoEditCropMath.drag(start, handle: handle, dx: -0.07, dy: 0.05, ratio: 1, frame: frame)
            XCTAssertEqual(pixelRatio(r), 1, accuracy: 1e-6, "\(handle)")
            XCTAssertGreaterThanOrEqual(r.x, -1e-9, "\(handle)")
            XCTAssertGreaterThanOrEqual(r.y, -1e-9, "\(handle)")
            XCTAssertLessThanOrEqual(r.maxX, 1 + 1e-9, "\(handle)")
            XCTAssertLessThanOrEqual(r.maxY, 1 + 1e-9, "\(handle)")
        }
        // A corner keeps the opposite corner in place.
        let small = PhotoEditRect(x: 0.3, y: 0.3, width: 0.3, height: 0.4)
        let r = PhotoEditCropMath.drag(small, handle: .bottomRight, dx: 0.1, dy: 0, ratio: 1, frame: frame)
        XCTAssertEqual(r.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(r.y, 0.3, accuracy: 1e-9)
    }

    // MARK: Turns and flips as seen on screen

    private let context = PhotoEditRenderService.shared.context
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    /// An image with no symmetry: a diagonal ramp in red, a vertical one in blue.
    private func sample() -> CIImage {
        let size = CGRect(x: 0, y: 0, width: 120, height: 80)
        let a = CIFilter(name: "CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 120, y: 30),
            "inputColor0": CIColor(red: 0, green: 0.2, blue: 0, alpha: 1, colorSpace: srgb)!,
            "inputColor1": CIColor(red: 1, green: 0.2, blue: 0, alpha: 1, colorSpace: srgb)!
        ])!.outputImage!
        let b = CIFilter(name: "CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0, y: 80),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 1, colorSpace: srgb)!,
            "inputColor1": CIColor(red: 0, green: 0, blue: 1, alpha: 1, colorSpace: srgb)!
        ])!.outputImage!
        // Channel by channel maximum: red ramp, constant green, blue ramp, opaque.
        return a.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: b]).cropped(to: size)
    }

    /// Means of a 4 x 4 grid (rows top to bottom).
    private func grid(_ image: CIImage) -> [SIMD3<Float>] {
        let e = image.extent.integral
        let w = Int(e.width), h = Int(e.height)
        var buffer = [SIMD4<Float>](repeating: .zero, count: w * h)
        buffer.withUnsafeMutableBytes { raw in
            context.render(image, toBitmap: raw.baseAddress!, rowBytes: w * 16, bounds: e, format: .RGBAf, colorSpace: srgb)
        }
        var cells = [SIMD3<Float>](repeating: .zero, count: 16)
        var counts = [Float](repeating: 0, count: 16)
        for y in 0..<h {
            for x in 0..<w {
                let i = min(3, y * 4 / h) * 4 + min(3, x * 4 / w)
                let v = buffer[y * w + x]
                cells[i] += SIMD3(v.x, v.y, v.z)
                counts[i] += 1
            }
        }
        return zip(cells, counts).map { $0 / max($1, 1) }
    }

    private func render(_ g: PhotoEditGeometry) -> CIImage {
        var doc = PhotoEditDocument()
        doc.geometry = g
        let source = sample()
        return PhotoEditRenderer.render(doc, source: source, options: PhotoEditRenderOptions(fullSize: source.extent.size))
    }

    private func assertSameLook(_ a: CIImage, _ b: CIImage, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Double(a.extent.width), Double(b.extent.width), accuracy: 2, message, file: file, line: line)
        XCTAssertEqual(Double(a.extent.height), Double(b.extent.height), accuracy: 2, message, file: file, line: line)
        let ga = grid(PhotoEditRenderer.atOrigin(a)), gb = grid(PhotoEditRenderer.atOrigin(b))
        let worst = zip(ga, gb).map { simd_reduce_max(simd_abs($0 - $1)) }.max() ?? 1
        XCTAssertLessThan(worst, 0.06, message, file: file, line: line)
    }

    private var framed: PhotoEditGeometry {
        var g = PhotoEditGeometry()
        g.crop = PhotoEditRect(x: 0.1, y: 0.15, width: 0.7, height: 0.6)
        g.straighten = 4
        g.perspectiveVertical = 25
        return g
    }

    func testRotatingTurnsWhatIsOnScreen() {
        let before = render(framed)
        assertSameLook(render(PhotoEditCropMath.turned(framed, clockwise: true)), before.oriented(.right), "clockwise")
        assertSameLook(render(PhotoEditCropMath.turned(framed, clockwise: false)), before.oriented(.left), "counter-clockwise")
        var flipped = framed
        flipped.flipHorizontal = true
        let flippedBefore = render(flipped)
        assertSameLook(render(PhotoEditCropMath.turned(flipped, clockwise: true)), flippedBefore.oriented(.right), "clockwise while flipped")
    }

    func testFlippingMirrorsWhatIsOnScreen() {
        let before = render(framed)
        assertSameLook(render(PhotoEditCropMath.flipped(framed, horizontal: true)), before.oriented(.upMirrored), "horizontal")
        assertSameLook(render(PhotoEditCropMath.flipped(framed, horizontal: false)), before.oriented(.downMirrored), "vertical")
        let twice = PhotoEditCropMath.flipped(PhotoEditCropMath.flipped(framed, horizontal: true), horizontal: true)
        XCTAssertFalse(twice.flipHorizontal)
        XCTAssertEqual(twice.crop.x, framed.crop.x, accuracy: 1e-9)
        XCTAssertEqual(twice.straighten, framed.straighten)
        var four = framed
        for _ in 0..<4 { four = PhotoEditCropMath.turned(four, clockwise: true) }
        XCTAssertEqual(four.quarterTurns, framed.quarterTurns)
        XCTAssertEqual(four.crop.x, framed.crop.x, accuracy: 1e-9)
        XCTAssertEqual(four.perspectiveVertical, framed.perspectiveVertical)
    }

    // MARK: Automatic perspective (the app's line analysis)

    /// Light lines on a dark ground; the tops are pulled towards the centre by `convergence`.
    private func lines(width: Int = 320, height: Int = 240, convergence: Double) -> [Float] {
        var grey = [Float](repeating: 0.1, count: width * height)
        let cx = Double(width - 1) / 2
        for fraction in [0.15, 0.3, 0.7, 0.85] {
            let bottom = Double(width) * fraction
            let top = cx + (bottom - cx) * (1 - convergence)
            for y in 0..<height {
                // Anti-aliased, so edges have no staircase.
                let x = top + (bottom - top) * Double(y) / Double(height - 1)
                for px in max(0, Int(x) - 3)...min(width - 1, Int(x) + 3) {
                    let coverage = max(0, 1 - abs(Double(px) - x) / 2)
                    let value = Float(0.1 + 0.8 * coverage)
                    grey[y * width + px] = max(grey[y * width + px], value)
                }
            }
        }
        return grey
    }

    func testConvergingVerticalsAreMeasured() throws {
        let result = PhotoEditAutoGeometry.perspective(grey: lines(convergence: 0.2), width: 320, height: 240)
        let vertical = try XCTUnwrap(result.vertical)
        // The tops are 20% narrower: the top must widen by 1 / 0.8, which is 0.125 of the width
        // per side, or 41.7 on the slider (0.3 of the width per side at 100).
        XCTAssertEqual(vertical.value, 41.7, accuracy: 5)
        XCTAssertGreaterThan(vertical.evidence, 150)
        XCTAssertLessThan(abs(result.horizontal?.value ?? 0), 5, "no horizontal lines to measure")
        let diverging = try XCTUnwrap(PhotoEditAutoGeometry.perspective(grey: lines(convergence: -0.15), width: 320, height: 240).vertical)
        XCTAssertEqual(diverging.value, -25, accuracy: 5)
    }

    func testParallelLinesNeedNoCorrection() {
        let result = PhotoEditAutoGeometry.perspective(grey: lines(convergence: 0), width: 320, height: 240)
        XCTAssertEqual(result.vertical?.value ?? 0, 0, accuracy: 3)
        let flat = [Float](repeating: 0.5, count: 320 * 240)
        let none = PhotoEditAutoGeometry.perspective(grey: flat, width: 320, height: 240)
        XCTAssertNil(none.vertical)
        XCTAssertNil(none.horizontal)
    }

    func testMeasuredCorrectionMakesTheLinesParallel() throws {
        // Apply the estimated correction to the lines' end points and check they no longer lean.
        let width = 320.0, height = 240.0
        let v = try XCTUnwrap(PhotoEditAutoGeometry.perspective(grey: lines(convergence: 0.2), width: 320, height: 240).vertical).value
        var g = PhotoEditGeometry()
        g.perspectiveVertical = v
        let size = CGSize(width: width, height: height)
        let quad = PhotoEditGeometryMath.perspectiveQuad(frame: size, geometry: g)
        let h = try XCTUnwrap(PhotoEditGeometryMath.homography(from: PhotoEditGeometryMath.frameCorners(size), to: quad))
        let cx = (width - 1) / 2
        let bottom = width * 0.85, top = cx + (bottom - cx) * 0.8
        // Core Image coordinates: y up, the top row at y = height.
        let b = PhotoEditGeometryMath.apply(h, CGPoint(x: bottom, y: 0))
        let t = PhotoEditGeometryMath.apply(h, CGPoint(x: top, y: height))
        XCTAssertEqual(Double(t.x - b.x) / height, 0, accuracy: 0.015, "the corrected line is close to vertical")
    }

    // MARK: Automatic straighten (Vision)

    /// Sky above, ground below, the horizon rising to the right by `degrees`.
    private func horizon(degrees: Double) throws -> CGImage {
        let w = 480, h = 360
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let t = tan(degrees * .pi / 180)
        let cy = Double(h) / 2, cx = Double(w) / 2
        ctx.setFillColor(CGColor(red: 0.2, green: 0.3, blue: 0.15, alpha: 1))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: cy - t * cx))
        ctx.addLine(to: CGPoint(x: Double(w), y: cy + t * (Double(w) - cx)))
        ctx.addLine(to: CGPoint(x: w, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.fillPath()
        return try XCTUnwrap(ctx.makeImage())
    }

    func testStraightenDirectionIsCheckedNotAssumed() {
        // A measurer whose tilt after straightening by `d` is (true tilt - d): either sign
        // convention of the detector ends at the levelling direction.
        let trueTilt = 6.0
        XCTAssertEqual(PhotoEditAutoGeometry.chooseDirection(found: 6) { trueTilt - $0 }, 6)
        XCTAssertEqual(PhotoEditAutoGeometry.chooseDirection(found: -6) { trueTilt - $0 }, 6)
        XCTAssertEqual(PhotoEditAutoGeometry.chooseDirection(found: 0.1) { _ in 3 }, 0)
        XCTAssertEqual(PhotoEditAutoGeometry.chooseDirection(found: 4) { _ in nil }, 4, "no second reading: Vision's value")
        // Straightening by positive degrees turns the picture clockwise: a horizon rising to the
        // right becomes level.
        var g = PhotoEditGeometry()
        g.straighten = trueTilt
        let size = CGSize(width: 480, height: 360)
        let m = PhotoEditGeometryMath.forward(source: size, geometry: g, includeCrop: false)
        let t = tan(trueTilt * Double.pi / 180)
        let left = PhotoEditGeometryMath.apply(m, CGPoint(x: 40, y: 180 + t * (40 - 240)))
        let right = PhotoEditGeometryMath.apply(m, CGPoint(x: 440, y: 180 + t * (440 - 240)))
        XCTAssertEqual(Double(left.y), Double(right.y), accuracy: 1)
    }

    func testAutoStraightenUsesVisionsReading() throws {
        let image = try horizon(degrees: 6)
        guard let found = PhotoEditAutoGeometry.horizonDegrees(image) else {
            throw XCTSkip("Vision found no horizon in the generated image on this system")
        }
        let degrees = try XCTUnwrap(PhotoEditAutoGeometry.straightenDegrees(for: image))
        XCTAssertEqual(abs(degrees), abs(found) < 0.2 ? 0 : abs(found), accuracy: 1e-9)
        XCTAssertLessThan(abs(degrees), 45)
    }
}
