import Foundation

// Exposure brackets (AE / HDR bracketing) as their own group. The dark and bright frames of a bracket are
// dark and bright on purpose, so the set is not ranked as a burst: it is handled like a focus stack, with
// the same choice per set (keep all frames, or keep one).
//
// Detection uses `BracketDetector` on documented EXIF values (ExposureBiasValue in P/A/S modes; shutter,
// aperture and ISO in manual mode) and then asks for more than an even step, so an ordinary burst in which
// the photographer turned the compensation dial is not mistaken for a bracket:
// - an odd number of frames, 3 to 9 (cameras bracket 3, 5, 7 or 9 frames around the base exposure);
// - tight timing: at most `maxGap` seconds between frames (plus the previous frame's exposure time);
// - the same focal length on every frame that records one;
// - nothing else from the same camera right before or right after the set (within the same gap), unless
//   that frame belongs to another bracket (continuous bracketing). A dial turned during a burst leaves
//   frames before or after the "steps", a bracket does not.

/// What bracket grouping needs from one shot.
struct ExposureBracketFrame: Sendable {
    let id: CullContentID
    let cameraKey: String
    /// Capture time in seconds (any epoch), nil when unknown.
    let time: Double?
    let shot: CullShotInfo?

    init(id: CullContentID, cameraKey: String, time: Double?, shot: CullShotInfo?) {
        self.id = id
        self.cameraKey = cameraKey
        self.time = time
        self.shot = shot
    }

    init(item: CullItem) {
        self.init(id: item.id, cameraKey: item.cameraKey, time: item.captureDate?.timeIntervalSince1970, shot: item.shot)
    }
}

/// One detected exposure bracket.
struct ExposureBracketSet: Equatable, Sendable {
    /// In capture order.
    var frameIDs: [CullContentID]
    /// EV between neighbouring exposures.
    var evStep: Double?
}

enum ExposureBracketGrouper {
    /// Largest pause between two frames of one bracket (s), added to the earlier frame's exposure time.
    static let maxGap = 1.0
    static let minFrames = 3
    static let maxFrames = 9

    /// The exposure brackets among `frames` (any order, any cameras).
    static func sets(_ frames: [ExposureBracketFrame]) -> [ExposureBracketSet] {
        let timed = frames.filter { $0.time != nil }
        guard timed.count >= minFrames else { return [] }
        var byKey: [String: ExposureBracketFrame] = [:]
        for frame in timed where byKey[frame.id.rawValue] == nil { byKey[frame.id.rawValue] = frame }
        // Sets the camera recorded (OM focus bracketing) win over guessed brackets (`OMCameraStack`).
        let bracketFrames = OMCameraStack.marking(byKey.values.compactMap(bracketFrame),
                                                  records: byKey.compactMapValues { $0.shot?.omCapture })
        var options = BracketDetectionOptions()
        options.maxGap = maxGap
        options.minExposureFrames = minFrames
        options.minFocusFrames = Int.max
        let candidates = BracketDetector.detect(bracketFrames, options: options)
            .filter { $0.kind == .exposureBracket }
            .map { ExposureBracketSet(frameIDs: $0.frameIDs.map(CullContentID.init(rawValue:)), evStep: $0.evStep) }
            .filter { shapeIsBracket($0, frames: byKey) }

        // Neighbours, per camera in capture order (every timed frame counts, with or without exposure data).
        let byCamera = Dictionary(grouping: byKey.values, by: \.cameraKey).mapValues { frames in
            frames.sorted { ($0.time ?? 0, $0.id) < ($1.time ?? 0, $1.id) }
        }
        // Isolation, until nothing changes: a set dropped here can leave a neighbouring set unsupported.
        var accepted = candidates
        while true {
            let members = Set(accepted.flatMap(\.frameIDs))
            let kept = accepted.filter { isolated($0, members: members, frames: byKey, byCamera: byCamera) }
            if kept.count == accepted.count { break }
            accepted = kept
        }
        return accepted
    }

