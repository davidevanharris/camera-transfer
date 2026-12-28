import Foundation
import ImageIO

// Bracket and focus-stack detection from EXIF values: frames taken in quick succession whose exposure
// bias or shutter speed steps (exposure bracket), whose focus distance steps (focus bracket / stack),
// or that the camera marked as one stack.

/// What detection needs from one frame.
struct BracketFrame: Identifiable, Hashable, Sendable {
    var id: String
    /// Capture time with sub-seconds when available (naive camera clock).
    var captureDate: Date
    /// Frames of different cameras are never grouped.
    var cameraKey: String
    /// EXIF ExposureBiasValue in EV.
    var exposureBias: Double?
    /// EXIF ExposureTime in seconds.
    var exposureTime: Double?
    var fNumber: Double?
    var iso: Int?
    /// EXIF ExposureProgram (1 = manual).
    var exposureProgram: Int?
    /// Focus distance in metres (EXIF SubjectDistance, or a maker value supplied by the caller).
    var focusDistance: Double?
    /// Set by the caller when the camera marks frames of one stack (maker notes); frames with the
    /// same value form one set.
    var cameraStackID: String?

    init(id: String, captureDate: Date, cameraKey: String, exposureBias: Double? = nil, exposureTime: Double? = nil,
         fNumber: Double? = nil, iso: Int? = nil, exposureProgram: Int? = nil, focusDistance: Double? = nil, cameraStackID: String? = nil) {
        self.id = id
        self.captureDate = captureDate
        self.cameraKey = cameraKey
        self.exposureBias = exposureBias
        self.exposureTime = exposureTime
        self.fNumber = fNumber
        self.iso = iso
        self.exposureProgram = exposureProgram
        self.focusDistance = focusDistance
        self.cameraStackID = cameraStackID
    }

    /// Reads an ImageIO property dictionary (string keys, as `ImportMetadataReader.properties`).
    static func from(properties: [String: Any], id: String, cameraKey: String? = nil) -> BracketFrame? {
        let exif = properties["{Exif}"] as? [String: Any] ?? [:]
        let tiff = properties["{TIFF}"] as? [String: Any] ?? [:]
        guard let text = (exif["DateTimeOriginal"] as? String) ?? (tiff["DateTime"] as? String),
              var date = CaptureTimeReader.parseEXIF(text) else { return nil }
        if let subsec = exif["SubsecTimeOriginal"] as? String {
            let digits = subsec.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            if !digits.isEmpty, digits.allSatisfy(\.isNumber), let fraction = Double("0." + digits) {
                date = date.addingTimeInterval(fraction)
            }
        }
        let model = (tiff["Model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        var iso: Int?
        // `Int(exactly:)`: a damaged field can read as NaN, infinity or 1e300, which `Int(_:)` traps on.
        if let list = exif["ISOSpeedRatings"] as? [Any], let first = list.first {
            iso = number(first).flatMap { Int(exactly: $0.rounded(.towardZero)) }
        } else {
            iso = number(exif["ISOSpeedRatings"]).flatMap { Int(exactly: $0.rounded(.towardZero)) }
        }
        return BracketFrame(id: id, captureDate: date, cameraKey: cameraKey ?? model ?? "unknown",
                            exposureBias: number(exif["ExposureBiasValue"]),
                            exposureTime: number(exif["ExposureTime"]),
                            fNumber: number(exif["FNumber"]),
                            iso: iso,
                            exposureProgram: number(exif["ExposureProgram"]).flatMap { Int(exactly: $0.rounded(.towardZero)) },
                            focusDistance: number(exif["SubjectDistance"]))
    }

    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let value as Double: return value
        case let value as Int: return Double(value)
        case let value as NSNumber: return value.doubleValue
        case let value as String: return Double(value)
        default: return nil
        }
    }

    /// Exposure value relative to the frame's own settings: bias when it varies, else log2 of the
    /// light the settings let in (shutter, aperture, ISO), so manual-mode brackets are found too.
    var settingsEV: Double? {
        guard let exposureTime, exposureTime > 0 else { return nil }
        var value = log2(exposureTime)
        if let fNumber, fNumber > 0 { value -= 2 * log2(fNumber) }
        if let iso, iso > 0 { value += log2(Double(iso) / 100) }
        return value
    }
}

enum CaptureSetKind: String, Sendable {
    case exposureBracket
    case focusBracket
    case cameraMarkedStack
}

struct CaptureSet: Equatable, Sendable {
    var kind: CaptureSetKind
    /// In capture order.
    var frameIDs: [String]
    /// Exposure brackets: the EV step between neighbouring values (sorted).
    var evStep: Double?
}

struct BracketDetectionOptions: Equatable, Sendable {
    /// Largest pause between frames of one set, added to the previous frame's exposure time.
    var maxGap: TimeInterval = 2
    var minExposureFrames = 3
    var minFocusFrames = 3
    /// Values closer than this count as equal (EV / relative focus distance).
    var evTolerance = 0.1
    var focusTolerance = 0.005
    /// Steps in an exposure bracket must be equal within this (EV).
    var evStepTolerance = 0.15
    /// Smallest bracket step (cameras offer 0.3 EV and up).
    var minEVStep = 0.29

    init() {}
}

