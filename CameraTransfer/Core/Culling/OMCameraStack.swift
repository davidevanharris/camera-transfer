import Foundation

/// Focus brackets and in-camera focus stacks as the camera recorded them (`OMCaptureRecord`): the source frames
/// carry DriveMode "focus bracketing, shot n" and the stacked picture carries StackedImage "focus-stacked
/// (n images)". Sets found this way are certain, so they are labelled "from the camera" and never ranked as a burst.
enum OMCameraStack {
    /// One recorded set: source frames in capture order and the camera's stacked picture, when present.
    struct Run<ID: Hashable>: Equatable {
        var sources: [ID]
        var result: ID?

        var count: Int { sources.count + (result == nil ? 0 : 1) }
        var frameIDs: [ID] { sources + (result.map { [$0] } ?? []) }
    }

    /// The recorded sets among `ordered` (capture order). A run of focus bracket frames goes on while the shot
    /// number goes up by one; anything else ends it. A stacked picture joins the run just before it (or, when none
    /// is open, the run that starts right after it). Sets need at least one source and two frames in all.
    static func runs<ID: Hashable>(_ ordered: [(id: ID, record: OMCaptureRecord?)]) -> [Run<ID>] {
        var runs: [Run<ID>] = []
        var current: Run<ID>?
        var lastShot = 0
        var pendingResult: ID?
        /// The open run already has its stacked picture after its sources: no more frames join it.
        var closed = false
        func flush() {
            if let run = current, !run.sources.isEmpty, run.count >= 2 { runs.append(run) }
            current = nil
            lastShot = 0
            closed = false
        }
        for item in ordered {
            switch item.record?.kind {
            case .focusBracketFrame(let shot)?:
                if current != nil, !closed, shot == lastShot &+ 1 {
                    current?.sources.append(item.id)
                } else {
                    flush()
                    current = Run(sources: [item.id], result: pendingResult)
                    pendingResult = nil
                }
                lastShot = shot
            case .focusStackResult?:
                if current != nil, current?.result == nil, !closed {
                    current?.result = item.id
                    closed = true
                } else {
                    flush()
                    pendingResult = item.id
                }
            default:
                flush()
                pendingResult = nil
            }
        }
        flush()
        return runs
    }

    /// The largest recorded set among one burst's frames, as a focus stack; nil when the camera marked none.
    static func focusStack(_ ordered: [FocusStackFrame]) -> FocusStackSet? {
        let found = runs(ordered.map { (id: $0.id, record: $0.shot?.omCapture) })
        guard let best = found.max(by: { $0.count < $1.count }) else { return nil }
        return FocusStackSet(sources: best.sources, result: best.result, resultCertain: best.result != nil, evidence: .camera)
    }

    /// The frame the camera marked as its focus-stacked picture (the last one, if several), for any stack.
    static func markedResult(_ ordered: [FocusStackFrame]) -> CullContentID? {
        ordered.last { $0.shot?.omCapture?.isFocusStackResult == true }?.id
    }

    /// `BracketFrame.cameraStackID` values for frames the camera marked: frame id -> set id. Frames of different
    /// cameras are never in one set. `records` maps frame ids to their `OMCaptureRecord`.
    static func cameraStackIDs(_ frames: [BracketFrame], records: [String: OMCaptureRecord]) -> [String: String] {
        var result: [String: String] = [:]
        let byCamera = Dictionary(grouping: frames, by: \.cameraKey)
        for key in byCamera.keys.sorted() {
            let ordered = (byCamera[key] ?? []).sorted { ($0.captureDate, $0.id) < ($1.captureDate, $1.id) }
            for run in runs(ordered.map { (id: $0.id, record: records[$0.id]) }) {
                guard let first = run.frameIDs.first else { continue }
                for id in run.frameIDs { result[id] = "om-focus-" + first }
            }
        }
        return result
    }

    /// Largest pause (s) between two neighbouring frames of one recorded set. The camera numbers the shots itself,
    /// so the pause can be long (an interval between shots, long exposures, the stacked picture written after the
    /// merge) without risk of joining unrelated pictures; this only stops a set from reaching across hours.
    static let maxRecordedGap = 60.0

    /// The sets the camera recorded among one review's frames, per camera in capture order, as groups to carve out
    /// of the time-based bursts (`ExposureBracketGrouper.carve`): a recorded stack stays one group even when the
    /// pauses between its frames, or before its stacked picture, are longer than a burst's.
    static func groups(_ frames: [ExposureBracketFrame]) -> [ExposureBracketSet] {
        var result: [ExposureBracketSet] = []
        let byCamera = Dictionary(grouping: frames.filter { $0.time != nil }, by: \.cameraKey)
        for key in byCamera.keys.sorted() {
            let ordered = (byCamera[key] ?? []).sorted { ($0.time ?? 0, $0.id) < ($1.time ?? 0, $1.id) }
            var chain: [ExposureBracketFrame] = []
            func flush() {
                for run in runs(chain.map { (id: $0.id, record: $0.shot?.omCapture) }) {
                    result.append(ExposureBracketSet(frameIDs: run.frameIDs, evStep: nil))
                }
                chain = []
            }
            for frame in ordered {
                if let last = chain.last?.time, let time = frame.time, time - last > maxRecordedGap { flush() }
                chain.append(frame)
            }
            flush()
        }
        return result
    }

    /// `frames` with `cameraStackID` set where the camera marked a set (other frames unchanged).
    static func marking(_ frames: [BracketFrame], records: [String: OMCaptureRecord]) -> [BracketFrame] {
        let ids = cameraStackIDs(frames, records: records)
        return frames.map { frame in
            var frame = frame
            if let id = ids[frame.id] { frame.cameraStackID = id }
            return frame
        }
    }
}

extension FocusStackSet {
    /// "Focus stack · 15 frames, from the camera", "Looks like a focus stack · 6 frames", "Focus stack · 6 frames".
    var groupLabel: String {
        switch evidence {
        case .camera: return "Focus stack · \(count) frames, from the camera"
        case .heuristic: return "Looks like a focus stack · \(count) frames"
        case .metadata, .manual: return "Focus stack · \(count) frames"
        }
    }

    /// The short list form: "Focus stack · 15, from the camera".
    var listLabel: String {
        switch evidence {
        case .camera: return "Focus stack · \(count), from the camera"
        case .heuristic: return "Looks like a focus stack · \(count)"
        case .metadata, .manual: return "Focus stack · \(count)"
        }
    }
}
