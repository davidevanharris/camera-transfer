import XCTest
import simd
@testable import CameraTransfer

/// The colour program on single colours (no images): identity at zero and the direction of every
/// slider.
final class PhotoEditColorMathTests: XCTestCase {
    private func program(_ edit: (inout PhotoEditAdjustmentGroup) -> Void) -> PhotoEditColorProgram {
        var group = PhotoEditAdjustmentGroup()
        edit(&group)
        return PhotoEditColorProgram(group: group)
    }

    private let grey = SIMD3<Float>(repeating: 0.5)
    private let dark = SIMD3<Float>(repeating: 0.15)
    private let bright = SIMD3<Float>(repeating: 0.85)
    private let mutedBlue = SIMD3<Float>(0.4, 0.45, 0.6)
    private let red = SIMD3<Float>(0.8, 0.15, 0.1)
    private let blue = SIMD3<Float>(0.1, 0.2, 0.85)

    private func chroma(_ c: SIMD3<Float>) -> Float { c.max() - c.min() }

    func testDefaultProgramIsIdentity() {
        let p = PhotoEditColorProgram(group: PhotoEditAdjustmentGroup())
        XCTAssertTrue(p.isIdentity)
        for c in [grey, dark, bright, mutedBlue, red, blue, SIMD3<Float>(0, 0, 0), SIMD3<Float>(1, 1, 1)] {
            XCTAssertEqual(simd_distance(p.apply(c), c), 0, accuracy: 1e-5)
        }
    }

    func testEveryCataloguedColourParameterAtItsDefaultIsIdentity() {
        var group = PhotoEditAdjustmentGroup()
        for spec in PhotoEditParams.all { group[spec.param] = spec.defaultValue }
        XCTAssertTrue(PhotoEditColorProgram(group: group).isIdentity)
    }

    func testContrastSpreadsTones() {
        let p = program { $0[.contrast] = 60 }
        XCTAssertLessThan(p.apply(dark).x, dark.x)
        XCTAssertGreaterThan(p.apply(bright).x, bright.x)
        XCTAssertEqual(p.apply(grey).x, 0.5, accuracy: 0.01, "the middle stays")
        let flat = program { $0[.contrast] = -60 }
        XCTAssertGreaterThan(flat.apply(dark).x, dark.x)
        XCTAssertLessThan(flat.apply(bright).x, bright.x)
    }

    func testToneSlidersMoveTheirRange() {
        XCTAssertGreaterThan(program { $0[.whites] = 80 }.apply(bright).x, bright.x)
        XCTAssertLessThan(program { $0[.whites] = -80 }.apply(bright).x, bright.x)
        XCTAssertGreaterThan(program { $0[.blacks] = 80 }.apply(dark).x, dark.x)
        XCTAssertLessThan(program { $0[.blacks] = -80 }.apply(dark).x, dark.x)
        XCTAssertGreaterThan(program { $0[.highlights] = 80 }.apply(bright).x, bright.x)
        XCTAssertLessThan(program { $0[.shadows] = -80 }.apply(dark).x, dark.x)
        // Recovery directions are spatial (Core Image), not in the table.
        XCTAssertTrue(program { $0[.highlights] = -80; $0[.shadows] = 80 }.isIdentity)
    }

    func testToneIsMonotonic() {
        let p = program { $0[.contrast] = 100; $0[.whites] = -100; $0[.blacks] = 100; $0[.highlights] = 100; $0[.shadows] = -100 }
        var last: Float = -1
        for i in 0...100 {
            let v = p.tone(Float(i) / 100)
            XCTAssertGreaterThanOrEqual(v, last - 1e-6)
            last = v
        }
    }

    func testSaturationAndVibrance() {
        XCTAssertGreaterThan(chroma(program { $0[.saturation] = 50 }.apply(mutedBlue)), chroma(mutedBlue))
        XCTAssertEqual(chroma(program { $0[.saturation] = -100 }.apply(red)), 0, accuracy: 1e-4)
        let vib = program { $0[.vibrance] = 80 }
        let mutedGain = chroma(vib.apply(mutedBlue)) / chroma(mutedBlue)
        let vividGain = chroma(vib.apply(blue)) / chroma(blue)
        XCTAssertGreaterThan(mutedGain, vividGain, "vibrance raises muted colours more")
        XCTAssertLessThan(chroma(program { $0[.vibrance] = -80 }.apply(mutedBlue)), chroma(mutedBlue))
    }

