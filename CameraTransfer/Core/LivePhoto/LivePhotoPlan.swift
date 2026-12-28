import Foundation
import CoreGraphics
import ImageIO

/// The rules and wording of "Make Live Photo" (a burst as one Live Photo: the key photo at full quality,
/// the other frames as its short video) and "Change Key Photo". Pure: no Photos, no files.
enum LivePhotoPlan {
    /// Video frames are scaled to fit this long edge (the size of the video in an iPhone Live Photo,
    /// 1920 × 1440). The key photo keeps its full size.
    static let videoLongEdge = 1920
    /// A burst plays at the rate it was shot, between these, and never for longer than `maximumSeconds`.
    static let minimumFPS = 2
    static let maximumFPS = 30
    static let defaultFPS = 10
    static let maximumSeconds = 5.0
    static let minimumFrames = 2
    /// More frames than this would make a long video for a Live Photo; the sheet says so.
    static let maximumFrames = 150

    /// Average video bits per pixel per frame (HEVC). Sets the encoder's bit rate, so the estimate below
    /// stays close to the real size.
    static let videoBitsPerPixel = 0.4
    /// Bytes per pixel of the key photo as HEIC at the writer's quality (about 3 MB for 12 MP).
    static let stillBytesPerPixel = 0.25
    /// Container and metadata overhead of the pair.
    static let overheadBytes: Int64 = 60_000

    // MARK: Frame rate

    /// The rate the burst was shot at (from the median gap between capture times), within 2–30 fps,
    /// raised when needed so the video lasts at most `maximumSeconds`. `defaultFPS` without usable times.
    static func frameRate(captureDates: [Date?]) -> Int {
        let dates = captureDates.compactMap { $0 }
        var fps = defaultFPS
        if dates.count >= 2 {
            let gaps = zip(dates.dropFirst(), dates).map { $0.timeIntervalSince($1) }.filter { $0 > 0.001 }.sorted()
            if !gaps.isEmpty {
                let median = gaps[gaps.count / 2]
                fps = Int((1 / median).rounded())
            }
        }
        fps = min(max(fps, minimumFPS), maximumFPS)
        let count = captureDates.count
        if count > 0, Double(count) / Double(fps) > maximumSeconds {
            fps = min(maximumFPS, Int((Double(count) / maximumSeconds).rounded(.up)))
        }
        return fps
    }

    /// Seconds from the start of the video to the key frame.
    static func keyFrameSeconds(index: Int, fps: Int) -> Double {
        Double(index) / Double(max(1, fps))
    }

    /// The video size for a key frame of this (upright) size: fitted to `videoLongEdge`, even numbers.
    static func videoSize(upright size: CGSize) -> CGSize {
        BurstVideoPlan.outputSize(source: size, longEdge: videoLongEdge)
    }

    static func videoBitRate(size: CGSize, fps: Int) -> Int {
        Int(size.width * size.height * videoBitsPerPixel * Double(fps))
    }

    // MARK: Estimate

    struct Estimate: Equatable {
        /// The burst's files now.
        var before: Int64
        /// The Live Photo (HEIC + video), estimated.
        var after: Int64
        var saved: Int64 { max(0, before - after) }
    }

    /// `sourceBytes`: every file of every frame. `stillPixels`: the key photo's pixels.
    static func estimate(sourceBytes: [Int64], frameCount: Int, stillPixels: Int, videoSize: CGSize) -> Estimate {
        let before = sourceBytes.reduce(0) { $0 + max(0, $1) }
        let videoBytes = Double(frameCount) * videoSize.width * videoSize.height * videoBitsPerPixel / 8
        let stillBytes = Double(max(0, stillPixels)) * stillBytesPerPixel
        return Estimate(before: before, after: Int64(videoBytes + stillBytes) + overheadBytes)
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    // MARK: Wording

    /// "38 photos · 412 MB → about 9 MB"
    static func summary(frameCount: Int, estimate: Estimate) -> String {
        "\(photos(frameCount)) \u{00B7} \(bytes(estimate.before)) \u{2192} about \(bytes(estimate.after))"
    }

    /// "The key photo keeps full quality. The other 37 frames become a short video at lower quality."
    static func tradeOff(frameCount: Int) -> String {
        let others = max(0, frameCount - 1)
        let frames = others == 1 ? "frame becomes" : "\(others) frames become"
        return "The key photo keeps full quality. The other \(frames) a short video at lower quality."
    }

    static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count) photos" }

