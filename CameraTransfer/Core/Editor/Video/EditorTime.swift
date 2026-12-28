import Foundation
import CoreMedia

// Video editor: time values. Every time in a project is an integer number of ticks at 240 000 per second.
// That timescale holds every common frame duration exactly (24, 25, 30, 50, 60, 120 fps and the NTSC
// rates 23.976, 29.97 and 59.94), so frame stepping, trimming and splitting never drift, and project
// files compare exactly after a round trip.

struct EditorTime: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    static let timescale: Int64 = 240_000

    var ticks: Int64

    init(ticks: Int64) { self.ticks = ticks }

    /// Longest time a value from seconds may stand for (about 31 years); far beyond any media, and well below Int64's
    /// range in ticks (2.4 × 10^14 of 9.2 × 10^18), so adding a few such times cannot overflow.
    static let maxSeconds = 1e9

    init(seconds: Double) {
        guard seconds.isFinite else { self.ticks = 0; return }
        // Clamped first: `Int64(_:)` of a value past Int64's range (a damaged file's duration, a huge factor)
        // stops the app.
        let clamped = Swift.min(Self.maxSeconds, Swift.max(-Self.maxSeconds, seconds))
        self.ticks = Int64((clamped * Double(Self.timescale)).rounded())
    }

    /// Converts a CMTime (rounded to the nearest tick). Invalid or indefinite times become zero.
    init(_ time: CMTime) {
        guard time.isValid, time.isNumeric, time.timescale > 0 else { self.ticks = 0; return }
        if Int64(time.timescale) == Self.timescale {
            self.ticks = time.value
        } else {
            let converted = CMTimeConvertScale(time, timescale: CMTimeScale(Self.timescale), method: .roundHalfAwayFromZero)
            self.ticks = converted.value
        }
    }

    static let zero = EditorTime(ticks: 0)

    var seconds: Double { Double(ticks) / Double(Self.timescale) }
    var cmTime: CMTime { CMTime(value: ticks, timescale: CMTimeScale(Self.timescale)) }

    static func < (lhs: EditorTime, rhs: EditorTime) -> Bool { lhs.ticks < rhs.ticks }
    // Ticks decoded from a project file can be anything; plain `+` / `-` on Int64 stops the app on overflow,
    // so sums and differences are held at Int64's ends instead.
    static func + (lhs: EditorTime, rhs: EditorTime) -> EditorTime { EditorTime(ticks: saturatingAdd(lhs.ticks, rhs.ticks)) }
    static func - (lhs: EditorTime, rhs: EditorTime) -> EditorTime { EditorTime(ticks: saturatingSubtract(lhs.ticks, rhs.ticks)) }
    static func += (lhs: inout EditorTime, rhs: EditorTime) { lhs = lhs + rhs }
    static func -= (lhs: inout EditorTime, rhs: EditorTime) { lhs = lhs - rhs }
    static prefix func - (value: EditorTime) -> EditorTime { EditorTime(ticks: saturatingSubtract(0, value.ticks)) }

    static func saturatingAdd(_ a: Int64, _ b: Int64) -> Int64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? (b > 0 ? .max : .min) : sum
    }

    static func saturatingSubtract(_ a: Int64, _ b: Int64) -> Int64 {
        let (difference, overflow) = a.subtractingReportingOverflow(b)
        return overflow ? (b < 0 ? .max : .min) : difference
    }

    /// Scales by a factor (speed changes), rounded to the nearest tick.
    func scaled(by factor: Double) -> EditorTime {
        let limit = Self.maxSeconds * Double(Self.timescale)
        let value = (Double(ticks) * factor).rounded()
        // A product past Double's range is infinite, not "no value": it clamps like any other huge time.
        // Only NaN (a NaN factor, or zero times infinity) has no meaning and becomes zero.
        guard !value.isNaN else { return .zero }
        return EditorTime(ticks: Int64(Swift.min(limit, Swift.max(-limit, value))))
    }

    func clamped(_ low: EditorTime, _ high: EditorTime) -> EditorTime {
        Swift.min(Swift.max(self, low), Swift.max(low, high))
    }

    var description: String { String(format: "%.4fs", seconds) }

    // A single number in JSON.
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.ticks = try container.decode(Int64.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(ticks)
    }
}

/// A half-open range [start, start + duration).
struct EditorTimeRange: Hashable, Sendable, Codable, CustomStringConvertible {
    var start: EditorTime
    var duration: EditorTime

    init(start: EditorTime, duration: EditorTime) {
        self.start = start
        self.duration = Swift.max(.zero, duration)
    }

    init(start: EditorTime, end: EditorTime) {
        self.init(start: start, duration: end - start)
    }

    static let zero = EditorTimeRange(start: .zero, duration: .zero)

    var end: EditorTime { start + duration }
    var isEmpty: Bool { duration.ticks <= 0 }
    var cmTimeRange: CMTimeRange { CMTimeRange(start: start.cmTime, duration: duration.cmTime) }

    /// Half-open containment: the end belongs to the next range.
    func contains(_ time: EditorTime) -> Bool { time >= start && time < end }

    func intersection(_ other: EditorTimeRange) -> EditorTimeRange? {
        let low = Swift.max(start, other.start)
        let high = Swift.min(end, other.end)
        return high > low ? EditorTimeRange(start: low, end: high) : nil
    }

    func overlaps(_ other: EditorTimeRange) -> Bool { intersection(other) != nil }

    func offset(by delta: EditorTime) -> EditorTimeRange { EditorTimeRange(start: start + delta, duration: duration) }

