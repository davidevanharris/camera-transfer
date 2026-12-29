import Foundation
import CoreGraphics

// Video editor: the project model. A project is a recipe; it never contains or changes media. Originals
// (in Photos, in this app's On iPhone files, or chosen from Files) are only read. Recorded voice-overs and
// music copied in from Files live in the project's own Media folder.
//
// Layout, as in Final Cut Pro:
// - `clips`: the magnetic primary storyline. Clips sit back to back; removing or trimming one closes the gap.
//   A transition overlaps a clip with the next one (iMovie-style: the project gets shorter by its length).
// - `connected`: B-roll, picture in picture, photos and titles above the storyline. Each is connected to a
//   storyline clip (`anchor`), so it moves with that clip. Lane 1 is just above the storyline.
// - `audio`: music, voice-over, sound effects and detached clip audio, below the storyline.
// - `markers` and `captions` are anchored the same way.
//
// Files are versioned (`schemaVersion`). Older files are migrated when read; files from a newer version of
// the app are refused with a clear message instead of being half-read.

enum EditorProjectError: LocalizedError, Equatable {
    case newerVersion(Int)
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .newerVersion(let version):
            return "This project was saved by a newer version of the app (project format \(version)). Update the app to open it."
        case .unreadable(let reason):
            return "This project could not be read: \(reason)"
        }
    }
}

// MARK: - Media

/// Where a clip's media comes from. Only references: the editor never copies or changes originals.
enum EditorMediaRef: Hashable, Sendable, Codable {
    /// A video or photo in Photos (local identifier).
    case photos(String)
    /// A file in this app's On iPhone files, relative to Documents (stable across app updates).
    case appFile(String)
    /// A file in the project's own Media folder (recorded voice-over, music copied from Files).
    case projectFile(String)
    /// An absolute path (temporary files and tests). Not stable across reinstalls.
    case file(String)
    /// No media (titles, gaps).
    case none

    /// Stable text for caches (thumbnails, waveforms, proxies, analysis).
    var cacheKey: String {
        switch self {
        case .photos(let id): return "photos:" + id
        case .appFile(let path): return "app:" + path
        case .projectFile(let name): return "project:" + name
        case .file(let path): return "file:" + path
        case .none: return "none"
        }
    }

    var displayName: String {
        switch self {
        case .photos: return "Video from Photos"
        case .appFile(let path): return (path as NSString).lastPathComponent
        case .projectFile(let name): return name
        case .file(let path): return (path as NSString).lastPathComponent
        case .none: return ""
        }
    }

    var isNone: Bool { self == .none }
}

/// What the editor measured about a piece of media (kept in the project so layout never waits for I/O).
struct EditorMediaInfo: Hashable, Sendable, Codable {
    var duration: EditorTime
    /// Pixel size as stored (before the orientation transform).
    var naturalWidth: Double
    var naturalHeight: Double
    /// The track's preferred transform (a, b, c, d, tx, ty).
    var transform: [Double] = [1, 0, 0, 1, 0, 0]
    var frameRate: Double = 30
    var hasVideo = true
    var hasAudio = false
    var isStill = false
    var isHDR = false
    /// "HEVC", "H.264", "ProRes", "JPEG"...
    var codec: String = ""
    var bitsPerComponent: Int = 8

    var affineTransform: CGAffineTransform {
        guard transform.count == 6 else { return .identity }
        return CGAffineTransform(a: transform[0], b: transform[1], c: transform[2], d: transform[3], tx: transform[4], ty: transform[5])
    }

