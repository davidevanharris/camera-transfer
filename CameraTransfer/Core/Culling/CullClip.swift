import Foundation
import CoreGraphics

/// "Make a Clip": a burst (or the kept frames of it) as a short video or animated image, added to
/// Photos as a new item. The originals are only read.
struct CullClipOptions: Equatable, Sendable {
    enum Format: String, CaseIterable, Identifiable, Sendable {
        case video
        case animatedImage
        var id: String { rawValue }
        var label: String { self == .video ? "Video" : "Animated Image (GIF)" }
        var fileExtension: String { self == .video ? "mp4" : "gif" }
    }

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
            case .slow: return 4
            case .normal: return 8
            case .fast: return 15
            }
        }
    }

    enum Loop: String, CaseIterable, Identifiable, Sendable {
        case once
        case threeTimes
        case backAndForth
        var id: String { rawValue }
        var label: String {
            switch self {
            case .once: return "Play Once"
            case .threeTimes: return "Play 3 Times"
            case .backAndForth: return "Back and Forth"
            }
        }
    }

    var format: Format = .video
    var speed: Speed = .normal
    var loop: Loop = .backAndForth
    var keptOnly = false
}

enum CullClipPlan {
    /// At most this many photos go into a clip (the first ones of the burst).
    static let maximumPhotos = 60
    static let videoLongEdge = 1920
    static let animatedImageLongEdge = 720

    /// The photos to use: the burst in order, or only its kept frames (all frames when none is kept).
    static func photos(_ frames: [CullContentID], decisions: [CullContentID: CullDecision], keptOnly: Bool) -> [CullContentID] {
        var chosen = frames
        if keptOnly {
            let kept = frames.filter { decisions[$0] == .keep }
            if kept.count >= 2 { chosen = kept }
        }
        return Array(chosen.prefix(maximumPhotos))
    }

    /// The frame sequence written to the file. A video repeats the frames itself; an animated image
    /// plays them once per loop and says how often to loop (`animatedImageLoopCount`).
    static func sequence(_ photos: [CullContentID], options: CullClipOptions) -> [CullContentID] {
        guard photos.count > 1 else { return photos }
        let bounce = photos + photos.reversed().dropFirst().dropLast()
        switch (options.format, options.loop) {
        case (_, .once): return photos
        case (.video, .threeTimes): return photos + photos + photos
        case (.animatedImage, .threeTimes): return photos
        case (.video, .backAndForth): return Array(bounce) + [photos[0]]
        case (.animatedImage, .backAndForth): return Array(bounce)
        }
    }

    /// GIF loop count: 0 = forever (back and forth), else the number of plays.
    static func animatedImageLoopCount(_ loop: CullClipOptions.Loop) -> Int {
        switch loop {
        case .once: return 1
        case .threeTimes: return 3
        case .backAndForth: return 0
        }
    }

    /// Output size: the source aspect, long edge at most `longEdge` (never enlarged), even numbers
    /// (video encoders need them).
    static func outputSize(source: CGSize, longEdge: Int) -> CGSize {
        guard source.width > 0, source.height > 0 else { return CGSize(width: 2, height: 2) }
        let scale = min(1, CGFloat(longEdge) / max(source.width, source.height))
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * scale / 2).rounded(.down) * 2) }
        return CGSize(width: even(source.width), height: even(source.height))
    }

    /// Seconds the clip plays (one pass).
    static func duration(frames: Int, speed: CullClipOptions.Speed) -> Double {
        Double(frames) / Double(speed.fps)
    }

    /// "Clip 2026-12-15 08.26.40.mp4" (never the photo's own name, so nothing mistakes it for the photo).
    static func fileName(date: Date?, format: CullClipOptions.Format) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = date.map { formatter.string(from: $0) } ?? "burst"
        return "Clip \(stamp).\(format.fileExtension)"
    }
}
