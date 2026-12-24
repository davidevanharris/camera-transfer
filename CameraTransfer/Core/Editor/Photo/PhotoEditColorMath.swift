import Foundation
import simd

// The per-pixel colour work of the editor in plain Swift: tone sliders, tone curves, HSL bands,
// vibrance and saturation, black-and-white mix, colour grading and levels. It runs on the CPU only
// to fill a 3D lookup table (`PhotoEditLUT`); Core Image then applies the table on the GPU. Being
// plain functions of one colour, every step is unit-tested directly.
//
// Values are gamma-encoded Display P3 in 0...1 (the colour space the table is applied in).

/// A tone curve sampled into a table, interpolated with a monotone cubic (Fritsch-Carlson), so a
/// curve never overshoots between its points.
struct PhotoEditCurveTable: Sendable {
    let samples: [Float]
    let isIdentity: Bool

    static let resolution = 1024

    init(_ curve: PhotoEditCurve) {
        let c = curve.normalised()
        let identity = c.isIdentity
        isIdentity = identity
        let xs = c.points.map(\.x)
        let ys = c.points.map(\.y)
        let n = xs.count
        var table = [Float](repeating: 0, count: PhotoEditCurveTable.resolution)
        if identity || n < 2 {
            for i in 0..<table.count { table[i] = Float(i) / Float(table.count - 1) }
            samples = table
            return
        }
        // Secant slopes and tangents.
        var delta = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let dx = max(xs[i + 1] - xs[i], 1e-9)
            delta[i] = (ys[i + 1] - ys[i]) / dx
        }
        var m = [Double](repeating: 0, count: n)
        m[0] = delta[0]
        m[n - 1] = delta[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) {
                m[i] = delta[i - 1] * delta[i] <= 0 ? 0 : (delta[i - 1] + delta[i]) / 2
            }
        }
        for i in 0..<(n - 1) where delta[i] == 0 {
            m[i] = 0
            m[i + 1] = 0
        }
        for i in 0..<(n - 1) where delta[i] != 0 {
            let a = m[i] / delta[i]
            let b = m[i + 1] / delta[i]
            let s = a * a + b * b
            if s > 9 {
                let t = 3 / s.squareRoot()
                m[i] = t * a * delta[i]
                m[i + 1] = t * b * delta[i]
            }
        }
        var segment = 0
        for i in 0..<table.count {
            let x = Double(i) / Double(table.count - 1)
            if x <= xs[0] {
                table[i] = Float(ys[0])
                continue
            }
            if x >= xs[n - 1] {
                table[i] = Float(ys[n - 1])
                continue
            }
            while segment < n - 2 && x > xs[segment + 1] { segment += 1 }
            let h = xs[segment + 1] - xs[segment]
            let t = (x - xs[segment]) / h
            let t2 = t * t
            let t3 = t2 * t
            let h00 = 2 * t3 - 3 * t2 + 1
            let h10 = t3 - 2 * t2 + t
            let h01 = -2 * t3 + 3 * t2
            let h11 = t3 - t2
            let y = h00 * ys[segment] + h10 * h * m[segment] + h01 * ys[segment + 1] + h11 * h * m[segment + 1]
            table[i] = Float(min(max(y, 0), 1))
        }
        samples = table
    }

    @inline(__always)
    func value(_ x: Float) -> Float {
        if isIdentity { return x }
        // `min(max(NaN, 0), 1)` is still NaN, and `Int(_:)` of NaN stops the app: NaN reads as 0.
        let clamped = x.isNaN ? 0 : min(max(x, 0), 1)
        let position = clamped * Float(samples.count - 1)
        let i = Int(position)
        if i >= samples.count - 1 { return samples[samples.count - 1] }
        let f = position - Float(i)
        return samples[i] + (samples[i + 1] - samples[i]) * f
    }
}

enum PhotoEditColorMath {
    @inline(__always)
    static func luma(_ c: SIMD3<Float>) -> Float {
        0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
    }