    /// Size as shown (after the orientation transform).
    var displaySize: CGSize {
        let rect = CGRect(x: 0, y: 0, width: naturalWidth, height: naturalHeight).applying(affineTransform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    var isLargerThanHD: Bool { max(displaySize.width, displaySize.height) > 1920.5 }
}

// MARK: - Clip properties

enum EditorClipKind: String, Hashable, Sendable, Codable, CaseIterable {
    case video
    case photo
    /// One frame of a video held for `sourceRange.duration`; the frame is at `sourceRange.start`.
    case freezeFrame
    /// Empty time (black, or transparent in a connected lane).
    case gap
    case title

    var label: String {
        switch self {
        case .video: return "Video"
        case .photo: return "Photo"
        case .freezeFrame: return "Freeze Frame"
        case .gap: return "Gap"
        case .title: return "Title"
        }
    }

    var symbol: String {
        switch self {
        case .video: return "film"
        case .photo: return "photo"
        case .freezeFrame: return "pause.rectangle"
        case .gap: return "rectangle.dashed"
        case .title: return "textformat"
        }
    }

    /// Duration is chosen freely (not limited by the media).
    var hasFreeDuration: Bool { self != .video }
}

/// A volume point, in clip-local timeline time. Gain is linear (1 = as recorded, 0.5 ≈ -6 dB).
struct EditorVolumeKeyframe: Hashable, Sendable, Codable {
    var time: EditorTime
    var gain: Double
}

struct EditorClipAudio: Hashable, Sendable, Codable {
    /// The audio mix cannot raise a sound above the level it was recorded at, so 1 (100 %) is the most.
    static let maximumGain = 1.0

    /// Linear gain 0...1.
    var volume: Double = 1
    var muted = false
    var fadeIn: EditorTime = .zero
    var fadeOut: EditorTime = .zero
    /// When not empty, the volume follows these points (linear between them, flat outside).
    var keyframes: [EditorVolumeKeyframe] = []
    /// The sound plays from a separate item in the audio lanes (Detach Audio).
    var detached = false
    /// Gain from Normalize Loudness (linear), applied on top of everything else.
    var normalizeGain: Double? = nil

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        fadeIn = try c.decodeIfPresent(EditorTime.self, forKey: .fadeIn) ?? .zero
        fadeOut = try c.decodeIfPresent(EditorTime.self, forKey: .fadeOut) ?? .zero
        keyframes = try c.decodeIfPresent([EditorVolumeKeyframe].self, forKey: .keyframes) ?? []
        detached = try c.decodeIfPresent(Bool.self, forKey: .detached) ?? false
        normalizeGain = try c.decodeIfPresent(Double.self, forKey: .normalizeGain)
    }

    /// Volume before fades, at clip-local time `t`.
    func level(at t: EditorTime) -> Double {
        let sorted = keyframes.sorted { $0.time < $1.time }
        guard let first = sorted.first, let last = sorted.last else { return volume }
        if t <= first.time { return first.gain }
        if t >= last.time { return last.gain }
        for index in 1..<sorted.count where t <= sorted[index].time {
            let a = sorted[index - 1], b = sorted[index]
            let span = Double((b.time - a.time).ticks)
            let f = span > 0 ? Double((t - a.time).ticks) / span : 1
            return a.gain + (b.gain - a.gain) * f
        }
        return last.gain
    }

    /// Full gain at clip-local time `t` for a clip of `duration` (fades, mute and normalisation included).
    func gain(at t: EditorTime, duration: EditorTime) -> Double {
        if muted || detached { return 0 }
        var value = level(at: t) * (normalizeGain ?? 1)
        if fadeIn.ticks > 0, t < fadeIn {
            value *= max(0, Double(t.ticks) / Double(fadeIn.ticks))
        }
        let untilEnd = duration - t
        if fadeOut.ticks > 0, untilEnd < fadeOut {
            value *= max(0, Double(untilEnd.ticks) / Double(fadeOut.ticks))
        }
        return min(max(0, value), Self.maximumGain)
    }
}

/// A normalised rectangle (0...1, origin top left) in the upright source picture.
struct EditorRect: Hashable, Sendable, Codable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let full = EditorRect(x: 0, y: 0, width: 1, height: 1)

    var isFull: Bool { abs(x) < 1e-6 && abs(y) < 1e-6 && abs(width - 1) < 1e-6 && abs(height - 1) < 1e-6 }

    /// Kept inside 0...1 and at least 5 % in each direction.
    var clamped: EditorRect {
        let w = min(1, max(0.05, width)), h = min(1, max(0.05, height))
        return EditorRect(x: min(max(0, x), 1 - w), y: min(max(0, y), 1 - h), width: w, height: h)
    }
}

/// Position, scale and rotation at a moment (clip-local timeline time).
struct EditorTransformKeyframe: Hashable, Sendable, Codable {
    var time: EditorTime
    var scale: Double = 1
    /// Fractions of the frame width / height; positive is right / down.
    var positionX: Double = 0
    var positionY: Double = 0
    /// Degrees, clockwise.
    var rotation: Double = 0
}

