import Foundation

// The photo editor's numeric parameters. An adjustment group stores only the values that differ
// from the default, keyed by these string ids, so a recipe stays small, unknown keys written by a
// newer version survive a round trip, and copy/paste of one section is a filter over keys.

/// One numeric editing parameter ("light.exposure", "hsl.red.hue", ...).
struct PhotoEditParam: Hashable, Codable, Sendable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ raw: String) { self.rawValue = raw }
    init(stringLiteral value: String) { self.rawValue = value }
    var description: String { rawValue }

    init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// The parts of an edit, as the user sees them (tool strip, copy/paste choices, presets).
enum PhotoEditSection: String, Codable, CaseIterable, Identifiable, Sendable {
    case rawDevelop
    case light
    case color
    case curve
    case hsl
    case grading
    case blackWhite
    case levels
    case detail
    case effects
    case optics
    case geometry
    case local
    case retouch
    case layers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rawDevelop: return "RAW"
        case .light: return "Light"
        case .color: return "Color"
        case .curve: return "Curve"
        case .hsl: return "HSL"
        case .grading: return "Grading"
        case .blackWhite: return "B&W"
        case .levels: return "Levels"
        case .detail: return "Detail"
        case .effects: return "Effects"
        case .optics: return "Optics"
        case .geometry: return "Crop"
        case .local: return "Masks"
        case .retouch: return "Retouch"
        case .layers: return "Layers"
        }
    }

    /// Longer name for menus and VoiceOver.
    var longTitle: String {
        switch self {
        case .rawDevelop: return "RAW Develop"
        case .light: return "Light"
        case .color: return "Color"
        case .curve: return "Tone Curve"
        case .hsl: return "Hue, Saturation, Luminance"
        case .grading: return "Color Grading"
        case .blackWhite: return "Black & White"
        case .levels: return "Levels"
        case .detail: return "Detail"
        case .effects: return "Vignette and Grain"
        case .optics: return "Lens Corrections"
        case .geometry: return "Crop and Geometry"
        case .local: return "Masks and Local Adjustments"
        case .retouch: return "Retouch"
        case .layers: return "Layers"
        }
    }

    var symbol: String {
        switch self {
        case .rawDevelop: return "camera.aperture"
        case .light: return "sun.max"
        case .color: return "thermometer.medium"
        case .curve: return "point.topleft.down.to.point.bottomright.curvepath"
        case .hsl: return "paintpalette"
        case .grading: return "circle.circle"
        case .blackWhite: return "circle.lefthalf.filled"
        case .levels: return "chart.bar.xaxis"
        case .detail: return "triangle"
        case .effects: return "circle.dashed"
        case .optics: return "camera.metering.center.weighted"
        case .geometry: return "crop.rotate"
        case .local: return "circle.bottomrighthalf.pattern.checkered"
        case .retouch: return "bandage"
        case .layers: return "square.3.layers.3d"
        }
    }

    /// Sections whose values live in an adjustment group's `values` / `curves`.
    static let valueSections: [PhotoEditSection] = [.light, .color, .curve, .hsl, .grading, .blackWhite, .levels, .detail, .effects, .optics]

    /// Sections a masked (local) group may use. Vignette, grain and lens corrections apply to the
    /// whole frame only.
    static let localSections: Set<PhotoEditSection> = [.light, .color, .curve, .hsl, .grading, .blackWhite, .levels, .detail]
}

/// How a value is shown.
enum PhotoEditValueStyle: Sendable, Equatable {
    /// -100...100, shown with a sign ("+25").
    case signed
    /// 0...100 ("40").
    case amount
    /// Exposure stops ("+0.50 EV").
    case ev
    /// Degrees of hue ("210°").
    case hueDegrees
    /// A plain decimal ("1.20").
    case decimal
    /// Pixels ("1.0 px").
    case pixels
    /// On / off stored as 0 / 1.
    case toggle
}

/// The definition of a parameter: range, default, words.
struct PhotoEditParamSpec: Sendable, Identifiable {
    let param: PhotoEditParam
    let title: String
    let section: PhotoEditSection
    let range: ClosedRange<Double>
    let defaultValue: Double
    let style: PhotoEditValueStyle
    /// What moving it does, for VoiceOver hints.
    let hint: String