    func testHSLBandsAffectOnlyTheirColours() {
        let p = program { $0[.hslSaturation(.red)] = -100 }
        XCTAssertLessThan(chroma(p.apply(red)), chroma(red) * 0.2)
        XCTAssertEqual(simd_distance(p.apply(blue), blue), 0, accuracy: 0.01)
        let lum = program { $0[.hslLuminance(.blue)] = 80 }
        XCTAssertGreaterThan(PhotoEditColorMath.luma(lum.apply(blue)), PhotoEditColorMath.luma(blue))
        let hue = program { $0[.hslHue(.red)] = 100 }
        XCTAssertGreaterThan(PhotoEditColorMath.rgbToHSL(hue.apply(red)).h, PhotoEditColorMath.rgbToHSL(red).h, "red moves towards orange")
        XCTAssertEqual(simd_distance(p.apply(grey), grey), 0, accuracy: 1e-4, "greys have no hue")
    }

    func testBandWeightsShareTheCircle() {
        for h in stride(from: Float(0), to: 360, by: 7) {
            let w = PhotoEditColorMath.bandWeights(hue: h)
            XCTAssertEqual(w.reduce(0, +), 1, accuracy: 1e-4, "hue \(h)")
            XCTAssertLessThanOrEqual(w.filter { $0 > 0 }.count, 2)
        }
        XCTAssertEqual(PhotoEditColorMath.bandWeights(hue: 240)[5], 1, accuracy: 1e-5)
    }

    func testHSLConversionRoundTrips() {
        for c in [red, blue, mutedBlue, grey, SIMD3<Float>(0.2, 0.9, 0.4)] {
            let hsl = PhotoEditColorMath.rgbToHSL(c)
            XCTAssertEqual(simd_distance(PhotoEditColorMath.hslToRGB(h: hsl.h, s: hsl.s, l: hsl.l), c), 0, accuracy: 1e-4)
        }
    }

    func testBlackAndWhiteMix() {
        let mono = program { $0[.monochrome] = 1 }
        let out = mono.apply(red)
        XCTAssertEqual(out.x, out.y, accuracy: 1e-6)
        XCTAssertEqual(out.y, out.z, accuracy: 1e-6)
        let brighterReds = program { $0[.monochrome] = 1; $0[.bwMix(.red)] = 80 }
        XCTAssertGreaterThan(brighterReds.apply(red).x, out.x)
        XCTAssertEqual(brighterReds.apply(blue).x, mono.apply(blue).x, accuracy: 0.01)
    }

    func testColourGradingTintsTheChosenRange() {
        let p = program { $0[.gradeHue(.shadows)] = 240; $0[.gradeSaturation(.shadows)] = 100 }
        let d = p.apply(dark)
        XCTAssertGreaterThan(d.z, d.x, "shadows turn blue")
        let b = p.apply(bright)
        XCTAssertEqual(b.z - b.x, 0, accuracy: 0.02, "highlights barely change")
        let w = p.gradeWeights(luma: 0.3)
        XCTAssertEqual(w.x + w.y + w.z, 1, accuracy: 1e-4)
        let lifted = program { $0[.gradeLuminance(.highlights)] = 80 }
        XCTAssertGreaterThan(lifted.apply(bright).x, bright.x)
    }

    func testLevels() {
        let p = program { $0[.levelsInputBlack] = 20; $0[.levelsInputWhite] = 80 }
        XCTAssertEqual(p.apply(SIMD3(repeating: 0.2)).x, 0, accuracy: 1e-4)
        XCTAssertEqual(p.apply(SIMD3(repeating: 0.8)).x, 1, accuracy: 1e-4)
        XCTAssertEqual(p.apply(grey).x, 0.5, accuracy: 1e-4)
        let out = program { $0[.levelsOutputBlack] = 10; $0[.levelsOutputWhite] = 90 }
        XCTAssertEqual(out.apply(SIMD3(repeating: 0)).x, 0.1, accuracy: 1e-4)
        XCTAssertEqual(out.apply(SIMD3(repeating: 1)).x, 0.9, accuracy: 1e-4)
        XCTAssertGreaterThan(program { $0[.levelsGamma] = 2 }.apply(grey).x, 0.5)
        XCTAssertLessThan(program { $0[.levelsGamma] = 0.5 }.apply(grey).x, 0.5)
    }