struct EditorTransform: Hashable, Sendable, Codable {
    var crop: EditorRect = .full
    /// Rotation in steps of 90° clockwise (0...3), applied before everything else.
    var quarterTurns = 0
    var flipHorizontal = false
    var flipVertical = false
    /// Fill the frame (cropping the picture) instead of fitting it inside.
    var fill = false
    var scale: Double = 1
    var positionX: Double = 0
    var positionY: Double = 0
    var rotation: Double = 0
    /// When not empty, scale, position and rotation follow these points (eased between them).
    var keyframes: [EditorTransformKeyframe] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        crop = try c.decodeIfPresent(EditorRect.self, forKey: .crop) ?? .full
        quarterTurns = try c.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? 0
        flipHorizontal = try c.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? false
        flipVertical = try c.decodeIfPresent(Bool.self, forKey: .flipVertical) ?? false
        fill = try c.decodeIfPresent(Bool.self, forKey: .fill) ?? false
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        positionX = try c.decodeIfPresent(Double.self, forKey: .positionX) ?? 0
        positionY = try c.decodeIfPresent(Double.self, forKey: .positionY) ?? 0
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        keyframes = try c.decodeIfPresent([EditorTransformKeyframe].self, forKey: .keyframes) ?? []
    }

    var isIdentity: Bool {
        crop.isFull && quarterTurns % 4 == 0 && !flipHorizontal && !flipVertical && !fill
            && abs(scale - 1) < 1e-9 && abs(positionX) < 1e-9 && abs(positionY) < 1e-9 && abs(rotation) < 1e-9 && keyframes.isEmpty
    }

    /// Scale, position and rotation at clip-local time `t` (smoothstep easing between keyframes).
    func state(at t: EditorTime) -> EditorTransformKeyframe {
        let sorted = keyframes.sorted { $0.time < $1.time }
        guard let first = sorted.first, let last = sorted.last else {
            return EditorTransformKeyframe(time: t, scale: scale, positionX: positionX, positionY: positionY, rotation: rotation)
        }
        if t <= first.time { return first }
        if t >= last.time { return last }
        for index in 1..<sorted.count where t <= sorted[index].time {
            let a = sorted[index - 1], b = sorted[index]
            let span = Double((b.time - a.time).ticks)
            let linear = span > 0 ? Double((t - a.time).ticks) / span : 1
            let f = linear * linear * (3 - 2 * linear)
            func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * f }
            return EditorTransformKeyframe(time: t, scale: mix(a.scale, b.scale), positionX: mix(a.positionX, b.positionX),
                                           positionY: mix(a.positionY, b.positionY), rotation: mix(a.rotation, b.rotation))
        }
        return last
    }
}

/// Colour looks built from Core Image filters (no downloaded LUTs).
enum EditorLook: String, Hashable, Sendable, Codable, CaseIterable {
    case none, vivid, warm, cool, mono, noir, faded, tealOrange, sepia

    var label: String {
        switch self {
        case .none: return "None"
        case .vivid: return "Vivid"
        case .warm: return "Warm"
        case .cool: return "Cool"
        case .mono: return "Mono"
        case .noir: return "Noir"
        case .faded: return "Faded Film"
        case .tealOrange: return "Teal and Orange"
        case .sepia: return "Sepia"
        }
    }
}

struct EditorColor: Hashable, Sendable, Codable {
    /// Exposure in stops (-2...2).
    var exposure: Double = 0
    /// 0.5...1.5, 1 = unchanged.
    var contrast: Double = 1
    /// 0...2, 1 = unchanged.
    var saturation: Double = 1
    /// -1 (cooler) ... 1 (warmer).
    var temperature: Double = 0
    /// -1 (green) ... 1 (magenta).
    var tint: Double = 0
    /// Output levels at inputs 0, 0.25, 0.5, 0.75 and 1 (a tone curve).
    var curve: [Double] = EditorColor.neutralCurve
    var look: EditorLook = .none
    /// How much of the look (0...1).
    var lookAmount: Double = 1

    static let neutralCurve: [Double] = [0, 0.25, 0.5, 0.75, 1]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 0
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0
        let decodedCurve = try c.decodeIfPresent([Double].self, forKey: .curve) ?? Self.neutralCurve
        curve = decodedCurve.count == 5 ? decodedCurve : Self.neutralCurve
        look = try c.decodeIfPresent(EditorLook.self, forKey: .look) ?? .none
        lookAmount = try c.decodeIfPresent(Double.self, forKey: .lookAmount) ?? 1
    }

    var isNeutral: Bool {
        abs(exposure) < 1e-6 && abs(contrast - 1) < 1e-6 && abs(saturation - 1) < 1e-6 && abs(temperature) < 1e-6
            && abs(tint) < 1e-6 && curve == Self.neutralCurve && (look == .none || lookAmount <= 0)
    }
}

enum EditorBlendMode: String, Hashable, Sendable, Codable, CaseIterable {
    case normal, multiply, screen, overlay, softLight, lighten, darken, add, difference

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiply"
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .softLight: return "Soft Light"
        case .lighten: return "Lighten"
        case .darken: return "Darken"
        case .add: return "Add"
        case .difference: return "Difference"
        }
    }
}

/// Removes a colour range (green or blue screen).
struct EditorChromaKey: Hashable, Sendable, Codable {
    /// Hue to remove, degrees (120 green, 240 blue).
    var hue: Double = 120
    /// Hue half-width, degrees.
    var tolerance: Double = 30
    /// Width of the soft edge, degrees.
    var softness: Double = 15
    /// Minimum saturation keyed (greys are never removed).
    var minimumSaturation: Double = 0.25
}