    var description: String { "[\(start) +\(duration)]" }
}

/// A frame rate as a fraction (30000/1001 for 29.97).
struct EditorFrameRate: Hashable, Sendable, Codable, CustomStringConvertible {
    var numerator: Int64
    var denominator: Int64

    /// The largest numerator or denominator kept (120000/1001 is the largest real rate's).
    static let maxTerm: Int64 = 1_000_000

    init(_ numerator: Int64, _ denominator: Int64 = 1) {
        self.numerator = Swift.min(Self.maxTerm, Swift.max(1, numerator))
        self.denominator = Swift.min(Self.maxTerm, Swift.max(1, denominator))
    }

    private enum CodingKeys: String, CodingKey { case numerator, denominator }

    /// Read through `init(_:_:)`: a damaged project file with a 0 (division by zero) or a huge value
    /// (`CMTimeScale` overflow) gets a usable rate instead of stopping the app.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try container.decode(Int64.self, forKey: .numerator), try container.decode(Int64.self, forKey: .denominator))
    }

    static let fps24 = EditorFrameRate(24)
    static let fps23_976 = EditorFrameRate(24_000, 1_001)
    static let fps25 = EditorFrameRate(25)
    static let fps29_97 = EditorFrameRate(30_000, 1_001)
    static let fps30 = EditorFrameRate(30)
    static let fps50 = EditorFrameRate(50)
    static let fps59_94 = EditorFrameRate(60_000, 1_001)
    static let fps60 = EditorFrameRate(60)

    static let choices: [EditorFrameRate] = [.fps23_976, .fps24, .fps25, .fps29_97, .fps30, .fps50, .fps59_94, .fps60]

    var framesPerSecond: Double { Double(numerator) / Double(denominator) }

    /// One frame in ticks (exact for every rate in `choices`).
    var frameDuration: EditorTime {
        EditorTime(ticks: (EditorTime.timescale * denominator + numerator / 2) / numerator)
    }

    var cmFrameDuration: CMTime { CMTime(value: CMTimeValue(denominator), timescale: CMTimeScale(numerator)) }

    /// The nearest standard rate to a measured one (a phone's 29.98 is 29.97).
    static func nearest(to fps: Double) -> EditorFrameRate {
        guard fps.isFinite, fps > 0 else { return .fps30 }
        let all = choices + [EditorFrameRate(120), EditorFrameRate(100), EditorFrameRate(120_000, 1_001)]
        return all.min { abs($0.framesPerSecond - fps) < abs($1.framesPerSecond - fps) } ?? .fps30
    }

    var label: String {
        if denominator == 1 { return "\(numerator) fps" }
        return String(format: "%.2f fps", framesPerSecond)
    }

    var description: String { label }
}

extension EditorTime {
    /// The start of the frame this time falls in.
    func flooredToFrame(_ rate: EditorFrameRate) -> EditorTime {
        let frame = rate.frameDuration.ticks
        guard frame > 0 else { return self }
        let index = ticks >= 0 ? ticks / frame : (ticks - frame + 1) / frame
        return EditorTime(ticks: index * frame)
    }

    /// The nearest frame boundary.
    func roundedToFrame(_ rate: EditorFrameRate) -> EditorTime {
        let frame = rate.frameDuration.ticks
        guard frame > 0 else { return self }
        let index = Int64((Double(ticks) / Double(frame)).rounded())
        return EditorTime(ticks: index * frame)
    }

    func frameIndex(_ rate: EditorFrameRate) -> Int64 {
        let frame = rate.frameDuration.ticks
        return frame > 0 ? ticks / frame : 0
    }

    static func frames(_ count: Int64, at rate: EditorFrameRate) -> EditorTime {
        EditorTime(ticks: rate.frameDuration.ticks * count)
    }
}

/// Words for times: "1:05", "1:05.12" (with frames), "1 minute 5 seconds" (VoiceOver).
enum EditorTimeText {
    static func clock(_ time: EditorTime) -> String {
        let total = Swift.max(0, Int(time.seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// Minutes:seconds plus frames, the frames named so a 4-second clip never reads like 4 minutes
    /// ("0:12 +07f"; "0:12:07" looked like hours:minutes:seconds).
    static func timecode(_ time: EditorTime, rate: EditorFrameRate) -> String {
        let clamped = Swift.max(EditorTime.zero, time)
        let wholeSeconds = Int64(clamped.seconds.rounded(.down))
        let remainder = clamped - EditorTime(ticks: wholeSeconds * EditorTime.timescale)
        let frame = remainder.frameIndex(rate)
        let minutes = wholeSeconds / 60
        let seconds = wholeSeconds % 60
        return String(format: "%d:%02d +%02df", minutes, seconds, frame)
    }

    /// "4.5 s", "1:20"
    static func duration(_ time: EditorTime) -> String {
        let seconds = time.seconds
        if seconds < 60 {
            return seconds < 10 ? String(format: "%.1f s", seconds) : String(format: "%.0f s", seconds.rounded())
        }
        return clock(time)
    }

    static func spoken(_ time: EditorTime) -> String {
        let total = Swift.max(0, time.seconds)
        let minutes = Int(total / 60)
        let seconds = total - Double(minutes * 60)
        let secondsText = seconds == seconds.rounded() ? String(Int(seconds)) : String(format: "%.1f", seconds)
        let secondWord = secondsText == "1" ? "second" : "seconds"
        if minutes == 0 { return "\(secondsText) \(secondWord)" }
        return "\(minutes) minute\(minutes == 1 ? "" : "s") \(secondsText) \(secondWord)"
    }
}