    static func bracketFrame(_ frame: ExposureBracketFrame) -> BracketFrame? {
        guard let time = frame.time, let shot = frame.shot,
              shot.exposureBias != nil || shot.exposureProgram == 1 else { return nil }
        return BracketFrame(id: frame.id.rawValue, captureDate: Date(timeIntervalSince1970: time), cameraKey: frame.cameraKey,
                            exposureBias: shot.exposureBias, exposureTime: shot.exposureTime, fNumber: shot.fNumber,
                            iso: shot.iso, exposureProgram: shot.exposureProgram)
    }

    /// Odd count within the camera range, tight timing, one focal length.
    static func shapeIsBracket(_ set: ExposureBracketSet, frames: [String: ExposureBracketFrame]) -> Bool {
        let count = set.frameIDs.count
        guard count >= minFrames, count <= maxFrames, count % 2 == 1 else { return false }
        let members = set.frameIDs.compactMap { frames[$0.rawValue] }
        guard members.count == count else { return false }
        for (previous, next) in zip(members, members.dropFirst()) {
            guard let a = previous.time, let b = next.time, b - a >= 0,
                  b - a <= maxGap + (previous.shot?.exposureTime ?? 0) else { return false }
        }
        let focal = members.compactMap { $0.shot?.focalLength }
        if let first = focal.first, focal.contains(where: { abs($0 - first) > 0.01 * max(first, 1) }) { return false }
        return true
    }

    /// No frame of the same camera right before or after the set, unless it is in another bracket.
    static func isolated(_ set: ExposureBracketSet, members: Set<CullContentID>,
                         frames: [String: ExposureBracketFrame], byCamera: [String: [ExposureBracketFrame]]) -> Bool {
        guard let first = set.frameIDs.first.flatMap({ frames[$0.rawValue] }),
              let last = set.frameIDs.last.flatMap({ frames[$0.rawValue] }),
              let ordered = byCamera[first.cameraKey],
              let start = ordered.firstIndex(where: { $0.id == first.id }),
              let end = ordered.firstIndex(where: { $0.id == last.id }) else { return false }
        let own = Set(set.frameIDs)
        if start > 0 {
            let before = ordered[start - 1]
            if !own.contains(before.id), !members.contains(before.id), let a = before.time, let b = first.time,
               b - a <= maxGap + (before.shot?.exposureTime ?? 0) { return false }
        }
        if end + 1 < ordered.count {
            let after = ordered[end + 1]
            if !own.contains(after.id), !members.contains(after.id), let a = last.time, let b = after.time,
               b - a <= maxGap + (last.shot?.exposureTime ?? 0) { return false }
        }
        return true
    }

    /// Gives every bracket its own group: its frames leave the bursts they were grouped into (the rest of
    /// such a burst stays together before and after it). Bursts without bracket frames are unchanged.
    /// Returns the new list and the ids (first frames) of the bracket groups.
    static func carve(_ bursts: [Burst], sets: [ExposureBracketSet],
                      startTimes: [CullContentID: Double]) -> (bursts: [Burst], bracketIDs: [CullContentID: ExposureBracketSet]) {
        let present = Set(bursts.flatMap(\.frameIDs))
        let usable = sets.filter { !$0.frameIDs.isEmpty && $0.frameIDs.allSatisfy(present.contains) }
        guard !usable.isEmpty else { return (bursts, [:]) }
        var setOf: [CullContentID: Int] = [:]
        for (index, set) in usable.enumerated() {
            for id in set.frameIDs where setOf[id] == nil { setOf[id] = index }
        }
        var emitted = Set<Int>()
        var result: [Burst] = []
        var bracketIDs: [CullContentID: ExposureBracketSet] = [:]
        for burst in bursts {
            guard burst.frameIDs.contains(where: { setOf[$0] != nil }) else {
                result.append(burst)
                continue
            }
            var run: [CullContentID] = []
            func flushRun() {
                guard let head = run.first else { return }
                let start = head == burst.frameIDs.first ? burst.startTime : (startTimes[head] ?? burst.startTime)
                result.append(Burst(frameIDs: run, startTime: start, cameraKey: burst.cameraKey, kind: burst.kind))
                run = []
            }
            for id in burst.frameIDs {
                guard let index = setOf[id] else {
                    run.append(id)
                    continue
                }
                flushRun()
                if emitted.insert(index).inserted {
                    let set = usable[index]
                    let ids = set.frameIDs.filter { setOf[$0] == index }
                    guard let head = ids.first else { continue }
                    result.append(Burst(frameIDs: ids, startTime: startTimes[head] ?? burst.startTime,
                                        cameraKey: burst.cameraKey, kind: .burst))
                    bracketIDs[head] = ExposureBracketSet(frameIDs: ids, evStep: set.evStep)
                }
            }
            flushRun()
        }
        return (result, bracketIDs)
    }