/// How a connected clip sits over the picture below.
struct EditorCompositing: Hashable, Sendable, Codable {
    var opacity: Double = 1
    var blend: EditorBlendMode = .normal
    var chromaKey: EditorChromaKey? = nil
    /// Opacity fade in and out (picture), clip-local.
    var fadeIn: EditorTime = .zero
    var fadeOut: EditorTime = .zero

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        blend = try c.decodeIfPresent(EditorBlendMode.self, forKey: .blend) ?? .normal
        chromaKey = try c.decodeIfPresent(EditorChromaKey.self, forKey: .chromaKey)
        fadeIn = try c.decodeIfPresent(EditorTime.self, forKey: .fadeIn) ?? .zero
        fadeOut = try c.decodeIfPresent(EditorTime.self, forKey: .fadeOut) ?? .zero
    }

    func opacity(at t: EditorTime, duration: EditorTime) -> Double {
        var value = opacity
        if fadeIn.ticks > 0, t < fadeIn { value *= max(0, Double(t.ticks) / Double(fadeIn.ticks)) }
        let left = duration - t
        if fadeOut.ticks > 0, left < fadeOut { value *= max(0, Double(left.ticks) / Double(fadeOut.ticks)) }
        return min(1, max(0, value))
    }
}

// MARK: - Titles

enum EditorTitleStyle: String, Hashable, Sendable, Codable, CaseIterable {
    case centered, lowerThird, credits, upperThird

    var label: String {
        switch self {
        case .centered: return "Centered"
        case .lowerThird: return "Lower Third"
        case .credits: return "Credits"
        case .upperThird: return "Upper Third"
        }
    }
}

enum EditorTitleFont: String, Hashable, Sendable, Codable, CaseIterable {
    case system, rounded, serif, monospaced, condensed

    var label: String {
        switch self {
        case .system: return "Default"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .monospaced: return "Monospaced"
        case .condensed: return "Condensed"
        }
    }
}

enum EditorTitleAnimation: String, Hashable, Sendable, Codable, CaseIterable {
    case none, fade, rise, pop, slide

    var label: String {
        switch self {
        case .none: return "None"
        case .fade: return "Fade"
        case .rise: return "Rise"
        case .pop: return "Pop"
        case .slide: return "Slide"
        }
    }
}

enum EditorTitleBackground: String, Hashable, Sendable, Codable, CaseIterable {
    case none, shadow, bar, box

    var label: String {
        switch self {
        case .none: return "None"
        case .shadow: return "Shadow"
        case .bar: return "Bar"
        case .box: return "Box"
        }
    }
}

/// An RGBA colour (0...1), Codable.
struct EditorRGBA: Hashable, Sendable, Codable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    static let white = EditorRGBA(red: 1, green: 1, blue: 1)
    static let black = EditorRGBA(red: 0, green: 0, blue: 0)
    static let yellow = EditorRGBA(red: 1, green: 0.84, blue: 0.04)
    static let presets: [(String, EditorRGBA)] = [
        ("White", .white), ("Black", .black), ("Yellow", .yellow),
        ("Red", EditorRGBA(red: 1, green: 0.27, blue: 0.23)), ("Blue", EditorRGBA(red: 0.3, green: 0.64, blue: 1)),
        ("Green", EditorRGBA(red: 0.2, green: 0.8, blue: 0.4))
    ]
}

struct EditorTitle: Hashable, Sendable, Codable {
    var text: String = "Title"
    /// Second line (a lower third's role or place).
    var subtitle: String = ""
    var style: EditorTitleStyle = .centered
    var font: EditorTitleFont = .system
    var bold = true
    /// Text height as a fraction of the frame height.
    var size: Double = 0.07
    var color: EditorRGBA = .white
    var background: EditorTitleBackground = .shadow
    var backgroundColor: EditorRGBA = EditorRGBA(red: 0, green: 0, blue: 0, alpha: 0.6)
    var animationIn: EditorTitleAnimation = .fade
    var animationOut: EditorTitleAnimation = .fade
    var animationDuration: EditorTime = EditorTime(seconds: 0.5)
    /// Keep the text inside the title-safe area (90 % of the frame).
    var keepInSafeArea = true

    init(text: String = "Title", style: EditorTitleStyle = .centered) {
        self.text = text
        self.style = style
        switch style {
        case .lowerThird, .upperThird:
            size = 0.05
            background = .bar
            animationIn = .slide
            animationOut = .fade
        case .credits:
            size = 0.045
            background = .none
            animationIn = .none
            animationOut = .none
        case .centered:
            break
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        style = try c.decodeIfPresent(EditorTitleStyle.self, forKey: .style) ?? .centered
        font = try c.decodeIfPresent(EditorTitleFont.self, forKey: .font) ?? .system
        bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? true
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? 0.07
        color = try c.decodeIfPresent(EditorRGBA.self, forKey: .color) ?? .white
        background = try c.decodeIfPresent(EditorTitleBackground.self, forKey: .background) ?? .shadow
        backgroundColor = try c.decodeIfPresent(EditorRGBA.self, forKey: .backgroundColor) ?? EditorRGBA(red: 0, green: 0, blue: 0, alpha: 0.6)
        animationIn = try c.decodeIfPresent(EditorTitleAnimation.self, forKey: .animationIn) ?? .fade
        animationOut = try c.decodeIfPresent(EditorTitleAnimation.self, forKey: .animationOut) ?? .fade
        animationDuration = try c.decodeIfPresent(EditorTime.self, forKey: .animationDuration) ?? EditorTime(seconds: 0.5)
        keepInSafeArea = try c.decodeIfPresent(Bool.self, forKey: .keepInSafeArea) ?? true
    }
}

// MARK: - Transitions and stabilisation

enum EditorTransitionKind: String, Hashable, Sendable, Codable, CaseIterable {
    case crossDissolve, fadeThroughBlack, slideLeft, slideRight, wipeLeft, wipeRight, wipeUp, wipeDown

