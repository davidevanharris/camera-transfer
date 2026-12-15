import Foundation

// Print Picks (screen 42): which kept photos are likely to print well at a chosen paper size. An
// estimate from pixel size, the measured sharpness verdict and the paper's shape, for a print seen at
// arm's length. Photos are never cropped or changed. Pure and unit-tested.

struct PrintSize: Hashable, Sendable, Identifiable {
    /// Short and long side in the unit of `metric` (inches or centimetres).
    var short: Double
    var long: Double
    var metric: Bool

    var id: String { label }
    var label: String {
        func number(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value) }
        return metric ? "\(number(short)) \u{00D7} \(number(long)) cm" : "\(number(short)) \u{00D7} \(number(long))"
    }
    var shortInches: Double { metric ? short / 2.54 : short }
    var longInches: Double { metric ? long / 2.54 : long }

    static let inches: [PrintSize] = [(4, 6), (5, 7), (8, 10), (11, 14), (16, 20)].map { PrintSize(short: $0.0, long: $0.1, metric: false) }
    static let centimetres: [PrintSize] = [(10, 15), (13, 18), (20, 25), (28, 35), (40, 50)].map { PrintSize(short: $0.0, long: $0.1, metric: true) }

    static func sizes(metric: Bool) -> [PrintSize] { metric ? centimetres : inches }
}

/// What the estimate was judged on.
enum PrintSource: String, Hashable, Sendable {
    case raw, jpeg, preview

    var phrase: String {
        switch self {
        case .raw: return "Judged on the RAW."
        case .jpeg: return "Judged on the JPEG."
        case .preview: return "Judged on a preview; the original is in iCloud."
        }
    }
}

/// The sharpness evidence from the on-device analysis.
enum PrintSharpness: Hashable, Sendable {
    case sharp
    /// Soft, with the reason found ("Slight motion blur found.").
    case soft(String)
    case notMeasured
}

struct PrintFacts: Hashable, Sendable {
    var pixelWidth: Int
    var pixelHeight: Int
    var sharpness: PrintSharpness
    var source: PrintSource
    /// The subject's box (0...1, origin top-left), when one was found.
    var subject: NormRect?
}

struct PrintVerdict: Hashable, Sendable {
    var suitable: Bool
    /// "Estimated suitable for 8 × 10" / "May look soft at 8 × 10"
    var title: String
    var detail: String
    /// Share of the long side cut off by the paper's shape.
    var crop: Double
    var cutsSubject: Bool
}

enum PrintEstimate {
    /// Pixels per inch for a sharp print at arm's length; below `minimumPPI` it may look soft.
    static let goodPPI = 200.0
    static let minimumPPI = 150.0

    /// The part of the photo that fits the paper's shape (orientation follows the photo), as the
    /// fractions kept along the photo's width and height.
    static func fit(width: Int, height: Int, size: PrintSize) -> (keepWidth: Double, keepHeight: Double) {
        guard width > 0, height > 0 else { return (1, 1) }
        let landscape = width >= height
        let paper = size.long / size.short
        let photo = Double(max(width, height)) / Double(min(width, height))
        if photo > paper {
            // The photo is longer: its long side is cut.
            let keep = paper / photo
            return landscape ? (keep, 1) : (1, keep)
        } else {
            let keep = photo / paper
            return landscape ? (1, keep) : (keep, 1)
        }
    }

    static func ppi(_ facts: PrintFacts, size: PrintSize) -> Double {
        let keep = fit(width: facts.pixelWidth, height: facts.pixelHeight, size: size)
        let w = Double(facts.pixelWidth) * keep.keepWidth, h = Double(facts.pixelHeight) * keep.keepHeight
        return min(max(w, h) / size.longInches, min(w, h) / size.shortInches)
    }

    /// Largest standard size that is still fine.
    static func largestFine(_ facts: PrintFacts, metric: Bool) -> PrintSize? {
        guard facts.sharpness != .notMeasured || true else { return nil }
        if case .soft = facts.sharpness {
            return PrintSize.sizes(metric: metric).filter { ppi(facts, size: $0) >= goodPPI * 2 }.last
        }
        return PrintSize.sizes(metric: metric).filter { ppi(facts, size: $0) >= goodPPI }.last
    }

    static func cutsSubject(_ facts: PrintFacts, size: PrintSize) -> Bool {
        guard let subject = facts.subject else { return false }
        let keep = fit(width: facts.pixelWidth, height: facts.pixelHeight, size: size)
        let marginX = (1 - keep.keepWidth) / 2, marginY = (1 - keep.keepHeight) / 2
        return subject.x < marginX - 0.01 || subject.x + subject.width > 1 - marginX + 0.01
            || subject.y < marginY - 0.01 || subject.y + subject.height > 1 - marginY + 0.01
    }

    static func verdict(_ facts: PrintFacts, size: PrintSize) -> PrintVerdict {
        let ppi = ppi(facts, size: size)
        let keep = fit(width: facts.pixelWidth, height: facts.pixelHeight, size: size)
        let crop = 1 - min(keep.keepWidth, keep.keepHeight)
        let cuts = cutsSubject(facts, size: size)
        var softReason: String?
        if case .soft(let reason) = facts.sharpness { softReason = reason }
        let suitable = ppi >= goodPPI && softReason == nil
        var parts: [String] = []
        if let softReason { parts.append(softReason) }
        if ppi < minimumPPI { parts.append("Not many pixels for this size.") }
        else if ppi < goodPPI && softReason == nil { parts.append("Slightly few pixels for this size.") }
        if facts.sharpness == .notMeasured { parts.append("Sharpness not measured yet.") }
        if let largest = largestFine(facts, metric: size.metric), largest != size {
            parts.append("Probably fine up to \(largest.label).")
        }
        parts.append(facts.source.phrase)
        if cuts {
            parts.append("This paper shape cuts into the subject.")
        } else if crop > 0.15 {
            parts.append("Loses a lot at the sides.")
        } else if crop > 0.03 {
            parts.append("Loses a little at the sides.")
        }
        return PrintVerdict(suitable: suitable,
                            title: suitable ? "Estimated suitable for \(size.label)" : "May look soft at \(size.label)",
                            detail: parts.joined(separator: " "), crop: crop, cutsSubject: cuts)
    }
}
