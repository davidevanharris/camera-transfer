import Foundation

// The tip types and plain-language number formatting shared by the rules, the engine and the screens.

/// The topics of the Skills overview.
enum LearnTopic: String, CaseIterable, Codable, Sendable, Identifiable {
    case exposure, focus, motion, light, composition, features

    var id: String { rawValue }

    var title: String {
        switch self {
        case .exposure: return "Exposure"
        case .focus: return "Focus"
        case .motion: return "Motion"
        case .light: return "Light"
        case .composition: return "Composition"
        case .features: return "Camera features"
        }
    }

    var symbol: String {
        switch self {
        case .exposure: return "plusminus.circle"
        case .focus: return "scope"
        case .motion: return "bird"
        case .light: return "sun.max"
        case .composition: return "rectangle.split.3x3"
        case .features: return "camera.badge.ellipsis"
        }
    }
}

enum LearnTipKind: String, Codable, Sendable {
    /// Something in the photos that a change of settings or technique would likely improve.
    case problem
    /// A camera feature or technique that may help, judged from what the photos show.
    case feature
    /// What is going well.
    case goingWell
}

/// One bar of evidence: a label, a share (0...1) and the numbers behind it.
struct LearnEvidence: Hashable, Sendable {
    var label: String
    var share: Double
    var detail: String
}

/// A small histogram for a tip's evidence.
struct LearnChart: Hashable, Sendable {
    var title: String
    var labels: [String]
    var values: [Int]
    /// Bins the tip is about (drawn in the accent colour).
    var highlighted: Set<Int> = []
}

/// A finished tip for one camera.
struct LearnTip: Identifiable, Hashable, Sendable {
    var ruleID: String
    var camera: LearnCamera
    var topic: LearnTopic
    var kind: LearnTipKind
    /// Short headline ("Faster shutter speeds for birds").
    var title: String
    /// What the photos show, with the numbers.
    var finding: String
    /// "From 1,240 photos taken with the OM System OM-1."
    var basis: String
    var why: String
    var tryThis: String
    /// Words to search for in this camera's manual, when one is added.
    var manualSearch: String?
    var evidence: [LearnEvidence]
    var chart: LearnChart?
    var examples: [LearnPhotoRef]
    var sampleSize: Int
    /// The number the tip is about (a share, 0...1): a dismissed tip returns only when it moves a lot.
    var metric: Double
    /// How far past the rule's threshold (0...1); orders tips of the same kind.
    var strength: Double

    var id: String { "\(ruleID)|\(camera.key)" }

    static func id(rule: String, camera: String) -> String { "\(rule)|\(camera)" }
}

/// Numbers in words people read.
enum LearnText {
    /// 0.004 -> "1/250 s"; 2 -> "2 s"; 0.6 -> "0.6 s".
    static func shutter(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        if seconds >= 1 {
            let rounded = (seconds * 10).rounded() / 10
            return rounded == rounded.rounded() ? "\(Int(rounded)) s" : "\(rounded) s"
        }
        if seconds > 0.3 {
            return "\((seconds * 10).rounded() / 10) s"
        }
        return "1/\(Int((1 / seconds).rounded())) s"
    }

    /// 0.256 -> "26%".
    static func percent(_ share: Double) -> String {
        guard share.isFinite else { return "0%" }
        let value = share * 100
        if value > 0 && value < 1 { return "under 1%" }
        return "\(Int(value.rounded()))%"
    }

    static func count(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    /// "1 photo", "1,240 photos".
    static func photos(_ value: Int) -> String {
        value == 1 ? "1 photo" : "\(count(value)) photos"
    }

    /// "12 of 40".
    static func of(_ part: Int, _ whole: Int) -> String { "\(count(part)) of \(count(whole))" }

    static func fNumber(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "f/\(Int(rounded))" : "f/\(rounded)"
    }

    static func millimetres(_ value: Double) -> String { "\(Int(value.rounded())) mm" }

    static func basis(_ sample: Int, camera: LearnCamera) -> String {
        "From \(photos(sample)) taken with the \(camera.name)."
    }
}