    @inline(__always)
    static func smoothstep(_ x: Float) -> Float {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Inverse of smoothstep on 0...1.
    @inline(__always)
    static func inverseSmoothstep(_ x: Float) -> Float {
        let t = min(max(x, 0), 1)
        return 0.5 - sin(asin(1 - 2 * t) / 3)
    }

    /// RGB (0...1) -> hue (degrees 0..<360), saturation, lightness (HSL).
    static func rgbToHSL(_ c: SIMD3<Float>) -> (h: Float, s: Float, l: Float) {
        let maxV = max(c.x, max(c.y, c.z))
        let minV = min(c.x, min(c.y, c.z))
        let l = (maxV + minV) / 2
        let d = maxV - minV
        if d < 1e-6 { return (0, 0, l) }
        let s = l > 0.5 ? d / max(2 - maxV - minV, 1e-6) : d / max(maxV + minV, 1e-6)
        var h: Float
        if maxV == c.x {
            h = (c.y - c.z) / d + (c.y < c.z ? 6 : 0)
        } else if maxV == c.y {
            h = (c.z - c.x) / d + 2
        } else {
            h = (c.x - c.y) / d + 4
        }
        h *= 60
        return (h, min(max(s, 0), 1), l)
    }

    static func hslToRGB(h: Float, s: Float, l: Float) -> SIMD3<Float> {
        if s <= 1e-6 { return SIMD3(repeating: l) }
        let hue = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func channel(_ t0: Float) -> Float {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return SIMD3(channel(hue + 1.0 / 3), channel(hue), channel(hue - 1.0 / 3))
    }

    /// The pure colour of a hue (full saturation, lightness 0.5).
    static func hueColor(_ degrees: Double) -> SIMD3<Float> {
        hslToRGB(h: Float(degrees), s: 1, l: 0.5)
    }

    /// Weights of the eight hue bands for a hue (two neighbouring bands share it; they sum to 1).
    static func bandWeights(hue: Float) -> [Float] {
        let bands = PhotoEditHueBand.allCases
        var weights = [Float](repeating: 0, count: bands.count)
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        // Centres in order, with red repeated at 360 to close the circle.
        let centres = bands.map { Float($0.centre) } + [360]
        for i in 0..<(centres.count - 1) where h >= centres[i] && h <= centres[i + 1] {
            let span = centres[i + 1] - centres[i]
            let t = span > 0 ? (h - centres[i]) / span : 0
            // Smooth the hand-over so a gradient of hues shows no visible step.
            let s = smoothstep(t)
            weights[i] += 1 - s
            weights[(i + 1) % bands.count] += s
            break
        }
        return weights
    }
}

/// The colour work of one adjustment group, ready to evaluate per colour.
struct PhotoEditColorProgram: Sendable {
    // Tone, -1...1
    var contrast: Float = 0
    var whites: Float = 0
    var blacks: Float = 0
    /// Only the brightening part of Highlights (recovery is done spatially before the table).
    var highlightsUp: Float = 0
    /// Only the deepening part of Shadows (lifting is done spatially before the table).
    var shadowsDown: Float = 0
    // Colour, -1...1
    var vibrance: Float = 0
    var saturation: Float = 0
    var hslHue = [Float](repeating: 0, count: 8)
    var hslSaturation = [Float](repeating: 0, count: 8)
    var hslLuminance = [Float](repeating: 0, count: 8)
    var monochrome = false
    var bwMix = [Float](repeating: 0, count: 8)
    // Grading
    var gradeHue = [Float](repeating: 0, count: 3)
    var gradeSaturation = [Float](repeating: 0, count: 3)
    var gradeLuminance = [Float](repeating: 0, count: 3)
    var gradeBlending: Float = 0.5
    var gradeBalance: Float = 0
    // Levels, 0...1
    var inBlack: Float = 0
    var inWhite: Float = 1
    var gamma: Float = 1
    var outBlack: Float = 0
    var outWhite: Float = 1
    // Curves
    var rgbCurve = PhotoEditCurveTable(.identity)
    var redCurve = PhotoEditCurveTable(.identity)
    var greenCurve = PhotoEditCurveTable(.identity)
    var blueCurve = PhotoEditCurveTable(.identity)

    init() {}

    init(group: PhotoEditAdjustmentGroup) {
        let g = group
        func v(_ p: PhotoEditParam) -> Float { Float(g[p]) }
        contrast = v(.contrast) / 100
        whites = v(.whites) / 100
        blacks = v(.blacks) / 100
        highlightsUp = max(0, v(.highlights)) / 100
        shadowsDown = min(0, v(.shadows)) / 100
        vibrance = v(.vibrance) / 100
        saturation = v(.saturation) / 100
        for (i, band) in PhotoEditHueBand.allCases.enumerated() {
            hslHue[i] = v(.hslHue(band)) / 100
            hslSaturation[i] = v(.hslSaturation(band)) / 100
            hslLuminance[i] = v(.hslLuminance(band)) / 100
            bwMix[i] = v(.bwMix(band)) / 100
        }
        monochrome = g[.monochrome] >= 0.5
        for (i, range) in PhotoEditToneRange.allCases.enumerated() {
            gradeHue[i] = v(.gradeHue(range))
            gradeSaturation[i] = v(.gradeSaturation(range)) / 100
            gradeLuminance[i] = v(.gradeLuminance(range)) / 100
        }
        gradeBlending = v(.gradeBlending) / 100
        gradeBalance = v(.gradeBalance) / 100
        inBlack = v(.levelsInputBlack) / 100
        inWhite = max(v(.levelsInputWhite) / 100, inBlack + 0.01)
        gamma = max(v(.levelsGamma), 0.05)
        outBlack = v(.levelsOutputBlack) / 100
        outWhite = v(.levelsOutputWhite) / 100
        rgbCurve = PhotoEditCurveTable(g.curves.rgb)
        redCurve = PhotoEditCurveTable(g.curves.red)
        greenCurve = PhotoEditCurveTable(g.curves.green)
        blueCurve = PhotoEditCurveTable(g.curves.blue)
    }

    private var hasTone: Bool { contrast != 0 || whites != 0 || blacks != 0 || highlightsUp != 0 || shadowsDown != 0 }
    private var hasHSL: Bool { (hslHue + hslSaturation + hslLuminance).contains { $0 != 0 } }
    private var hasGrading: Bool { gradeSaturation.contains { $0 != 0 } || gradeLuminance.contains { $0 != 0 } }
    private var hasLevels: Bool { inBlack != 0 || inWhite != 1 || gamma != 1 || outBlack != 0 || outWhite != 1 }
    private var hasCurves: Bool { !(rgbCurve.isIdentity && redCurve.isIdentity && greenCurve.isIdentity && blueCurve.isIdentity) }

    /// Nothing to do: the table can be skipped.
    var isIdentity: Bool {
        !hasTone && !hasHSL && vibrance == 0 && saturation == 0 && !monochrome && !hasGrading && !hasLevels && !hasCurves
    }

    // MARK: Steps

    /// The tone sliders on one channel value.
    @inline(__always)
    func tone(_ x0: Float) -> Float {
        let x = min(max(x0, 0), 1)
        let inv = 1 - x
        var y = x + blacks * 0.1 * inv * inv * inv + whites * 0.1 * x * x * x
        y += highlightsUp * 0.3 * x * x * inv
        y += shadowsDown * 0.3 * x * inv * inv
        y = min(max(y, 0), 1)
        if contrast > 0 {
            y += (PhotoEditColorMath.smoothstep(y) - y) * contrast
        } else if contrast < 0 {
            y += (PhotoEditColorMath.inverseSmoothstep(y) - y) * (-contrast) * 0.8
        }
        return min(max(y, 0), 1)
    }

    func applyHSL(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let hsl = PhotoEditColorMath.rgbToHSL(c)
        if hsl.s < 1e-4 { return c }
        let w = PhotoEditColorMath.bandWeights(hue: hsl.h)
        var dh: Float = 0, ds: Float = 0, dl: Float = 0
        for i in 0..<8 where w[i] > 0 {
            dh += w[i] * hslHue[i]
            ds += w[i] * hslSaturation[i]
            dl += w[i] * hslLuminance[i]
        }
        let h = hsl.h + dh * 30
        let s = min(max(hsl.s * (1 + ds), 0), 1)
        let l = min(max(hsl.l + dl * 0.25 * hsl.s, 0), 1)
        return PhotoEditColorMath.hslToRGB(h: h, s: s, l: l)
    }

    func applyVibranceSaturation(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let y = PhotoEditColorMath.luma(c)
        let chroma = max(c.x, max(c.y, c.z)) - min(c.x, min(c.y, c.z))
        var factor: Float = 1 + saturation
        if vibrance != 0 {
            // Skin tones (orange) are protected from vibrance, as in other editors.
            let hue = PhotoEditColorMath.rgbToHSL(c).h
            let skin = PhotoEditColorMath.bandWeights(hue: hue)[1]
            let strength = vibrance > 0 ? vibrance * (1 - chroma) * (1 - chroma) * (1 - 0.5 * skin) : vibrance * (1 - 0.5 * chroma)
            factor *= 1 + strength
        }
        factor = max(factor, 0)
        let out = SIMD3<Float>(repeating: y) + (c - SIMD3<Float>(repeating: y)) * factor
        return simd_clamp(out, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
    }

    func applyMonochrome(_ c: SIMD3<Float>) -> SIMD3<Float> {
        var gray = PhotoEditColorMath.luma(c)
        if bwMix.contains(where: { $0 != 0 }) {
            let hsl = PhotoEditColorMath.rgbToHSL(c)
            let w = PhotoEditColorMath.bandWeights(hue: hsl.h)
            var m: Float = 0
            for i in 0..<8 { m += w[i] * bwMix[i] }
            gray = gray * (1 + m * hsl.s)
        }
        gray = min(max(gray, 0), 1)
        return SIMD3(repeating: gray)
    }

    /// Weights of shadows, midtones and highlights for a luminance.
    func gradeWeights(luma y: Float) -> SIMD3<Float> {
        let pivot = 0.5 - gradeBalance * 0.25
        let exponent = 1 / (0.5 + gradeBlending)
        let ws = pow(max(0, 1 - y / pivot), exponent)
        let wh = pow(max(0, (y - pivot) / (1 - pivot)), exponent)
        let wm = max(0, 1 - ws - wh)
        return SIMD3(ws, wm, wh)
    }

    func applyGrading(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let y = PhotoEditColorMath.luma(c)
        let w = gradeWeights(luma: y)
        var out = c
        for i in 0..<3 {
            let weight = w[i]
            if weight == 0 { continue }
            if gradeSaturation[i] != 0 {
                let colour = PhotoEditColorMath.hueColor(Double(gradeHue[i]))
                let offset = colour - SIMD3<Float>(repeating: PhotoEditColorMath.luma(colour))
                out += offset * (weight * gradeSaturation[i] * 0.3)
            }
            if gradeLuminance[i] != 0 {
                out += SIMD3<Float>(repeating: weight * gradeLuminance[i] * 0.2)
            }
        }
        return simd_clamp(out, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
    }

    @inline(__always)
    func applyLevels(_ x: Float) -> Float {
        var t = min(max((x - inBlack) / (inWhite - inBlack), 0), 1)
        if gamma != 1 { t = pow(t, 1 / gamma) }
        return outBlack + t * (outWhite - outBlack)
    }

    /// The whole program on one colour.
    func apply(_ input: SIMD3<Float>) -> SIMD3<Float> {
        var c = simd_clamp(input, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
        if hasTone { c = SIMD3(tone(c.x), tone(c.y), tone(c.z)) }
        if hasHSL { c = applyHSL(c) }
        if vibrance != 0 || saturation != 0 { c = applyVibranceSaturation(c) }
        if monochrome { c = applyMonochrome(c) }
        if hasGrading { c = applyGrading(c) }
        if hasCurves {
            c = SIMD3(rgbCurve.value(c.x), rgbCurve.value(c.y), rgbCurve.value(c.z))
            c = SIMD3(redCurve.value(c.x), greenCurve.value(c.y), blueCurve.value(c.z))
        }
        if hasLevels { c = SIMD3(applyLevels(c.x), applyLevels(c.y), applyLevels(c.z)) }
        return simd_clamp(c, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
    }
}

/// White balance of non-RAW photos (and of local groups) as channel gains in linear light, so a
/// neutral point picked with the eyedropper can be solved exactly.
enum PhotoEditWhiteBalance {
    /// Stops of red/blue gain at temperature ±100.
    static let temperatureStops: Double = 0.9
    /// Stops of green gain at tint ±100.
    static let tintStops: Double = 0.6

    /// Linear RGB gains for temperature and tint (-100...100).
    static func gains(temperature: Double, tint: Double) -> SIMD3<Double> {
        let a = temperatureStops / 100 * log(2.0)
        let c = tintStops / 100 * log(2.0)
        return SIMD3(exp(a * temperature), exp(-c * tint), exp(-a * temperature))
    }

    /// The temperature and tint that make a sampled linear colour neutral (clamped to the slider range).
    static func neutralize(_ rgb: SIMD3<Double>) -> (temperature: Double, tint: Double) {
        let r = max(rgb.x, 1e-6), g = max(rgb.y, 1e-6), b = max(rgb.z, 1e-6)
        let a = temperatureStops / 100 * log(2.0)
        let c = tintStops / 100 * log(2.0)
        let temperature = log(b / r) / (2 * a)
        let tint = log(g / (r * b).squareRoot()) / c
        return (min(max(temperature, -100), 100), min(max(tint, -100), 100))
    }
}