    /// The bracket as the stack machinery handles it: every frame a source, no stacked result.
    static func stackSet(_ set: ExposureBracketSet) -> FocusStackSet {
        FocusStackSet(sources: set.frameIDs, result: nil, resultCertain: false, evidence: .metadata,
                      kind: .exposureBracket, evStep: set.evStep)
    }
}

/// What a set of frames taken on purpose is.
enum CaptureGroupKind: String, Codable, Hashable, Sendable {
    case focusStack
    case exposureBracket
}

extension FocusStackOption {
    /// The choice used when the set has none of its own: brackets are kept whole (they are made to be merged
    /// later, and the camera makes no merged result to keep instead); focus stacks follow the setting.
    static func automatic(for set: FocusStackSet?, preference: FocusStackOption) -> FocusStackOption {
        set?.isExposureBracket == true ? .keepAll : preference
    }

    /// The menu wording for this kind of set.
    func label(for set: FocusStackSet?) -> String {
        guard set?.isExposureBracket == true else { return self.label }
        switch self {
        case .keepAll: return "Keep all frames"
        case .resultAndBest: return "Keep best exposure only"
        }
    }
}

/// Wording for focus stacks and exposure brackets (group label, title, explanation).
enum CaptureGroupWording {
    /// "1 EV", "0.3 EV", "0.7 EV".
    static func ev(_ step: Double) -> String {
        let rounded = (step * 10).rounded() / 10
        if rounded == rounded.rounded() { return "\(Int(rounded)) EV" }
        return String(format: "%.1f EV", rounded)
    }

    /// Bar title when the time is unknown: "Focus stack", "Exposure bracket", else nil (a burst).
    static func title(_ set: FocusStackSet?) -> String? {
        guard let set else { return nil }
        return set.isExposureBracket ? "Exposure bracket" : "Focus stack"
    }

    /// "Exposure bracket · 5 frames"; a focus stack says how it was found ("…, from the camera").
    static func groupLabel(_ set: FocusStackSet) -> String {
        set.isExposureBracket ? "Exposure bracket · \(set.count) frames" : set.groupLabel
    }

    /// The burst list row: "Exposure bracket · 5", "Looks like a focus stack · 6".
    static func listLabel(_ set: FocusStackSet) -> String {
        if set.isExposureBracket { return "Exposure bracket · \(set.count)" }
        return set.listLabel
    }

    /// The bar over a set: "Exposure bracket (5 frames, 1 EV steps)", "Looks like a focus stack (6 frames)".
    static func barLabel(_ set: FocusStackSet) -> String {
        if set.isExposureBracket {
            if let step = set.evStep { return "Exposure bracket (\(set.count) frames, \(ev(step)) steps)" }
            return "Exposure bracket (\(set.count) frames)"
        }
        switch set.evidence {
        case .camera: return "Focus stack (\(set.count) frames, from the camera)"
        case .heuristic: return "Looks like a focus stack (\(set.count) frames)"
        case .metadata, .manual: return "Focus stack (\(set.count) frames)"
        }
    }

    /// The explanation for a frame of an exposure bracket; nil for a focus stack (its own wording applies).
    static func bracketExplanation(_ why: CullStackWhy) -> String? {
        guard why.isExposureBracket else { return nil }
        let detail = why.evStep.map { "exposures \(ev($0)) apart" } ?? "different exposures"
        let set = "an exposure bracket of \(why.count) frames (\(detail), from the metadata)"
        let first = why.isBestSource ? "Best frame of " + set + "." : "Frame of " + set + "."
        let second: String
        switch why.option {
        case .keepAll: second = "All its frames are kept, so they can be merged later."
        case .resultAndBest: second = "Only the best frame is kept."
        }
        return first + " " + second
    }
}
