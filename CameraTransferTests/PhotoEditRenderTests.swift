import XCTest
import CoreImage
import ImageIO
import simd
@testable import CameraTransfer

/// Small synthetic images (generated, never real photos) through the whole pipeline: identity at
/// zero and the direction of each adjustment.
final class PhotoEditRenderTests: XCTestCase {
    private let context = PhotoEditRenderService.shared.context
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private let size = CGSize(width: 96, height: 64)

    // MARK: Images

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, alpha: 1, colorSpace: srgb)!).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Black on the left to white on the right.
    private func ramp() -> CIImage {
        CIFilter(name: "CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: size.width, y: 0),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 1, colorSpace: srgb)!,
            "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: 1, colorSpace: srgb)!
        ])!.outputImage!.cropped(to: CGRect(origin: .zero, size: size))
    }

    private func checker(_ width: CGFloat = 8, softness: CGFloat = 1) -> CIImage {
        CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputCenter": CIVector(x: 0, y: 0),
            "inputColor0": CIColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1, colorSpace: srgb)!,
            "inputColor1": CIColor(red: 0.8, green: 0.8, blue: 0.8, alpha: 1, colorSpace: srgb)!,
            "inputWidth": width, "inputSharpness": softness
        ])!.outputImage!.cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Grey with faint noise.
    private func noisy(amount: CGFloat = 0.08, colour: Bool = false) -> CIImage {
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!.cropped(to: CGRect(origin: .zero, size: size)).settingAlphaOne(in: CGRect(origin: .zero, size: size))
        let r = CIVector(x: amount, y: 0, z: 0, w: 0)
        return noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": r,
            "inputGVector": colour ? CIVector(x: 0, y: amount, z: 0, w: 0) : r,
            "inputBVector": colour ? CIVector(x: 0, y: 0, z: amount, w: 0) : r,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0.2, y: 0.2, z: 0.2, w: 1)
        ]).cropped(to: CGRect(origin: .zero, size: size))
    }

    // MARK: Measuring (sRGB-encoded floats)

    private func pixels(_ image: CIImage) -> (values: [SIMD4<Float>], width: Int, height: Int) {
        let e = image.extent.integral
        let w = Int(e.width), h = Int(e.height)
        var buffer = [SIMD4<Float>](repeating: .zero, count: w * h)
        buffer.withUnsafeMutableBytes { raw in
            context.render(image, toBitmap: raw.baseAddress!, rowBytes: w * 16, bounds: e, format: .RGBAf, colorSpace: srgb)
        }
        return (buffer, w, h)
    }

    private func mean(_ image: CIImage, region: CGRect? = nil) -> SIMD3<Float> {
        let p = pixels(image)
        var sum = SIMD3<Float>(repeating: 0)
        var n: Float = 0
        // Rows in the bitmap run top to bottom; region is in normalised top-left coordinates.
        let r = region ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        for y in 0..<p.height {
            for x in 0..<p.width {
                let nx = (CGFloat(x) + 0.5) / CGFloat(p.width), ny = (CGFloat(y) + 0.5) / CGFloat(p.height)
                guard r.contains(CGPoint(x: nx, y: ny)) else { continue }
                let v = p.values[y * p.width + x]
                sum += SIMD3(v.x, v.y, v.z)
                n += 1
            }
        }
        return n > 0 ? sum / n : sum
    }

    private func spread(_ image: CIImage) -> Float {
        let p = pixels(image)
        let lum = p.values.map { 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z }
        let m = lum.reduce(0, +) / Float(lum.count)
        return (lum.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Float(lum.count)).squareRoot()
    }

    private func render(_ image: CIImage, quality: PhotoEditRenderOptions.Quality = .final, _ edit: (inout PhotoEditDocument) -> Void) -> CIImage {
        var doc = PhotoEditDocument()
        edit(&doc)
        return PhotoEditRenderer.render(doc, source: image, options: PhotoEditRenderOptions(quality: quality, fullSize: image.extent.size))
    }

    private func global(_ image: CIImage, _ edit: @escaping (inout PhotoEditAdjustmentGroup) -> Void) -> CIImage {
        render(image) { edit(&$0.groups[0]) }
    }

    private let left = CGRect(x: 0, y: 0, width: 0.2, height: 1)
    private let right = CGRect(x: 0.8, y: 0, width: 0.2, height: 1)
    private let middle = CGRect(x: 0.4, y: 0, width: 0.2, height: 1)

    // MARK: Identity

    func testDefaultRecipeIsIdentity() {
        for image in [ramp(), checker(), solid(0.3, 0.5, 0.7)] {
            let out = render(image) { _ in }
            XCTAssertEqual(out.extent, image.extent)
            let a = pixels(image).values, b = pixels(out).values
            let worst = zip(a, b).map { simd_reduce_max(simd_abs($0 - $1)) }.max() ?? 1
            XCTAssertLessThan(worst, 1.0 / 255)
        }
    }

    func testIdentityTableChangesNothing() {
        let image = ramp()
        let cube = PhotoEditLUT.cubeData(dimension: 33) { $0 }
        let out = PhotoEditLUT.apply(cube, dimension: 33, to: image)
        let a = pixels(image).values, b = pixels(out).values
        let worst = zip(a, b).map { simd_reduce_max(simd_abs($0 - $1)) }.max() ?? 1
        XCTAssertLessThan(worst, 2.0 / 255)
    }

    func testDisabledGroupChangesNothing() {
        let image = solid(0.4, 0.4, 0.4)
        let out = render(image) { $0.groups[0][.exposure] = 2; $0.groups[0].isEnabled = false }
        XCTAssertEqual(mean(out).x, mean(image).x, accuracy: 1.0 / 255)
    }

    // MARK: Light

    func testExposure() {
        let image = solid(0.4, 0.4, 0.4)
        XCTAssertGreaterThan(mean(global(image) { $0[.exposure] = 1 }).x, mean(image).x + 0.1)
        XCTAssertLessThan(mean(global(image) { $0[.exposure] = -1 }).x, mean(image).x - 0.1)
    }

    func testContrastOnARamp() {
        let image = ramp()
        let out = global(image) { $0[.contrast] = 70 }
        XCTAssertLessThan(mean(out, region: left).x, mean(image, region: left).x)
        XCTAssertGreaterThan(mean(out, region: right).x, mean(image, region: right).x)
    }

    func testToneSlidersOnARamp() {
        let image = ramp()
        XCTAssertGreaterThan(mean(global(image) { $0[.whites] = 100 }, region: right).x, mean(image, region: right).x)
        XCTAssertLessThan(mean(global(image) { $0[.blacks] = -100 }, region: left).x, mean(image, region: left).x)
        XCTAssertGreaterThan(mean(global(image) { $0[.highlights] = 100 }, region: right).x, mean(image, region: right).x)
        XCTAssertLessThan(mean(global(image) { $0[.shadows] = -100 }, region: left).x, mean(image, region: left).x)
    }

    func testRecoveryNeverBrightensHighlightsOrDarkensShadows() {
        let image = ramp()
        let recovered = global(image) { $0[.highlights] = -100 }
        XCTAssertLessThanOrEqual(mean(recovered, region: right).x, mean(image, region: right).x + 0.01)
        let lifted = global(image) { $0[.shadows] = 100 }
        XCTAssertGreaterThanOrEqual(mean(lifted, region: left).x, mean(image, region: left).x - 0.01)
        let brilliance = global(image) { $0[.brilliance] = 60 }
        let m = mean(brilliance)
        XCTAssertTrue(m.x.isFinite && m.x >= 0 && m.x <= 1)
    }

    // MARK: Colour

    func testTemperatureAndTint() {
        let image = solid(0.5, 0.5, 0.5)
        let warm = mean(global(image) { $0[.temperature] = 60 })
        XCTAssertGreaterThan(warm.x, warm.z + 0.05)
        let cool = mean(global(image) { $0[.temperature] = -60 })
        XCTAssertGreaterThan(cool.z, cool.x + 0.05)
        let magenta = mean(global(image) { $0[.tint] = 60 })
        XCTAssertLessThan(magenta.y, (magenta.x + magenta.z) / 2 - 0.02)
    }

    func testSaturationVibranceAndMonochrome() {
        let image = solid(0.45, 0.5, 0.65)
        let chroma: (SIMD3<Float>) -> Float = { $0.max() - $0.min() }
        XCTAssertGreaterThan(chroma(mean(global(image) { $0[.saturation] = 60 })), chroma(mean(image)))
        XCTAssertGreaterThan(chroma(mean(global(image) { $0[.vibrance] = 60 })), chroma(mean(image)))
        XCTAssertLessThan(chroma(mean(global(image) { $0[.saturation] = -100 })), 0.01)
        XCTAssertLessThan(chroma(mean(global(image) { $0[.monochrome] = 1 })), 0.01)
    }

    func testHSLAndGradingThroughTheImagePipeline() {
        let red = solid(0.8, 0.15, 0.1)
        let chroma: (SIMD3<Float>) -> Float = { $0.max() - $0.min() }
        XCTAssertLessThan(chroma(mean(global(red) { $0[.hslSaturation(.red)] = -100 })), chroma(mean(red)) * 0.3)
        let blue = solid(0.1, 0.2, 0.85)
        XCTAssertEqual(chroma(mean(global(blue) { $0[.hslSaturation(.red)] = -100 })), chroma(mean(blue)), accuracy: 0.02)
        let dark = solid(0.15, 0.15, 0.15)
        let graded = mean(global(dark) { $0[.gradeHue(.shadows)] = 240; $0[.gradeSaturation(.shadows)] = 100 })
        XCTAssertGreaterThan(graded.z, graded.x + 0.02)
    }

    func testCurvesAndLevels() {
        let grey = solid(0.5, 0.5, 0.5)
        let curved = mean(global(grey) { $0.curves.rgb = PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0), PhotoEditCurvePoint(0.5, 0.7), PhotoEditCurvePoint(1, 1)]) })
        XCTAssertGreaterThan(curved.x, 0.6)
        let redCurve = mean(global(grey) { $0.curves.red = PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0.3), PhotoEditCurvePoint(1, 1)]) })
        XCTAssertGreaterThan(redCurve.x, redCurve.y + 0.05)
        let levels = mean(global(solid(0.2, 0.2, 0.2)) { $0[.levelsInputBlack] = 25 })
        XCTAssertLessThan(levels.x, 0.02)
        let capped = mean(global(solid(1, 1, 1)) { $0[.levelsOutputWhite] = 80 })
        XCTAssertEqual(capped.x, 0.8, accuracy: 0.03)
    }

    func testInteractiveQualityGoesTheSameWay() {
        let image = ramp()
        let fast = global(image) { $0[.contrast] = 70 }
        let interactive = render(image, quality: .interactive) { $0.groups[0][.contrast] = 70 }
        XCTAssertEqual(mean(fast, region: right).x, mean(interactive, region: right).x, accuracy: 0.02)
    }

    // MARK: Detail

    func testSharpeningAndLocalContrastRaiseContrastOfDetail() {
        let soft = checker(8, softness: 0.3)
        let base = spread(soft)
        XCTAssertGreaterThan(spread(global(soft) { $0[.sharpenAmount] = 120 }), base)
        XCTAssertGreaterThan(spread(global(soft) { $0[.texture] = 80 }), base)
        XCTAssertGreaterThan(spread(global(soft) { $0[.clarity] = 80 }), base)
        XCTAssertLessThan(spread(global(soft) { $0[.clarity] = -80 }), base)
        let masked = global(soft) { $0[.sharpenAmount] = 120; $0[.sharpenMasking] = 80 }
        XCTAssertTrue(mean(masked).x.isFinite)
    }

    func testNoiseReduction() {
        let image = noisy()
        XCTAssertLessThan(spread(global(image) { $0[.noiseLuminance] = 100 }), spread(image))
        let colour = noisy(amount: 0.2, colour: true)
        func chromaSpread(_ img: CIImage) -> Float {
            let p = pixels(img).values
            let c = p.map { $0.x - $0.z }
            let m = c.reduce(0, +) / Float(c.count)
            return (c.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Float(c.count)).squareRoot()
        }
        XCTAssertLessThan(chromaSpread(global(colour) { $0[.noiseColor] = 100 }), chromaSpread(colour))
    }

    func testDehaze() {
        let hazy = solid(0.75, 0.75, 0.78)
        XCTAssertLessThan(mean(global(hazy) { $0[.dehaze] = 80 }).x, mean(hazy).x)
        let clear = solid(0.3, 0.3, 0.3)
        XCTAssertGreaterThan(mean(global(clear) { $0[.dehaze] = -80 }).x, mean(clear).x)
    }

    // MARK: Effects and optics

    func testVignette() {
        let image = solid(0.6, 0.6, 0.6)
        let out = global(image) { $0[.vignetteAmount] = -80 }
        let corner = mean(out, region: CGRect(x: 0, y: 0, width: 0.1, height: 0.1)).x
        let centre = mean(out, region: CGRect(x: 0.45, y: 0.45, width: 0.1, height: 0.1)).x
        XCTAssertLessThan(corner, centre - 0.05)
        let light = global(image) { $0[.vignetteAmount] = 80 }
        XCTAssertGreaterThan(mean(light, region: CGRect(x: 0, y: 0, width: 0.1, height: 0.1)).x, 0.6)
    }

    func testGrainAddsTextureNotBrightness() {
        let image = solid(0.5, 0.5, 0.5)
        let out = global(image) { $0[.grainAmount] = 80 }
        XCTAssertGreaterThan(spread(out), spread(image) + 0.01)
        XCTAssertEqual(mean(out).x, mean(image).x, accuracy: 0.05)
        // The same grain every time (exports match the preview).
        XCTAssertEqual(pixels(out).values, pixels(global(image) { $0[.grainAmount] = 80 }).values)
    }

    func testLensCorrectionsKeepTheFrame() {
        let image = checker()
        let distorted = global(image) { $0[.distortion] = 60 }
        XCTAssertEqual(distorted.extent, image.extent)
        let ca = global(image) { $0[.chromaticAberration] = 100 }
        XCTAssertEqual(ca.extent, image.extent)
        let p = pixels(ca).values
        let fringe = p.map { abs($0.x - $0.z) }.max() ?? 0
        XCTAssertGreaterThan(fringe, 0.02, "red and blue separate at edges")
    }

    // MARK: Geometry

    func testGeometryOutputSizes() {
        let image = ramp()
        XCTAssertEqual(render(image) { $0.geometry.quarterTurns = 1 }.extent.size, CGSize(width: 64, height: 96))
        XCTAssertEqual(render(image) { $0.geometry.crop = PhotoEditRect(x: 0.25, y: 0, width: 0.5, height: 0.5) }.extent.size, CGSize(width: 48, height: 32))
        XCTAssertEqual(render(image) { $0.geometry.straighten = 8 }.extent.size, size)
        XCTAssertEqual(render(image) { $0.geometry.perspectiveVertical = 50 }.extent.size, size)
        var options = PhotoEditRenderOptions(fullSize: size)
        options.includeCrop = false
        var doc = PhotoEditDocument()
        doc.geometry.crop = PhotoEditRect(x: 0.25, y: 0, width: 0.5, height: 0.5)
        XCTAssertEqual(PhotoEditRenderer.render(doc, source: image, options: options).extent.size, size, "the crop tool sees the whole frame")
    }

    func testFlipAndTurnMoveThePixels() {
        let image = ramp()
        let flipped = render(image) { $0.geometry.flipHorizontal = true }
        XCTAssertGreaterThan(mean(flipped, region: left).x, mean(flipped, region: right).x)
        let turned = render(image) { $0.geometry.quarterTurns = 1 }
        // Clockwise: the left (dark) edge goes to the top.
        XCTAssertLessThan(mean(turned, region: CGRect(x: 0, y: 0, width: 1, height: 0.2)).x,
                          mean(turned, region: CGRect(x: 0, y: 0.8, width: 1, height: 0.2)).x)
    }

    func testStraightenLeavesNoEmptyCorners() {
        let image = solid(0.5, 0.5, 0.5)
        let out = render(image) { $0.geometry.straighten = 12 }
        let p = pixels(out).values
        XCTAssertGreaterThan(p.map { $0.w }.min() ?? 0, 0.99)
        XCTAssertGreaterThan(p.map { $0.x }.min() ?? 0, 0.45)
    }

    // MARK: Masks and local adjustments

    private func maskValue(_ shape: PhotoEditMaskShape, at p: CGPoint, operation: PhotoEditMaskComponent.Operation = .add,
                           base: [PhotoEditMaskComponent] = [], inverted: Bool = false, reference: CIImage? = nil) -> Float {
        let mask = PhotoEditMask(components: base + [PhotoEditMaskComponent(operation: operation, shape: shape)], inverted: inverted)
        guard let image = PhotoEditMaskRenderer.render(mask, size: size, reference: reference ?? solid(0.5, 0.5, 0.5),
                                                       options: PhotoEditRenderOptions(fullSize: size)) else { return -1 }
        return mean(image, region: CGRect(x: p.x - 0.03, y: p.y - 0.03, width: 0.06, height: 0.06)).x
    }

    func testGradientMasks() {
        let linear = PhotoEditMaskShape.linear(start: PhotoEditPoint(0, 0.5), end: PhotoEditPoint(1, 0.5))
        XCTAssertGreaterThan(maskValue(linear, at: CGPoint(x: 0.05, y: 0.5)), 0.9)
        XCTAssertLessThan(maskValue(linear, at: CGPoint(x: 0.95, y: 0.5)), 0.1)
        let radial = PhotoEditMaskShape.radial(centre: .centre, radiusX: 0.3, radiusY: 0.3, rotation: 0, feather: 0.3)
        XCTAssertGreaterThan(maskValue(radial, at: CGPoint(x: 0.5, y: 0.5)), 0.95)
        XCTAssertLessThan(maskValue(radial, at: CGPoint(x: 0.04, y: 0.06)), 0.05)
        XCTAssertGreaterThan(maskValue(radial, at: CGPoint(x: 0.04, y: 0.06), inverted: true), 0.95)
    }

    func testMaskCombination() {
        let leftHalf = PhotoEditMaskComponent(shape: .linear(start: PhotoEditPoint(0.45, 0.5), end: PhotoEditPoint(0.55, 0.5)))
        let topHalf = PhotoEditMaskShape.linear(start: PhotoEditPoint(0.5, 0.45), end: PhotoEditPoint(0.5, 0.55))
        // Intersect: only the top-left quarter.
        XCTAssertGreaterThan(maskValue(topHalf, at: CGPoint(x: 0.2, y: 0.2), operation: .intersect, base: [leftHalf]), 0.9)
        XCTAssertLessThan(maskValue(topHalf, at: CGPoint(x: 0.8, y: 0.2), operation: .intersect, base: [leftHalf]), 0.1)
        XCTAssertLessThan(maskValue(topHalf, at: CGPoint(x: 0.2, y: 0.8), operation: .intersect, base: [leftHalf]), 0.1)
        // Add: left half or top half.
        XCTAssertGreaterThan(maskValue(topHalf, at: CGPoint(x: 0.8, y: 0.2), operation: .add, base: [leftHalf]), 0.9)
        XCTAssertLessThan(maskValue(topHalf, at: CGPoint(x: 0.8, y: 0.8), operation: .add, base: [leftHalf]), 0.1)
        // Subtract: left half without the top.
        XCTAssertLessThan(maskValue(topHalf, at: CGPoint(x: 0.2, y: 0.2), operation: .subtract, base: [leftHalf]), 0.1)
        XCTAssertGreaterThan(maskValue(topHalf, at: CGPoint(x: 0.2, y: 0.8), operation: .subtract, base: [leftHalf]), 0.9)
    }

    func testRangeAndBrushMasks() {
        let ramp = ramp()
        let bright = PhotoEditMaskShape.luminance(low: 0.7, high: 1, feather: 0.05)
        XCTAssertGreaterThan(maskValue(bright, at: CGPoint(x: 0.95, y: 0.5), reference: ramp), 0.9)
        XCTAssertLessThan(maskValue(bright, at: CGPoint(x: 0.1, y: 0.5), reference: ramp), 0.05)
        let blueRange = PhotoEditMaskShape.color(hue: 230, width: 40, minSaturation: 0.2, feather: 0.2)
        XCTAssertGreaterThan(maskValue(blueRange, at: CGPoint(x: 0.5, y: 0.5), reference: solid(0.1, 0.2, 0.85)), 0.9)
        XCTAssertLessThan(maskValue(blueRange, at: CGPoint(x: 0.5, y: 0.5), reference: solid(0.8, 0.2, 0.1)), 0.05)
        let stroke = PhotoEditBrushStroke(points: [PhotoEditBrushPoint(x: 0.1, y: 0.5), PhotoEditBrushPoint(x: 0.9, y: 0.5)], radius: 0.08, feather: 0.2, flow: 1)
        let brush = PhotoEditMaskShape.brush(strokes: [stroke])
        XCTAssertGreaterThan(maskValue(brush, at: CGPoint(x: 0.5, y: 0.5)), 0.9)
        XCTAssertLessThan(maskValue(brush, at: CGPoint(x: 0.5, y: 0.1)), 0.05)
        var erase = stroke
        erase.erase = true
        erase.points = [PhotoEditBrushPoint(x: 0.5, y: 0.2), PhotoEditBrushPoint(x: 0.5, y: 0.8)]
        let erased = PhotoEditMaskShape.brush(strokes: [stroke, erase])
        XCTAssertLessThan(maskValue(erased, at: CGPoint(x: 0.5, y: 0.5)), 0.1)
        XCTAssertGreaterThan(maskValue(erased, at: CGPoint(x: 0.2, y: 0.5)), 0.9)
    }

    func testMissingAIMaskIsSkippedNotApplied() {
        XCTAssertEqual(maskValue(.ai(.subject), at: CGPoint(x: 0.5, y: 0.5)), -1)
        var options = PhotoEditRenderOptions(fullSize: size)
        options.aiMasks[.subject] = solid(1, 1, 1).cropped(to: CGRect(x: 0, y: 0, width: 48, height: 64))
        let background = PhotoEditMaskRenderer.render(PhotoEditMask(components: [PhotoEditMaskComponent(shape: .ai(.background))]),
                                                      size: size, reference: solid(0.5, 0.5, 0.5), options: options)
        XCTAssertNotNil(background)
    }

    func testLocalAdjustmentAppliesOnlyInsideItsMask() {
        let image = solid(0.4, 0.4, 0.4)
        let out = render(image) { doc in
            var group = PhotoEditAdjustmentGroup(name: "Left")
            group[.exposure] = 1.5
            group.mask = PhotoEditMask(components: [PhotoEditMaskComponent(shape: .linear(start: PhotoEditPoint(0.4, 0.5), end: PhotoEditPoint(0.6, 0.5)))])
            doc.groups.append(group)
        }
        XCTAssertGreaterThan(mean(out, region: left).x, mean(image).x + 0.15)
        XCTAssertEqual(mean(out, region: right).x, mean(image).x, accuracy: 0.01)
        let half = render(image) { doc in
            var group = PhotoEditAdjustmentGroup(name: "Half", opacity: 0.5)
            group[.exposure] = 1.5
            group.mask = PhotoEditMask(components: [PhotoEditMaskComponent(shape: .linear(start: PhotoEditPoint(0.4, 0.5), end: PhotoEditPoint(0.6, 0.5)))])
            doc.groups.append(group)
        }
        XCTAssertLessThan(mean(half, region: left).x, mean(out, region: left).x)
        let unmasked = render(image) { doc in
            var group = PhotoEditAdjustmentGroup(name: "No mask")
            group[.exposure] = 1.5
            doc.groups.append(group)
        }
        XCTAssertEqual(mean(unmasked).x, mean(image).x, accuracy: 0.01, "a local group without a mask does nothing")
    }

    // MARK: Histogram

    func testHistogramAndClipping() {
        var white = [UInt8](repeating: 255, count: 10 * 10 * 4)
        let h = white.withUnsafeBytes { PhotoEditHistogram.compute(pixels: $0, width: 10, height: 10, bytesPerRow: 40) }
        XCTAssertEqual(h.highlightClipped, 1)
        XCTAssertEqual(h.shadowClipped, 0)
        XCTAssertEqual(h.luma[255], 100)
        XCTAssertEqual(h.waveformColumns, 10)
        XCTAssertEqual(h.waveform.reduce(0, +), 100)
        for i in stride(from: 0, to: white.count, by: 4) { white[i] = 128; white[i + 1] = 128; white[i + 2] = 128 }
        let mid = white.withUnsafeBytes { PhotoEditHistogram.compute(pixels: $0, width: 10, height: 10, bytesPerRow: 40) }
        XCTAssertEqual(mid.highlightClipped, 0)
        XCTAssertEqual(mid.red[128], 100)
        XCTAssertEqual(PhotoEditHistogram.clippingSentence(highlights: 0.004, shadows: 0), "Clipped highlights: 0.4%. Clipped shadows: none.")
    }

    func testDisplayBitmapMeasuresTheRender() throws {
        let bitmap = try XCTUnwrap(PhotoEditRenderService.shared.bitmap(solid(1, 1, 1)))
        XCTAssertEqual(bitmap.width, 96)
        XCTAssertEqual(bitmap.histogram.highlightClipped, 1, accuracy: 0.01)
        XCTAssertNotNil(PhotoEditRenderService.shared.clippingOverlay(bitmap))
    }

    func testAverageColourForThePicker() throws {
        let image = solid(0.5, 0.5, 0.5)
        let c = try XCTUnwrap(PhotoEditRenderService.shared.averageLinearColor(image, in: CGRect(x: 10, y: 10, width: 5, height: 5)))
        XCTAssertEqual(c.x, c.z, accuracy: 0.01)
        XCTAssertEqual(c.x, 0.214, accuracy: 0.02, "linear value of sRGB 0.5")
    }
}
