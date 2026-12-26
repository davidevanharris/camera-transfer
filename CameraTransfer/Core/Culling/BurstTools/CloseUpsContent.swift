import Foundation

/// What the open Close-ups row shows. Pure.
enum CloseUpsContent: Equatable {
    /// One crop per frame.
    case crops
    /// No frame of the burst has a subject to cut a close-up of: a plain line instead of empty squares.
    case noSubject
    /// The burst is still being analysed and no frame has a subject yet.
    case waiting

    /// `subjects`: per frame, whether its analysis found a subject (nil: not analysed yet).
    static func decide(subjects: [Bool?]) -> CloseUpsContent {
        if subjects.contains(true) { return .crops }
        if subjects.contains(where: { $0 == nil }) { return .waiting }
        return .noSubject
    }

    var line: String? {
        switch self {
        case .crops: return nil
        case .noSubject: return "No subject found in this burst, so there are no close-ups."
        case .waiting: return "Close-ups appear once a subject is found. This burst is still being analyzed."
        }
    }
}