    func testCurves() {
        let lift = program { $0.curves.rgb = PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0), PhotoEditCurvePoint(0.5, 0.65), PhotoEditCurvePoint(1, 1)]) }
        XCTAssertEqual(lift.apply(grey).x, 0.65, accuracy: 0.005)
        XCTAssertEqual(lift.apply(SIMD3(repeating: 0)).x, 0, accuracy: 1e-4)
        XCTAssertEqual(lift.apply(SIMD3(repeating: 1)).x, 1, accuracy: 1e-4)
        let redOnly = program { $0.curves.red = PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0.2), PhotoEditCurvePoint(1, 1)]) }
        let out = redOnly.apply(grey)
        XCTAssertGreaterThan(out.x, 0.5)
        XCTAssertEqual(out.y, 0.5, accuracy: 1e-4)
        XCTAssertEqual(out.z, 0.5, accuracy: 1e-4)
    }

    func testCurveTableIsMonotoneBetweenMonotonePoints() {
        let table = PhotoEditCurveTable(PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0), PhotoEditCurvePoint(0.25, 0.1), PhotoEditCurvePoint(0.3, 0.8), PhotoEditCurvePoint(1, 1)]))
        var last: Float = -1
        for v in table.samples {
            XCTAssertGreaterThanOrEqual(v, last - 1e-6, "no overshoot")
            XCTAssertTrue((0...1).contains(v))
            last = v
        }
        XCTAssertTrue(PhotoEditCurveTable(.identity).isIdentity)
        XCTAssertEqual(PhotoEditCurveTable(.identity).value(0.37), 0.37, accuracy: 1e-6)
    }

    func testWhiteBalanceDirectionAndPicker() {
        let warm = PhotoEditWhiteBalance.gains(temperature: 50, tint: 0)
        XCTAssertGreaterThan(warm.x, 1)
        XCTAssertLessThan(warm.z, 1)
        let magenta = PhotoEditWhiteBalance.gains(temperature: 0, tint: 50)
        XCTAssertLessThan(magenta.y, 1)
        XCTAssertEqual(PhotoEditWhiteBalance.gains(temperature: 0, tint: 0), SIMD3(1, 1, 1))
        // A bluish-green grey sample is made exactly neutral.
        let sample = SIMD3<Double>(0.30, 0.36, 0.40)
        let wb = PhotoEditWhiteBalance.neutralize(sample)
        let g = PhotoEditWhiteBalance.gains(temperature: wb.temperature, tint: wb.tint)
        let corrected = sample * g
        XCTAssertEqual(corrected.x, corrected.y, accuracy: 1e-9)
        XCTAssertEqual(corrected.y, corrected.z, accuracy: 1e-9)
        XCTAssertGreaterThan(wb.temperature, 0, "a cool sample needs warming")
        let n = PhotoEditWhiteBalance.neutralize(SIMD3(0.5, 0.5, 0.5))
        XCTAssertEqual(n.temperature, 0, accuracy: 1e-9)
        XCTAssertEqual(n.tint, 0, accuracy: 1e-9)
    }

    func testMaskWeights() {
        XCTAssertEqual(PhotoEditMaskRenderer.luminanceWeight(0.5, low: 0.4, high: 0.6, feather: 0.1), 1)
        XCTAssertEqual(PhotoEditMaskRenderer.luminanceWeight(0.35, low: 0.4, high: 0.6, feather: 0.1), 0.5, accuracy: 1e-5)
        XCTAssertEqual(PhotoEditMaskRenderer.luminanceWeight(0.9, low: 0.4, high: 0.6, feather: 0.1), 0)
        XCTAssertEqual(PhotoEditMaskRenderer.colorWeight(blue, hue: 228, width: 40, minSaturation: 0.2, feather: 0.3), 1, accuracy: 1e-4)
        XCTAssertEqual(PhotoEditMaskRenderer.colorWeight(red, hue: 228, width: 40, minSaturation: 0.2, feather: 0.3), 0)
        XCTAssertEqual(PhotoEditMaskRenderer.colorWeight(grey, hue: 0, width: 360, minSaturation: 0.2, feather: 0.3), 0, "greys are not a colour")
    }
}