enum BracketDetector {
    static func detect(_ frames: [BracketFrame], options: BracketDetectionOptions = BracketDetectionOptions()) -> [CaptureSet] {
        var result: [CaptureSet] = []
        var used: Set<String> = []

        // 1. Camera-marked stacks.
        let marked = Dictionary(grouping: frames.filter { $0.cameraStackID != nil }, by: { $0.cameraKey + "|" + ($0.cameraStackID ?? "") })
        for (_, members) in marked where members.count >= 2 {
            let ordered = members.sorted { ($0.captureDate, $0.id) < ($1.captureDate, $1.id) }
            result.append(CaptureSet(kind: .cameraMarkedStack, frameIDs: ordered.map(\.id), evStep: nil))
            used.formUnion(ordered.map(\.id))
        }

        // 2. Runs of quick succession per camera.
        let byCamera = Dictionary(grouping: frames.filter { !used.contains($0.id) }, by: \.cameraKey)
        for key in byCamera.keys.sorted() {
            let ordered = (byCamera[key] ?? []).sorted { ($0.captureDate, $0.id) < ($1.captureDate, $1.id) }
            for run in runs(ordered, maxGap: options.maxGap) {
                result.append(contentsOf: sets(in: run, options: options))
            }
        }
        return result.sorted { lhs, rhs in
            let l = frames.first { $0.id == lhs.frameIDs.first }?.captureDate ?? .distantPast
            let r = frames.first { $0.id == rhs.frameIDs.first }?.captureDate ?? .distantPast
            return l < r
        }
    }

    static func runs(_ ordered: [BracketFrame], maxGap: TimeInterval) -> [[BracketFrame]] {
        var runs: [[BracketFrame]] = []
        for frame in ordered {
            if let previous = runs.last?.last,
               frame.captureDate.timeIntervalSince(previous.captureDate) <= maxGap + (previous.exposureTime ?? 0) {
                runs[runs.count - 1].append(frame)
            } else {
                runs.append([frame])
            }
        }
        return runs.filter { $0.count >= 2 }
    }

    /// Splits one run into exposure brackets first, then focus brackets among the rest.
    private static func sets(in run: [BracketFrame], options: BracketDetectionOptions) -> [CaptureSet] {
        var result: [CaptureSet] = []
        var index = 0
        var leftovers: [[BracketFrame]] = [[]]
        while index < run.count {
            if let bracket = exposureBracket(startingAt: index, in: run, options: options) {
                result.append(bracket.set)
                index += bracket.length
                leftovers.append([])
            } else {
                leftovers[leftovers.count - 1].append(run[index])
                index += 1
            }
        }
        for segment in leftovers where segment.count >= options.minFocusFrames {
            result.append(contentsOf: focusBrackets(in: segment, options: options))
        }
        return result
    }

    /// The longest exposure bracket starting at `start`: distinct exposure values with equal steps.
    /// Bias brackets (P/A/S modes record the bracket offset as ExposureBiasValue) are tried first;
    /// shutter/aperture/ISO steps only count in manual mode (ExposureProgram 1), because in automatic
    /// modes those change with the light during an ordinary burst.
    private static func exposureBracket(startingAt start: Int, in run: [BracketFrame],
                                        options: BracketDetectionOptions) -> (set: CaptureSet, length: Int)? {
        var best: (set: CaptureSet, length: Int)?
        for useBias in [true, false] {
            var values: [Double] = []
            var end = start
            while end < run.count {
                let frame = run[end]
                let candidate: Double?
                if useBias {
                    candidate = frame.exposureBias ?? 0
                } else {
                    candidate = frame.exposureProgram == 1 ? frame.settingsEV : nil
                }
                guard let v = candidate else { break }
                if values.contains(where: { abs($0 - v) < options.evTolerance }) { break }
                values.append(v)
                end += 1
            }
            // Shrink until the steps are even (a following normal frame may have joined).
            while values.count >= options.minExposureFrames {
                if let step = evenStep(values, tolerance: options.evStepTolerance), step >= options.minEVStep {
                    if best == nil || values.count > best!.length {
                        let ids = run[start..<(start + values.count)].map(\.id)
                        best = (CaptureSet(kind: .exposureBracket, frameIDs: ids, evStep: step), values.count)
                    }
                    break
                }
                values.removeLast()
            }
        }
        return best
    }

    /// Sorted values with equal spacing: the step; nil otherwise.
    static func evenStep(_ values: [Double], tolerance: Double) -> Double? {
        let sorted = values.sorted()
        guard sorted.count >= 2 else { return nil }
        let steps = zip(sorted.dropFirst(), sorted).map { $0 - $1 }
        guard let first = steps.first else { return nil }
        return steps.allSatisfy { abs($0 - first) <= tolerance } ? first : nil
    }

    /// Runs of frames with a known focus distance that moves in one direction.
    private static func focusBrackets(in segment: [BracketFrame], options: BracketDetectionOptions) -> [CaptureSet] {
        var result: [CaptureSet] = []
        var current: [BracketFrame] = []
        var direction = 0
        func flush() {
            if current.count >= options.minFocusFrames {
                result.append(CaptureSet(kind: .focusBracket, frameIDs: current.map(\.id), evStep: nil))
            }
            current = []
            direction = 0
        }
        for frame in segment {
            guard let distance = frame.focusDistance, distance > 0 else { flush(); continue }
            guard let last = current.last, let lastDistance = last.focusDistance else {
                current = [frame]
                continue
            }
            let change = (distance - lastDistance) / max(lastDistance, 0.0001)
            let step = abs(change) < options.focusTolerance ? 0 : (change > 0 ? 1 : -1)
            if step == 0 || (direction != 0 && step != direction) {
                flush()
                current = [frame]
                continue
            }
            direction = step
            current.append(frame)
        }
        flush()
        return result
    }
}
