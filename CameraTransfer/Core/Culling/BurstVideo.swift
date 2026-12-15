import Foundation
import CoreGraphics

/// "Burst to Video": the frames of a burst as a new video, added to Photos as a new item. The photos
/// are only read.
struct BurstVideoOptions: Equatable, Sendable {
    enum Speed: String, CaseIterable, Identifiable, Sendable {
        case slow, normal, fast
        var id: String { rawValue }
        var label: String {
            switch self {
            case .slow: return "Slow"
            case .normal: return "Normal"
            case .fast: return "Fast"
            }
        }
        /// Frames per second.
        var fps: Int {
            switch self {
            case .slow: return 5
            case .normal: return 10
            case .fast: return 20
            }
        }
    }

    enum Playback: String, CaseIterable, Identifiable, Sendable {
        case once
        case loop
        case backAndForth
        var id: String { rawValue }
        var label: String {
            switch self {
            case .once: return "Once"
            case .loop: return "Loop"
            case .backAndForth: return "Back and Forth"
            }
        }
    }

    var speed: Speed = .normal
    var playback: Playback = .once
    var keptOnly = false
    /// First and last frame used (indices into the burst); nil = the whole burst.
    var range: ClosedRange<Int>?
}

enum BurstVideoPlan {
    static let minimumPhotos = 3
    /// At most this many photos go into one video.
    static let maximumPhotos = 120
    static let longEdge = 1920
    /// Loop and Back and Forth repeat until the video is at least this long (seconds).
    static let minimumRepeatedLength = 3.0

    /// The burst's frames inside `range`, or only the kept ones among them.
    static func photos(_ frames: [CullContentID], decisions: [CullContentID: CullDecision],
                       keptOnly: Bool, range: ClosedRange<Int>?) -> [CullContentID] {
        guard !frames.isEmpty else { return [] }
        let lower = min(max(0, range?.lowerBound ?? 0), frames.count - 1)
        let upper = min(max(lower, range?.upperBound ?? frames.count - 1), frames.count - 1)
        var chosen = Array(frames[lower...upper])
        if keptOnly { chosen = chosen.filter { decisions[$0] == .keep } }
        return Array(chosen.prefix(maximumPhotos))
    }

    /// The frames written to the video, in order.
    static func sequence(_ photos: [CullContentID], options: BurstVideoOptions) -> [CullContentID] {
        guard photos.count > 1 else { return photos }
        let pass: [CullContentID]
        switch options.playback {
        case .once: return photos
        case .loop: pass = photos
        case .backAndForth: pass = photos + photos.reversed().dropFirst().dropLast()
        }
        let needed = Int((minimumRepeatedLength * Double(options.speed.fps)).rounded(.up))
        var result = pass
        while result.count < needed { result += pass }
        if options.playback == .backAndForth { result.append(photos[0]) }
        return result
    }

    /// Output size: the source aspect, long edge at most `longEdge` (never enlarged), even numbers
    /// (video encoders need them).
    static func outputSize(source: CGSize, longEdge: Int = BurstVideoPlan.longEdge) -> CGSize {
        guard source.width > 0, source.height > 0 else { return CGSize(width: 2, height: 2) }
        let scale = min(1, CGFloat(longEdge) / max(source.width, source.height))
        // A tiny allowance so 6001 × (1920 / 6001) lands on 1920, not 1918, after floating-point error.
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * scale / 2 + 1e-6).rounded(.down) * 2) }
        return CGSize(width: even(source.width), height: even(source.height))
    }

    /// Seconds the video plays.
    static func duration(frames: Int, speed: BurstVideoOptions.Speed) -> Double {
        Double(frames) / Double(speed.fps)
    }

    /// "Burst 2026-12-15 08.26.40.mp4" (never a photo's own name).
    static func fileName(date: Date?) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = date.map { formatter.string(from: $0) } ?? "video"
        return "Burst \(stamp).mp4"
    }
}