    var label: String {
        switch self {
        case .crossDissolve: return "Cross Dissolve"
        case .fadeThroughBlack: return "Fade Through Black"
        case .slideLeft: return "Slide Left"
        case .slideRight: return "Slide Right"
        case .wipeLeft: return "Wipe Left"
        case .wipeRight: return "Wipe Right"
        case .wipeUp: return "Wipe Up"
        case .wipeDown: return "Wipe Down"
        }
    }
}

struct EditorTransition: Hashable, Sendable, Codable {
    var kind: EditorTransitionKind = .crossDissolve
    var duration: EditorTime = EditorTime(seconds: 1)
}

/// The camera path measured with Vision (translation only) and how much of it to remove.
struct EditorStabilization: Hashable, Sendable, Codable {
    /// Correction per sample, at source times (seconds), as fractions of the frame width / height.
    var sourceTimes: [Double] = []
    var correctionX: [Double] = []
    var correctionY: [Double] = []
    /// 0...1 of the measured correction applied.
    var strength: Double = 1
    /// Zoom applied so the moved picture still fills the frame (1.1 = 10 % crop).
    var zoom: Double = 1.1
    /// One honest line about the result ("Moderate shake removed; rotation is not corrected.").
    var summary: String = ""
    var enabled = true

    /// Interpolated correction at a source time.
    func correction(atSource seconds: Double) -> (x: Double, y: Double) {
        guard enabled, !sourceTimes.isEmpty, sourceTimes.count == correctionX.count, sourceTimes.count == correctionY.count else { return (0, 0) }
        if seconds <= sourceTimes[0] { return (correctionX[0] * strength, correctionY[0] * strength) }
        if let lastTime = sourceTimes.last, seconds >= lastTime {
            return (correctionX[correctionX.count - 1] * strength, correctionY[correctionY.count - 1] * strength)
        }
        var low = 0, high = sourceTimes.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if sourceTimes[mid] <= seconds { low = mid } else { high = mid }
        }
        let span = sourceTimes[high] - sourceTimes[low]
        let f = span > 0 ? (seconds - sourceTimes[low]) / span : 0
        let x = correctionX[low] + (correctionX[high] - correctionX[low]) * f
        let y = correctionY[low] + (correctionY[high] - correctionY[low]) * f
        return (x * strength, y * strength)
    }
}

// MARK: - Clips

struct EditorClip: Hashable, Sendable, Codable, Identifiable {
    static let speedRange: ClosedRange<Double> = 0.1...10

    var id: UUID = UUID()
    var kind: EditorClipKind
    var media: EditorMediaRef
    /// Video: the part of the source used (source time). Other kinds: `duration` is the shown length and,
    /// for a freeze frame, `start` is the held frame.
    var sourceRange: EditorTimeRange
    /// Length of the source media (limits trimming), when known.
    var mediaDuration: EditorTime?
    /// 0.1...10 (video only).
    var speed: Double = 1
    /// Play backwards (uses a reversed copy made in this app's storage).
    var reversed = false
    var audio = EditorClipAudio()
    var transform = EditorTransform()
    var color = EditorColor()
    var stabilization: EditorStabilization? = nil
    var transitionToNext: EditorTransition? = nil
    var title: EditorTitle? = nil
    var name: String = ""
    /// A note shown with the clip (Story Edit puts the spoken words here).
    var note: String = ""
    /// The media's own sound exists.
    var hasAudio = true

    init(id: UUID = UUID(), kind: EditorClipKind, media: EditorMediaRef, sourceRange: EditorTimeRange,
         mediaDuration: EditorTime? = nil, name: String = "", hasAudio: Bool = true) {
        self.id = id
        self.kind = kind
        self.media = media
        self.sourceRange = sourceRange
        self.mediaDuration = mediaDuration
        self.name = name
        self.hasAudio = hasAudio && kind == .video
    }

    static func video(_ media: EditorMediaRef, range: EditorTimeRange, mediaDuration: EditorTime?, name: String = "", hasAudio: Bool = true) -> EditorClip {
        EditorClip(kind: .video, media: media, sourceRange: range, mediaDuration: mediaDuration, name: name, hasAudio: hasAudio)
    }

    static func photo(_ media: EditorMediaRef, duration: EditorTime, name: String = "") -> EditorClip {
        var clip = EditorClip(kind: .photo, media: media, sourceRange: EditorTimeRange(start: .zero, duration: duration), name: name, hasAudio: false)
        clip.transform.fill = true
        return clip
    }

