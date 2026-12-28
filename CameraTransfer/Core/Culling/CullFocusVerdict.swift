import Foundation
import CoreGraphics

/// Focus Check's verdict (design spec v2, screens 21 to 23): what was examined, what it appears to
/// show, and what it was checked on. Worded as evidence ("appears", "found"), never as certainty. The eye
/// is named only when the subject is a confirmed animal; people and everything else are "the subject".
enum CullFocusVerdict {
    enum Symbol: String, Equatable, Sendable {
        case sharp = "checkmark"
        case slightlySoft = "minus"
        case problem = "exclamationmark.triangle"
        case info = "info.circle"
    }

    /// What the photo shown was decoded from.
    enum Source: Equatable, Sendable {
        case raw, jpeg, photos
        /// A smaller copy (RAW preview, or the original is in iCloud).
        case preview

        var line: String {
            switch self {
            case .raw: return "Checked on the RAW at 100%."
            case .jpeg: return "Checked on the JPEG at 100%."
            case .photos: return "Checked on the photo in Photos at 100%."
            case .preview: return "Checked on a preview; the original is not on this device. Less reliable."
            }
        }
    }

    struct Inputs: Equatable, Sendable {
        var subjectFound: Bool
        /// Relative to the sharpest frame of its burst (0...1).
        var relativeSharpness: Double
        var sharpnessRank: Int
        var burstSize: Int
        var motionBlur = false
        var backgroundSharper = false
        var focusShifted = false
        /// The burst judge found blur that looks intended (moving parts, panning, long exposure, or you said so).
        var intendedBlur = false
        var isAnimal = false
        var eyeOpen = false
        var source: Source = .jpeg
    }

    struct Result: Equatable, Sendable {
        var symbol: Symbol
        var title: String
        var evidence: String
        var source: String
    }

    static let sharpAt = 0.9
    static let slightlySoftAt = 0.7

    /// "Appears sharpest of 14." / "Appears 3rd sharpest of 14." (nothing for a single photo).
    static func rankSentence(rank: Int, of count: Int) -> String {
        guard count > 1 else { return "" }
        return rank <= 1 ? "Appears sharpest of \(count)." : "Appears \(ordinal(rank)) sharpest of \(count)."
    }

    static func ordinal(_ value: Int) -> String {
        let tens = value % 100
        let suffix: String
        if (11...13).contains(tens) {
            suffix = "th"
        } else {
            switch value % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        return "\(value)\(suffix)"
    }

    /// The verdict for the area the analysis examined (the subject, or the centre without one).
    static func subject(_ inputs: Inputs) -> Result {
        let rank = rankSentence(rank: inputs.sharpnessRank, of: inputs.burstSize)
        let sharp = inputs.relativeSharpness >= sharpAt
        let soft = inputs.relativeSharpness < slightlySoftAt
        func join(_ parts: String...) -> String { parts.filter { !$0.isEmpty }.joined(separator: " ") }
        guard inputs.subjectFound else {
            let state = sharp ? "It appears sharp." : (soft ? "It appears soft." : "It appears slightly soft.")
            return Result(symbol: .info, title: "No subject found",
                          evidence: "Checked the centre instead. \(state) Drag the box to the part that matters.",
                          source: inputs.source.line)
        }
        if inputs.intendedBlur {
            return Result(symbol: .sharp, title: "Blur may be intended",
                          evidence: join("Moving parts or water appear blurred; the subject appears sharp.", rank),
                          source: inputs.source.line)
        }
        if inputs.motionBlur {
            return Result(symbol: .problem, title: "Motion blur found on the subject", evidence: rank, source: inputs.source.line)
        }
        if inputs.backgroundSharper {
            return Result(symbol: .problem, title: "Focus appears to be behind the subject",
                          evidence: join("The background appears sharper than the subject.", rank), source: inputs.source.line)
        }
        if inputs.focusShifted {
            return Result(symbol: .problem, title: "Focus appears to be on another spot",
                          evidence: join("The sharpest area differs from most frames of this burst.", rank), source: inputs.source.line)
        }
        if sharp {
            let title = inputs.isAnimal && inputs.eyeOpen ? "Eye appears sharp" : "Subject appears sharp"
            return Result(symbol: .sharp, title: title, evidence: join(rank, "No motion blur found."), source: inputs.source.line)
        }
        if soft {
            return Result(symbol: .problem, title: "Subject appears soft", evidence: rank, source: inputs.source.line)
        }
        return Result(symbol: .slightlySoft, title: "Subject appears slightly soft", evidence: rank, source: inputs.source.line)
    }

    /// The verdict after the box was moved: the area's detail against the sharpest part of the same
    /// photo (`ratio` = area / sharpest cell).
    static func area(ratio: Double, source: Source) -> Result {
        let title: String
        let symbol: Symbol
        if ratio >= 0.75 {
            title = "This area appears sharp."
            symbol = .sharp
        } else if ratio >= 0.45 {
            title = "This area appears slightly soft."
            symbol = .slightlySoft
        } else {
            title = "This area appears soft."
            symbol = .problem
        }
        return Result(symbol: symbol, title: title,
                      evidence: "Compared with the sharpest part of this photo. Double-tap the box to go back to the subject.",
                      source: source.line)
    }

    /// The bars of "Estimated sharpness by frame": 1st, 2nd and 3rd as text.
    static func placeLabel(rank: Int) -> String? {
        rank <= 3 ? ordinal(rank) : nil
    }

    /// The checked box (normalised), `size` image pixels square around `centre`, kept inside the photo.
    static func box(centre: (x: Double, y: Double), pixels: Double, imageWidth: Double, imageHeight: Double) -> NormRect {
        guard imageWidth > 0, imageHeight > 0 else { return NormRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2) }
        let width = min(1, pixels / imageWidth)
        let height = min(1, pixels / imageHeight)
        let x = min(1 - width, max(0, centre.x - width / 2))
        let y = min(1 - height, max(0, centre.y - height / 2))
        return NormRect(x: x, y: y, width: width, height: height)
    }
}

/// Detail of a chosen area against the sharpest part of the same photo, for Focus Check's movable box.
enum CullFocusArea {
    /// Working resolution of the whole photo for the comparison (long edge).
    static let workingLongEdge = 1536

    /// area sharpness / sharpest 6 × 6 cell; nil when the photo or the area is too small to judge.
    static func ratio(image: CGImage, box: NormRect) -> Double? {
        let full = NormRect(x: 0, y: 0, width: 1, height: 1)
        guard let frame = LumaRenderer.render(image, region: full, maxLongEdge: workingLongEdge) else { return nil }
        let reference = FocusMeasure.grid(frame, cells: 6).max() ?? 0
        guard reference > 0 else { return nil }
        let longEdge = Double(max(image.width, image.height))
        let scale = min(1, Double(workingLongEdge) / longEdge)
        let boxLong = max(box.width * Double(image.width), box.height * Double(image.height))
        // The box is dragged on screen; a zero-size layout can make it NaN, which `Int(_:)` traps on.
        let target = Int.clamped((boxLong * scale).rounded(), to: 16...max(16, workingLongEdge))
        guard let area = LumaRenderer.render(image, region: box, maxLongEdge: target) else { return nil }
        return FocusMeasure.measure(area).sharpness / reference
    }
}