    var id: String { param.rawValue }

    /// Step for VoiceOver increment/decrement and keyboard nudges.
    var step: Double {
        switch style {
        case .ev: return 0.1
        case .hueDegrees: return 5
        case .decimal: return (range.upperBound - range.lowerBound) / 50
        case .pixels: return 0.1
        case .toggle: return 1
        case .signed, .amount: return 5
        }
    }

    func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return defaultValue }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// "+0.50 EV", "-25", "210°" (pure, for tests and VoiceOver).
    func format(_ value: Double) -> String {
        switch style {
        case .signed:
            let rounded = Int(value.rounded())
            return rounded > 0 ? "+\(rounded)" : "\(rounded)"
        case .amount:
            return "\(Int(value.rounded()))"
        case .ev:
            let text = String(format: "%.2f", abs(value))
            return (value > 0.004 ? "+" : value < -0.004 ? "\u{2212}" : "") + text + " EV"
        case .hueDegrees:
            return "\(Int(value.rounded()))\u{00B0}"
        case .decimal:
            return String(format: "%.2f", value)
        case .pixels:
            return String(format: "%.1f px", value)
        case .toggle:
            return value >= 0.5 ? "On" : "Off"
        }
    }
}

/// The eight hue bands of HSL and Black & White mix.
enum PhotoEditHueBand: String, CaseIterable, Codable, Sendable, Identifiable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    /// Centre hue in degrees.
    var centre: Double {
        switch self {
        case .red: return 0
        case .orange: return 30
        case .yellow: return 60
        case .green: return 120
        case .aqua: return 180
        case .blue: return 240
        case .purple: return 275
        case .magenta: return 315
        }
    }
}

/// The three ranges of colour grading.
enum PhotoEditToneRange: String, CaseIterable, Codable, Sendable, Identifiable {
    case shadows, midtones, highlights
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

extension PhotoEditParam {
    // Light
    static let exposure: PhotoEditParam = "light.exposure"
    static let contrast: PhotoEditParam = "light.contrast"
    static let highlights: PhotoEditParam = "light.highlights"
    static let shadows: PhotoEditParam = "light.shadows"
    static let whites: PhotoEditParam = "light.whites"
    static let blacks: PhotoEditParam = "light.blacks"
    static let brilliance: PhotoEditParam = "light.brilliance"
    // Color
    static let temperature: PhotoEditParam = "color.temperature"
    static let tint: PhotoEditParam = "color.tint"
    static let vibrance: PhotoEditParam = "color.vibrance"
    static let saturation: PhotoEditParam = "color.saturation"
    // HSL
    static func hslHue(_ band: PhotoEditHueBand) -> PhotoEditParam { PhotoEditParam("hsl.\(band.rawValue).hue") }
    static func hslSaturation(_ band: PhotoEditHueBand) -> PhotoEditParam { PhotoEditParam("hsl.\(band.rawValue).sat") }
    static func hslLuminance(_ band: PhotoEditHueBand) -> PhotoEditParam { PhotoEditParam("hsl.\(band.rawValue).lum") }
    // Grading
    static func gradeHue(_ range: PhotoEditToneRange) -> PhotoEditParam { PhotoEditParam("grade.\(range.rawValue).hue") }
    static func gradeSaturation(_ range: PhotoEditToneRange) -> PhotoEditParam { PhotoEditParam("grade.\(range.rawValue).sat") }
    static func gradeLuminance(_ range: PhotoEditToneRange) -> PhotoEditParam { PhotoEditParam("grade.\(range.rawValue).lum") }
    static let gradeBlending: PhotoEditParam = "grade.blending"
    static let gradeBalance: PhotoEditParam = "grade.balance"
    // Black & White
    static let monochrome: PhotoEditParam = "bw.on"
    static func bwMix(_ band: PhotoEditHueBand) -> PhotoEditParam { PhotoEditParam("bw.\(band.rawValue)") }
    // Levels (percent of the range)
    static let levelsInputBlack: PhotoEditParam = "levels.inBlack"
    static let levelsInputWhite: PhotoEditParam = "levels.inWhite"
    static let levelsGamma: PhotoEditParam = "levels.gamma"
    static let levelsOutputBlack: PhotoEditParam = "levels.outBlack"
    static let levelsOutputWhite: PhotoEditParam = "levels.outWhite"
    // Detail
    static let sharpenAmount: PhotoEditParam = "detail.sharpen"
    static let sharpenRadius: PhotoEditParam = "detail.sharpenRadius"
    static let sharpenMasking: PhotoEditParam = "detail.sharpenMasking"
    static let clarity: PhotoEditParam = "detail.clarity"
    static let texture: PhotoEditParam = "detail.texture"
    static let dehaze: PhotoEditParam = "detail.dehaze"
    static let noiseLuminance: PhotoEditParam = "detail.noiseLuma"
    static let noiseColor: PhotoEditParam = "detail.noiseColor"
    // Effects
    static let vignetteAmount: PhotoEditParam = "effects.vignette"
    static let vignetteMidpoint: PhotoEditParam = "effects.vignetteMidpoint"
    static let vignetteFeather: PhotoEditParam = "effects.vignetteFeather"
    static let grainAmount: PhotoEditParam = "effects.grain"
    static let grainSize: PhotoEditParam = "effects.grainSize"
    // Optics
    static let chromaticAberration: PhotoEditParam = "optics.ca"
    static let distortion: PhotoEditParam = "optics.distortion"