    static func titleClip(_ title: EditorTitle, duration: EditorTime) -> EditorClip {
        var clip = EditorClip(kind: .title, media: .none, sourceRange: EditorTimeRange(start: .zero, duration: duration), name: title.text, hasAudio: false)
        clip.title = title
        return clip
    }

    static func gap(duration: EditorTime) -> EditorClip {
        EditorClip(kind: .gap, media: .none, sourceRange: EditorTimeRange(start: .zero, duration: duration), name: "Gap", hasAudio: false)
    }

    /// Length on the timeline.
    var timelineDuration: EditorTime {
        switch kind {
        case .video: return sourceRange.duration.scaled(by: 1 / max(EditorClip.speedRange.lowerBound, speed))
        default: return sourceRange.duration
        }
    }

    /// Source time shown at clip-local timeline time `t` (video only; reversed counts from the end).
    func sourceTime(atLocal t: EditorTime) -> EditorTime {
        switch kind {
        case .video:
            let offset = t.scaled(by: speed)
            return reversed ? sourceRange.end - offset : sourceRange.start + offset
        case .freezeFrame:
            return sourceRange.start
        default:
            return .zero
        }
    }

    /// Clip-local timeline time showing source time `s` (video only).
    func localTime(atSource s: EditorTime) -> EditorTime {
        guard kind == .video else { return .zero }
        let offset = reversed ? sourceRange.end - s : s - sourceRange.start
        return offset.scaled(by: 1 / max(EditorClip.speedRange.lowerBound, speed))
    }

    var displayName: String {
        if !name.isEmpty { return name }
        if kind == .title { return title?.text.isEmpty == false ? title!.text : "Title" }
        if kind == .gap { return "Gap" }
        return media.displayName.isEmpty ? kind.label : media.displayName
    }

    var playsOwnAudio: Bool { kind == .video && hasAudio && !audio.detached && !audio.muted && !reversed }

    // Tolerant decoding: missing keys get defaults; format 1 kept `volume` and `muted` on the clip itself.
    enum CodingKeys: String, CodingKey {
        case id, kind, media, sourceRange, mediaDuration, speed, reversed, audio, transform, color, stabilization
        case transitionToNext, title, name, note, hasAudio
        case legacyVolume = "volume", legacyMuted = "muted"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decodeIfPresent(EditorClipKind.self, forKey: .kind) ?? .video
        media = try c.decodeIfPresent(EditorMediaRef.self, forKey: .media) ?? .none
        sourceRange = try c.decode(EditorTimeRange.self, forKey: .sourceRange)
        mediaDuration = try c.decodeIfPresent(EditorTime.self, forKey: .mediaDuration)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        reversed = try c.decodeIfPresent(Bool.self, forKey: .reversed) ?? false
        if let audio = try c.decodeIfPresent(EditorClipAudio.self, forKey: .audio) {
            self.audio = audio
        } else {
            var audio = EditorClipAudio()
            audio.volume = try c.decodeIfPresent(Double.self, forKey: .legacyVolume) ?? 1
            audio.muted = try c.decodeIfPresent(Bool.self, forKey: .legacyMuted) ?? false
            self.audio = audio
        }
        transform = try c.decodeIfPresent(EditorTransform.self, forKey: .transform) ?? EditorTransform()
        color = try c.decodeIfPresent(EditorColor.self, forKey: .color) ?? EditorColor()
        stabilization = try c.decodeIfPresent(EditorStabilization.self, forKey: .stabilization)
        transitionToNext = try c.decodeIfPresent(EditorTransition.self, forKey: .transitionToNext)
        title = try c.decodeIfPresent(EditorTitle.self, forKey: .title)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        hasAudio = try c.decodeIfPresent(Bool.self, forKey: .hasAudio) ?? (kind == .video)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(media, forKey: .media)
        try c.encode(sourceRange, forKey: .sourceRange)
        try c.encodeIfPresent(mediaDuration, forKey: .mediaDuration)
        try c.encode(speed, forKey: .speed)
        try c.encode(reversed, forKey: .reversed)
        try c.encode(audio, forKey: .audio)
        try c.encode(transform, forKey: .transform)
        try c.encode(color, forKey: .color)
        try c.encodeIfPresent(stabilization, forKey: .stabilization)
        try c.encodeIfPresent(transitionToNext, forKey: .transitionToNext)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encode(name, forKey: .name)
        try c.encode(note, forKey: .note)
        try c.encode(hasAudio, forKey: .hasAudio)
    }
}

/// Where a connected item, marker or caption sits: an offset from the start of a storyline clip (it moves
/// with that clip), or from the start of the project when `clipID` is nil.
struct EditorAnchor: Hashable, Sendable, Codable {
    var clipID: UUID?
    var offset: EditorTime