    static let confirmTitle = "Use This Photo"
    static let chooseAnotherTitle = "Choose Another"
    static let makeTitle = "Make Live Photo"

    /// Under the Make button while the key photo is not confirmed.
    static let confirmFirst = "Confirm the key photo first."

    // MARK: Key photo confirmation

    /// The key photo of one burst. A suggested or picked frame is only a proposal: the Live Photo can be
    /// made only after "Use This Photo" in this sheet, for the frame shown at that moment. Choosing
    /// another frame takes the confirmation back.
    struct KeyChoice: Equatable {
        let suggested: Int
        private(set) var selected: Int
        private(set) var confirmed: Int?

        init(suggested: Int) {
            self.suggested = suggested
            selected = suggested
            confirmed = nil
        }

        mutating func select(_ index: Int) {
            guard index != selected else { return }
            selected = index
            confirmed = nil
        }

        mutating func confirm() { confirmed = selected }

        var isConfirmed: Bool { confirmed == selected }
        /// The frame to make the Live Photo with, only once confirmed.
        var keyIndex: Int? { isConfirmed ? selected : nil }
    }

    static func canMake(choice: KeyChoice, frameCount: Int, busy: Bool) -> Bool {
        // The confirmed frame must still be in the burst (it can lose frames while the sheet is open).
        guard !busy, let key = choice.keyIndex, key >= 0, key < frameCount else { return false }
        return frameCount >= minimumFrames && frameCount <= maximumFrames
    }

    // MARK: Originals (a separate step, after the Live Photo is saved and checked)

    enum OriginalsChoice: Equatable, CaseIterable {
        case keepAll
        case rejectOthers
    }

    static let defaultOriginalsChoice = OriginalsChoice.keepAll

    /// "Keep the 38 originals"
    static func keepTitle(frameCount: Int) -> String {
        frameCount == 1 ? "Keep the original" : "Keep the \(frameCount) originals"
    }

    /// "Reject the other 37 frames"
    static func rejectTitle(frameCount: Int) -> String {
        let others = max(0, frameCount - 1)
        return others == 1 ? "Reject the other frame" : "Reject the other \(others) frames"
    }

    /// `verified`: Photos was read back and holds the Live Photo. Without that (add-only access) the
    /// frames are never offered for rejecting: they may be the only copy.
    static func originalsMessage(frameCount: Int, verified: Bool = true) -> String {
        guard verified else {
            return "Added to Photos, but this app can\u{2019}t check it is there without access to read Photos, so your \(photos(frameCount)) are kept as they are."
        }
        return "The Live Photo is in Photos. Your \(photos(frameCount)) are not changed. Rejecting marks them in Cull like any reject: nothing is deleted until you finish and confirm."
    }

    /// Whether "Reject the other frames" is offered: only once the Live Photo was confirmed in Photos.
    static func offersReject(frameCount: Int, verified: Bool) -> Bool {
        verified && frameCount >= 2
    }

    /// The decisions to record for a choice: none to keep all; a reject for every frame but the key
    /// photo's own original.
    static func rejections<ID: Hashable>(frames: [ID], key: ID, choice: OriginalsChoice) -> [ID: CullDecision] {
        guard choice == .rejectOthers else { return [:] }
        var result: [ID: CullDecision] = [:]
        for frame in frames where frame != key { result[frame] = .reject }
        return result
    }

    /// Latitude and longitude from an ImageIO GPS dictionary (south and west negative); nil without both.
    static func coordinate(gps: [CFString: Any]) -> (latitude: Double, longitude: Double)? {
        guard let lat = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
              let lon = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue else { return nil }
        let south = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S"
        let west = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W"
        return (south ? -lat : lat, west ? -lon : lon)
    }

    // MARK: Change Key Photo

    /// "The new key photo comes from the video: 1440 × 1920 instead of 3024 × 4032."
    static func videoFrameNote(video: CGSize, original: CGSize) -> String {
        "The new key photo comes from the video: \(pixels(video)) instead of \(pixels(original))."
    }

    static func pixels(_ size: CGSize) -> String { "\(Int(size.width)) \u{00D7} \(Int(size.height))" }

    static let changeKeyTitle = "Change Key Photo"
    static let changeKeyMessage = "Photos keeps the original. You can undo this with Revert in the Photos app."

    /// The orientation that undoes `orientation` (to turn an upright image back into the still's stored
    /// orientation). Rotations by 90° swap; the others undo themselves.
    static func inverse(_ orientation: CGImagePropertyOrientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .right: return .left
        case .left: return .right
        default: return orientation
        }
    }
}