    /// The section a key belongs to (by its prefix), also for keys this version does not know.
    var section: PhotoEditSection? {
        let prefix = rawValue.split(separator: ".").first.map(String.init) ?? ""
        switch prefix {
        case "light": return .light
        case "color": return .color
        case "hsl": return .hsl
        case "grade": return .grading
        case "bw": return .blackWhite
        case "levels": return .levels
        case "detail": return .detail
        case "effects": return .effects
        case "optics": return .optics
        default: return nil
        }
    }

    var spec: PhotoEditParamSpec? { PhotoEditParams.byID[rawValue] }
}

/// The catalogue of every parameter.
enum PhotoEditParams {
    static let all: [PhotoEditParamSpec] = {
        var list: [PhotoEditParamSpec] = []
        func add(_ p: PhotoEditParam, _ title: String, _ section: PhotoEditSection, _ range: ClosedRange<Double> = -100...100,
                 _ def: Double = 0, _ style: PhotoEditValueStyle = .signed, hint: String) {
            list.append(PhotoEditParamSpec(param: p, title: title, section: section, range: range, defaultValue: def, style: style, hint: hint))
        }
        add(.exposure, "Exposure", .light, -5...5, 0, .ev, hint: "Brightens or darkens the whole photo, in stops.")
        add(.contrast, "Contrast", .light, hint: "Spreads or compresses the tones around the middle.")
        add(.highlights, "Highlights", .light, hint: "Negative recovers bright areas; positive brightens them.")
        add(.shadows, "Shadows", .light, hint: "Positive lifts dark areas; negative deepens them.")
        add(.whites, "Whites", .light, hint: "Moves the brightest tones.")
        add(.blacks, "Blacks", .light, hint: "Moves the darkest tones.")
        add(.brilliance, "Brilliance", .light, hint: "Lifts shadows and holds highlights at the same time.")
        add(.temperature, "Temperature", .color, hint: "Negative is cooler (blue), positive warmer (yellow).")
        add(.tint, "Tint", .color, hint: "Negative is greener, positive more magenta.")
        add(.vibrance, "Vibrance", .color, hint: "Raises muted colours more than saturated ones.")
        add(.saturation, "Saturation", .color, hint: "Raises or lowers all colours evenly.")
        for band in PhotoEditHueBand.allCases {
            add(.hslHue(band), "\(band.title) Hue", .hsl, hint: "Shifts \(band.rawValue) colours towards their neighbours.")
            add(.hslSaturation(band), "\(band.title) Saturation", .hsl, hint: "Makes \(band.rawValue) colours stronger or weaker.")
            add(.hslLuminance(band), "\(band.title) Luminance", .hsl, hint: "Makes \(band.rawValue) colours brighter or darker.")
        }
        for range in PhotoEditToneRange.allCases {
            add(.gradeHue(range), "\(range.title) Hue", .grading, 0...360, 0, .hueDegrees, hint: "The colour added to the \(range.rawValue).")
            add(.gradeSaturation(range), "\(range.title) Saturation", .grading, 0...100, 0, .amount, hint: "How strongly the colour is added to the \(range.rawValue).")
            add(.gradeLuminance(range), "\(range.title) Luminance", .grading, hint: "Brightens or darkens the \(range.rawValue).")
        }
        add(.gradeBlending, "Blending", .grading, 0...100, 50, .amount, hint: "How much the three ranges overlap.")
        add(.gradeBalance, "Balance", .grading, hint: "Moves the split between shadows and highlights.")
        add(.monochrome, "Black & White", .blackWhite, 0...1, 0, .toggle, hint: "Turns the photo into black and white.")
        for band in PhotoEditHueBand.allCases {
            add(.bwMix(band), band.title, .blackWhite, hint: "How bright \(band.rawValue) areas become in black and white.")
        }
        add(.levelsInputBlack, "Input Black", .levels, 0...100, 0, .amount, hint: "Tones at or below this become black.")
        add(.levelsInputWhite, "Input White", .levels, 0...100, 100, .amount, hint: "Tones at or above this become white.")
        add(.levelsGamma, "Midtones", .levels, 0.2...5, 1, .decimal, hint: "Above 1 brightens the midtones; below 1 darkens them.")
        add(.levelsOutputBlack, "Output Black", .levels, 0...100, 0, .amount, hint: "The darkest tone the photo keeps.")
        add(.levelsOutputWhite, "Output White", .levels, 0...100, 100, .amount, hint: "The brightest tone the photo keeps.")
        add(.sharpenAmount, "Sharpening", .detail, 0...150, 0, .amount, hint: "Strengthens edges.")
        add(.sharpenRadius, "Sharpen Radius", .detail, 0.5...3, 1, .pixels, hint: "The size of the detail sharpened.")
        add(.sharpenMasking, "Sharpen Masking", .detail, 0...100, 0, .amount, hint: "Higher limits sharpening to edges, leaving flat areas such as sky alone.")
        add(.clarity, "Clarity", .detail, hint: "Local contrast on mid-size detail.")
        add(.texture, "Texture", .detail, hint: "Local contrast on fine detail.")
        add(.dehaze, "Dehaze", .detail, hint: "Positive removes an estimated haze layer; negative adds haze.")
        add(.noiseLuminance, "Noise Reduction", .detail, 0...100, 0, .amount, hint: "Smooths grain in brightness.")
        add(.noiseColor, "Color Noise Reduction", .detail, 0...100, 0, .amount, hint: "Smooths coloured speckles.")
        add(.vignetteAmount, "Vignette", .effects, hint: "Negative darkens the corners; positive lightens them.")
        add(.vignetteMidpoint, "Vignette Midpoint", .effects, 0...100, 50, .amount, hint: "How far the vignette reaches into the frame.")
        add(.vignetteFeather, "Vignette Feather", .effects, 0...100, 50, .amount, hint: "How soft the vignette's edge is.")
        add(.grainAmount, "Grain", .effects, 0...100, 0, .amount, hint: "Adds film-like grain.")
        add(.grainSize, "Grain Size", .effects, 0...100, 25, .amount, hint: "The size of the grain.")
        add(.chromaticAberration, "Chromatic Aberration", .optics, hint: "Moves the red and blue channels to remove coloured fringes at the edges.")
        add(.distortion, "Distortion", .optics, hint: "Negative corrects pincushion, positive corrects barrel distortion (approximate).")
        return list
    }()

    static let byID: [String: PhotoEditParamSpec] = Dictionary(all.map { ($0.param.rawValue, $0) }, uniquingKeysWith: { first, _ in first })

    static func specs(in section: PhotoEditSection) -> [PhotoEditParamSpec] {
        all.filter { $0.section == section }
    }

    static func defaultValue(_ param: PhotoEditParam) -> Double {
        byID[param.rawValue]?.defaultValue ?? 0
    }
}