    static func absolute(_ time: EditorTime) -> EditorAnchor { EditorAnchor(clipID: nil, offset: time) }
}

/// B-roll, picture in picture, a photo or a title above the storyline.
struct EditorConnectedItem: Hashable, Sendable, Codable, Identifiable {
    var id: UUID = UUID()
    var clip: EditorClip
    var anchor: EditorAnchor
    /// 1 = just above the storyline; higher lanes are drawn on top.
    var lane: Int = 1
    var compositing = EditorCompositing()
}

enum EditorAudioRole: String, Hashable, Sendable, Codable, CaseIterable {
    case music, voiceOver, detached, sound

    var label: String {
        switch self {
        case .music: return "Music"
        case .voiceOver: return "Voice-Over"
        case .detached: return "Clip Sound"
        case .sound: return "Sound"
        }
    }

    var symbol: String {
        switch self {
        case .music: return "music.note"
        case .voiceOver: return "mic"
        case .detached: return "waveform"
        case .sound: return "speaker.wave.2"
        }
    }
}

/// Sound below the storyline.
struct EditorAudioItem: Hashable, Sendable, Codable, Identifiable {
    var id: UUID = UUID()
    var role: EditorAudioRole
    var media: EditorMediaRef
    var sourceRange: EditorTimeRange
    var mediaDuration: EditorTime?
    var speed: Double = 1
    var anchor: EditorAnchor
    /// 1 = just below the storyline.
    var lane: Int = 1
    var audio = EditorClipAudio()
    /// Lower this sound while someone speaks in the storyline (music).
    var duckUnderSpeech = false
    var name: String = ""

    var timelineDuration: EditorTime { sourceRange.duration.scaled(by: 1 / max(EditorClip.speedRange.lowerBound, speed)) }
    var displayName: String { name.isEmpty ? (media.displayName.isEmpty ? role.label : media.displayName) : name }
}

enum EditorMarkerKind: String, Hashable, Sendable, Codable, CaseIterable {
    case standard, toDo, chapter

    var label: String {
        switch self {
        case .standard: return "Marker"
        case .toDo: return "To-Do"
        case .chapter: return "Chapter"
        }
    }

    var symbol: String {
        switch self {
        case .standard: return "bookmark.fill"
        case .toDo: return "checklist"
        case .chapter: return "list.number"
        }
    }
}

struct EditorMarker: Hashable, Sendable, Codable, Identifiable {
    var id: UUID = UUID()
    var anchor: EditorAnchor
    var name: String = ""
    var kind: EditorMarkerKind = .standard
    var done = false
}

struct EditorCaption: Hashable, Sendable, Codable, Identifiable {
    var id: UUID = UUID()
    var anchor: EditorAnchor
    var duration: EditorTime
    var text: String
}

enum EditorCaptionPlacement: String, Hashable, Sendable, Codable, CaseIterable {
    case bottom, top

    var label: String { self == .bottom ? "Bottom" : "Top" }
}

struct EditorCaptionTrack: Hashable, Sendable, Codable {
    var segments: [EditorCaption] = []
    /// Draw the captions into the exported picture (otherwise only a subtitle file is offered).
    var burnIn = false
    var showInViewer = true
    var placement: EditorCaptionPlacement = .bottom
    /// Language used ("en-US").
    var localeIdentifier: String? = nil

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        segments = try c.decodeIfPresent([EditorCaption].self, forKey: .segments) ?? []
        burnIn = try c.decodeIfPresent(Bool.self, forKey: .burnIn) ?? false
        showInViewer = try c.decodeIfPresent(Bool.self, forKey: .showInViewer) ?? true
        placement = try c.decodeIfPresent(EditorCaptionPlacement.self, forKey: .placement) ?? .bottom
        localeIdentifier = try c.decodeIfPresent(String.self, forKey: .localeIdentifier)
    }
}

/// Lowering music while someone speaks.
struct EditorDucking: Hashable, Sendable, Codable {
    /// Linear gain while speech plays (0.25 ≈ -12 dB).
    var duckedGain: Double = 0.25
    var attack: EditorTime = EditorTime(seconds: 0.3)
    var release: EditorTime = EditorTime(seconds: 0.6)
    /// Speech gaps shorter than this stay ducked (no pumping between words).
    var holdGap: EditorTime = EditorTime(seconds: 0.8)
}

enum EditorDynamicRange: String, Hashable, Sendable, Codable, CaseIterable {
    case sdr, hdr

    var label: String { self == .hdr ? "HDR (HLG)" : "SDR" }
}

