import Foundation

/// After a swipe (or a Keep / Reject fly-off) the photo already shows the incoming frame, while the review
/// may still pass the old frame's image, or no image yet, for a moment. The photo keeps what it shows
/// until the review catches up, but only while the review is on the frame the swipe left or the one it
/// brought in. As soon as the review moves to any other frame (Reject Burst or Next Burst, a filmstrip tap,
/// a burst picked in the list) the photo shows what it is given: before, it kept the previous burst's
/// picture on screen until the next burst's full-size image was decoded, which on a device with large
/// photos (or one that cannot be read) looked like the burst had not changed.
enum CullStaleImageRule {
    struct State: Equatable {
        /// The frame on screen when the swipe ended.
        var leftFrame: String?
        /// The first other frame the review showed after it (the one the swipe brought in).
        var caughtUpFrame: String?
    }

    enum Outcome: Equatable {
        /// Keep the picture on screen (the review has not caught up yet).
        case keepShown
        /// Show what the review gives, and forget the swipe.
        case showGiven
    }

    /// `frame` is the frame the review shows now (nil when the view is not told: then only the image counts,
    /// as before). `givenIsStale`: the review still passes the old frame's image; `givenMissing`: it passes
    /// none yet.
    static func decide(frame: String?, givenIsStale: Bool, givenMissing: Bool, state: inout State) -> Outcome {
        let waiting = givenIsStale || givenMissing
        guard let frame else { return waiting ? .keepShown : .showGiven }
        if frame != state.leftFrame {
            if let caughtUp = state.caughtUpFrame {
                // Moved on again, to a frame the swipe did not bring in.
                if frame != caughtUp { return .showGiven }
            } else {
                state.caughtUpFrame = frame
            }
        }
        return waiting ? .keepShown : .showGiven
    }
}