struct EditorProjectSettings: Hashable, Sendable, Codable {
    var renderWidth: Int = 1920
    var renderHeight: Int = 1080
    var frameRate: EditorFrameRate = .fps30
    var dynamicRange: EditorDynamicRange = .sdr
    /// Play smaller copies of 4K and HDR footage while editing (export always uses the originals).
    var useProxies = true
    /// Take size and frame rate from the first video once it has been measured (new and imported projects).
    var matchFirstClip = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Held to a sane range: a damaged size reached `Int(_:)` at export and stopped the app.
        renderWidth = try min(max(c.decodeIfPresent(Int.self, forKey: .renderWidth) ?? 1920, 16), 16_384)
        renderHeight = try min(max(c.decodeIfPresent(Int.self, forKey: .renderHeight) ?? 1080, 16), 16_384)
        frameRate = try c.decodeIfPresent(EditorFrameRate.self, forKey: .frameRate) ?? .fps30
        dynamicRange = try c.decodeIfPresent(EditorDynamicRange.self, forKey: .dynamicRange) ?? .sdr
        useProxies = try c.decodeIfPresent(Bool.self, forKey: .useProxies) ?? true
        matchFirstClip = try c.decodeIfPresent(Bool.self, forKey: .matchFirstClip) ?? false
    }

    var renderSize: CGSize { CGSize(width: renderWidth, height: renderHeight) }
    var isPortrait: Bool { renderHeight > renderWidth }
}

/// Where a project came from (Story Edit, Find Clips).
struct EditorProjectOrigin: Hashable, Sendable, Codable {
    var source: String
    var detail: String = ""
    var created: Date = Date()
}

/// Analysis kept with the project, keyed by `EditorMediaRef.cacheKey`.
struct EditorProjectAnalysis: Hashable, Sendable, Codable {
    /// Speech found by the on-device sound classifier, source seconds.
    var speech: [String: [EditorTimeRange]] = [:]
    /// Measured media facts.
    var media: [String: EditorMediaInfo] = [:]
}

struct EditorProject: Hashable, Sendable, Codable, Identifiable {
    /// 1: first format (clip volume on the clip). 2: clip sound settings grouped in `audio`.
    static let currentSchemaVersion = 2

    var schemaVersion = EditorProject.currentSchemaVersion
    var id = UUID()
    var title: String
    var created = Date()
    var modified = Date()
    var settings = EditorProjectSettings()
    var clips: [EditorClip] = []
    var connected: [EditorConnectedItem] = []
    var audio: [EditorAudioItem] = []
    var markers: [EditorMarker] = []
    var captions = EditorCaptionTrack()
    var ducking = EditorDucking()
    var analysis = EditorProjectAnalysis()
    var origin: EditorProjectOrigin? = nil

    init(title: String, settings: EditorProjectSettings = EditorProjectSettings()) {
        self.title = title
        self.settings = settings
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, id, title, created, modified, settings, clips, connected, audio, markers, captions, ducking, analysis, origin
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        if version > Self.currentSchemaVersion { throw EditorProjectError.newerVersion(version) }
        schemaVersion = Self.currentSchemaVersion
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled Project"
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? created
        settings = try c.decodeIfPresent(EditorProjectSettings.self, forKey: .settings) ?? EditorProjectSettings()
        clips = try c.decodeIfPresent([EditorClip].self, forKey: .clips) ?? []
        connected = try c.decodeIfPresent([EditorConnectedItem].self, forKey: .connected) ?? []
        audio = try c.decodeIfPresent([EditorAudioItem].self, forKey: .audio) ?? []
        markers = try c.decodeIfPresent([EditorMarker].self, forKey: .markers) ?? []
        captions = try c.decodeIfPresent(EditorCaptionTrack.self, forKey: .captions) ?? EditorCaptionTrack()
        ducking = try c.decodeIfPresent(EditorDucking.self, forKey: .ducking) ?? EditorDucking()
        analysis = try c.decodeIfPresent(EditorProjectAnalysis.self, forKey: .analysis) ?? EditorProjectAnalysis()
        origin = try c.decodeIfPresent(EditorProjectOrigin.self, forKey: .origin)
    }

    /// The media this project reads (for the "originals are not changed" line and for proxies).
    var referencedMedia: [EditorMediaRef] {
        var seen = Set<EditorMediaRef>()
        var result: [EditorMediaRef] = []
        let all = clips.map(\.media) + connected.map(\.clip.media) + audio.map(\.media)
        for ref in all where !ref.isNone && seen.insert(ref).inserted { result.append(ref) }
        return result
    }
}

/// JSON coding used for project files: stable key order; dates as seconds since 2001 (exact round trip),
/// ISO 8601 text also accepted when reading.
enum EditorProjectCoding {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.timeIntervalSinceReferenceDate)
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: seconds) }
            let text = try container.decode(String.self)
            if let date = ISO8601DateFormatter().date(from: text) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unreadable date: \(text)")
        }
        return decoder
    }

    static func encode(_ project: EditorProject) throws -> Data {
        try encoder().encode(project)
    }

    static func decode(_ data: Data) throws -> EditorProject {
        do {
            return try decoder().decode(EditorProject.self, from: data)
        } catch let error as EditorProjectError {
            throw error
        } catch {
            throw EditorProjectError.unreadable(error.localizedDescription)
        }
    }
}
