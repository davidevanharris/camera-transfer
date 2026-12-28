import Foundation

// Best of the day: videos. Pure logic (unit-tested); AVFoundation lives in BestOfDayVideoAnalysis.swift
// and BestOfDayTrim.swift behind small protocols.
//
// A video is sampled at a low rate (`BestVideo.sampleTimes`). Each sampled frame gets the cheap measures
// the photo analysis also uses (sharpness, exposure, faces, smiles, eyes, a subject, Vision aesthetics
// where available) plus frame-to-frame registration (shake); the sound track gives a level per quarter
// second (no speech recognition). Those become a per-second interest curve. A video's place in the list
// comes from its best stretch, not its average, with penalties for heavy shake, very dark footage and
// very short clips; pocket / lens-cap footage and accidental clips under 1.5 s are left out.
// All weights and thresholds are first guesses (heuristics).

/// One sampled frame of a video.
struct VideoFrameSample: Codable, Hashable, Sendable {
    /// Seconds from the start.
    var time: Double
    /// Gradient sharpness of the whole frame at low resolution (compare only within one video, or
    /// between videos; not with photos).
    var sharpness: Double = 0
    var meanLuma: Double = 0.5
    /// Share of pixels clipped to black or white.
    var clipped: Double = 0
    /// Clear human faces, and how many of them have open eyes / smile with open eyes.
    var faces: Int = 0
    var eyesOpen: Int = 0
    var smiling: Int = 0
    var faceQuality: Double?
    /// People bodies found (human rectangles), for people seen from behind.
    var bodies: Int = 0
    /// A salient subject was found.
    var subject: Bool = false
    /// Vision aesthetics (-1...1), iOS 18+.
    var aesthetics: Double?
    /// Registration shift from the previous sample, per second, as a fraction of the frame width / height.
    var shiftX: Double?
    var shiftY: Double?
}

/// What was measured for one video. Cached on disk by asset / file identity.
struct VideoAnalysis: Codable, Hashable, Sendable {
    static let currentVersion = 1

    var version = VideoAnalysis.currentVersion
    var duration: Double
    var samples: [VideoFrameSample] = []
    /// Sound level in dBFS per `audioWindow` seconds (empty: no sound track or not read).
    var audioLevels: [Double] = []
    var audioWindow: Double = 0.25
    /// Feature print of the best sampled frame (for look-alikes with photos), and its time.
    var featurePrint: Data?
    var bestFrameTime: Double?
    /// The time budget ran out before every planned frame was sampled.
    var incomplete = false
}

/// A stretch of a video, in seconds.
struct VideoTimeRange: Codable, Hashable, Sendable {
    var start: Double
    var end: Double

    var duration: Double { max(0, end - start) }
}

/// Measured facts of a video's best stretch (for the reason text and the score).
struct BestVideoFacts: Hashable, Sendable {
    var duration: Double
    /// The suggested best part (nil: the whole clip is the best part, nothing to trim).
    var best: VideoTimeRange?
    /// All suggested highlights (one, or up to three for long videos), in time order.
    var highlights: [VideoTimeRange] = []
    /// Most clear faces seen together in the best stretch.
    var faces = 0
    var steady = false
    var heavyShake = false
    var wellExposed = false
    var dark = false
    var lively = false
    /// Score taken off (shake, darkness, very short).
    var penalty = 0.0

    /// The stretch the facts describe (the best part, else the whole clip).
    var stretch: VideoTimeRange { best ?? VideoTimeRange(start: 0, end: duration) }
}

/// The interest curve and best parts of a video, computed from its `VideoAnalysis`.
struct BestVideoSummary: Hashable, Sendable {
    /// Interest per second (0...1), smoothed.
    var curve: [Double]
    /// Shake per second (0...1).
    var shake: [Double]
    /// Loudness per second relative to the clip's own quiet level (0...1).
    var loudness: [Double]
    var facts: BestVideoFacts
    var signals: [BestSignal: Double]
    var isPeople: Bool
    var exclusion: BestExclusion?
}

enum BestVideo {
    // MARK: Sampling plan

    /// Most frames sampled per video, whatever its length.
    static let maxSamples = 60

    /// Two frames a second up to 20 s, one a second up to `maxSamples` s, then `maxSamples` spread evenly.
    static func sampleTimes(duration: Double) -> [Double] {
        guard duration.isFinite, duration > 0 else { return [] }
        let interval: Double
        if duration <= 20 {
            interval = 0.5
        } else if duration <= Double(maxSamples) {
            interval = 1
        } else {
            interval = duration / Double(maxSamples)
        }
        var times: [Double] = []
        var t = min(0.25, duration / 2)
        while t < duration && times.count < maxSamples {
            times.append(t)
            t += interval
        }
        return times
    }

    // MARK: Per-second measures

    /// Shake per sample (0...1): how abruptly the camera's motion changes between samples (a smooth pan
    /// has steady motion and little shake). `fullShake`: change per second (fraction of the frame) that
    /// counts as full shake.
    static func shake(_ samples: [VideoFrameSample], fullShake: Double = 0.08) -> [Double] {
        var result: [Double] = []
        var previous: (Double, Double)?
        for sample in samples {
            guard let x = sample.shiftX, let y = sample.shiftY else {
                result.append(0)
                previous = nil
                continue
            }
            // The first measured motion counts as its own change from rest, at half weight.
            let (px, py) = previous ?? (x / 2, y / 2)
            let jerk = ((x - px) * (x - px) + (y - py) * (y - py)).squareRoot()
            result.append(min(1, jerk / fullShake))
            previous = (x, y)
        }
        return result
    }

    /// Pocket or lens-cap footage: almost black, or almost no detail at all.
    static func isPocket(_ sample: VideoFrameSample) -> Bool {
        sample.meanLuma < 0.04 || sample.sharpness < 1e-4
    }

    /// Interest of each sample (0...1): sharpness (relative to the clip's own sharp frames), steadiness,
    /// exposure, people (eyes open, smiles), a subject, sound and Vision aesthetics where measured.
    static func sampleInterest(_ samples: [VideoFrameSample], shake: [Double], loudnessAt: (Double) -> Double?) -> [Double] {
        let sorted = samples.map(\.sharpness).sorted()
        let reference = sorted.isEmpty ? 1 : max(1e-6, sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))])
        return samples.enumerated().map { index, sample in
            if isPocket(sample) { return 0 }
            var parts: [(weight: Double, value: Double)] = []
            parts.append((0.25, min(1, sample.sharpness / reference)))
            parts.append((0.2, 1 - (index < shake.count ? shake[index] : 0)))
            let darkness: Double = sample.meanLuma < 0.08 ? 0 : (sample.meanLuma < 0.18 ? (sample.meanLuma - 0.08) / 0.1 : 1)
            parts.append((0.15, max(0, 1 - sample.clipped * 2) * darkness))
            let people: Double
            if sample.faces > 0 {
                let faces = Double(sample.faces)
                people = 0.5 + 0.25 * Double(sample.eyesOpen) / faces + 0.25 * Double(sample.smiling) / faces
            } else {
                people = sample.bodies > 0 ? 0.4 : 0
            }
            parts.append((0.15, people))
            parts.append((0.1, sample.subject ? 1 : 0.3))
            if let sound = loudnessAt(sample.time) { parts.append((0.1, sound)) }
            if let aesthetics = sample.aesthetics { parts.append((0.15, min(1, max(0, (aesthetics + 1) / 2)))) }
            let total = parts.reduce(0) { $0 + $1.weight }
            return parts.reduce(0) { $0 + $1.weight * $1.value } / total
        }
    }

    /// Loudness per window relative to the clip's quiet level (10th percentile) over `range` dB (0...1).
    static func relativeLoudness(_ levels: [Double], range: Double = 30) -> [Double] {
        let finite = levels.filter(\.isFinite)
        guard !finite.isEmpty else { return levels.map { _ in 0 } }
        let sorted = finite.sorted()
        let floor = sorted[Int(Double(sorted.count - 1) * 0.1)]
        return levels.map { level in
            guard level.isFinite else { return 0 }
            return min(1, max(0, (level - floor) / range))
        }
    }

    /// Resamples values at `times` to one value per second (second i covers [i, i+1)), linearly
    /// interpolated, for a clip of `duration` seconds.
    static func perSecond(times: [Double], values: [Double], duration: Double) -> [Double] {
        let count = Int.clamped(duration.rounded(.up), to: 1...VideoSeconds.maximum)
        guard !times.isEmpty, times.count == values.count else { return [Double](repeating: 0, count: count) }
        return (0..<count).map { second in
            let t = Double(second) + 0.5
            if t <= times[0] { return values[0] }
            if t >= times[times.count - 1] { return values[values.count - 1] }
            var index = 0
            while index + 1 < times.count && times[index + 1] < t { index += 1 }
            let t0 = times[index], t1 = times[index + 1]
            let f = t1 > t0 ? (t - t0) / (t1 - t0) : 0
            return values[index] + f * (values[index + 1] - values[index])
        }
    }

    /// Per-second averages of windowed values (`window` seconds each).
    static func perSecond(windows: [Double], window: Double, duration: Double) -> [Double] {
        let count = Int.clamped(duration.rounded(.up), to: 1...VideoSeconds.maximum)
        guard !windows.isEmpty, window > 0 else { return [Double](repeating: 0, count: count) }
        return (0..<count).map { second in
            let first = Int.clamped((Double(second) / window).rounded(.down), to: 0...windows.count)
            let last = Int.clamped((Double(second + 1) / window).rounded(.down), to: 0...windows.count)
            let slice = windows[min(first, windows.count - 1)..<min(max(first + 1, last), windows.count)]
            return slice.isEmpty ? 0 : slice.reduce(0, +) / Double(slice.count)
        }
    }

    /// Centred moving average of radius `radius` (edges average what exists).
    static func smooth(_ values: [Double], radius: Int) -> [Double] {
        guard radius > 0, values.count > 1 else { return values }
        return values.indices.map { index in
            let lo = max(0, index - radius)
            let hi = min(values.count - 1, index + radius)
            let slice = values[lo...hi]
            return slice.reduce(0, +) / Double(slice.count)
        }
    }

    // MARK: Best parts

    /// The best continuous stretch of `minLength`...`maxLength` whole seconds: the longest stretch whose
    /// mean interest is at least `keep` × the best `minLength`-second stretch's (so a long good stretch
    /// wins over a short peak only when it stays good). Seconds marked `blocked` are never included.
    /// Clips shorter than `minLength` give the whole clip.
    static func bestRange(_ curve: [Double], duration: Double, minLength: Int = 5, maxLength: Int = 15,
                          keep: Double = 0.85, blocked: [Bool]? = nil) -> (range: VideoTimeRange, mean: Double)? {
        let n = curve.count
        guard n > 0, duration > 0 else { return nil }
        let isBlocked: (Int) -> Bool = { index in blocked.map { index < $0.count && $0[index] } ?? false }
        if n <= minLength {
            guard !(0..<n).contains(where: isBlocked) else { return nil }
            return (VideoTimeRange(start: 0, end: duration), curve.reduce(0, +) / Double(n))
        }
        var prefix = [0.0]
        var blockedPrefix = [0]
        for index in 0..<n {
            prefix.append(prefix[index] + curve[index])
            blockedPrefix.append(blockedPrefix[index] + (isBlocked(index) ? 1 : 0))
        }
        func best(_ length: Int) -> (start: Int, mean: Double)? {
            guard length <= n else { return nil }
            var result: (start: Int, mean: Double)?
            for start in 0...(n - length) where blockedPrefix[start + length] - blockedPrefix[start] == 0 {
                let mean = (prefix[start + length] - prefix[start]) / Double(length)
                if result == nil || mean > result!.mean + 1e-12 { result = (start, mean) }
            }
            return result
        }
        let lo = min(minLength, n)
        let hi = min(max(lo, maxLength), n)
        guard let reference = best(lo) else { return nil }
        for length in stride(from: hi, through: lo, by: -1) {
            if let found = best(length), found.mean >= keep * reference.mean - 1e-12 {
                let end = min(duration, Double(found.start + length))
                return (VideoTimeRange(start: Double(found.start), end: end), found.mean)
            }
        }
        return (VideoTimeRange(start: Double(reference.start), end: min(duration, Double(reference.start + lo))), reference.mean)
    }

    /// Up to `count` highlights for clips of at least `multiFrom` seconds (one otherwise): the best
    /// stretch, then the next best at least `gap` seconds away, kept while its mean is at least `keep` ×
    /// the first's. In time order.
    static func highlights(_ curve: [Double], duration: Double, count: Int = 3, multiFrom: Double = 60,
                           minLength: Int = 5, maxLength: Int = 15, gap: Int = 5, keep: Double = 0.8) -> [VideoTimeRange] {
        guard let first = bestRange(curve, duration: duration, minLength: minLength, maxLength: maxLength) else { return [] }
        var found = [first.range]
        guard duration >= multiFrom, count > 1 else { return found }
        var blocked = [Bool](repeating: false, count: curve.count)
        func block(_ range: VideoTimeRange) {
            let lo = max(0, Int.clamped(range.start.rounded(.down), to: 0...curve.count) - gap)
            let hi = min(curve.count, Int.clamped(range.end.rounded(.up), to: 0...curve.count) + gap)
            if lo < hi { for index in lo..<hi { blocked[index] = true } }
        }
        block(first.range)
        while found.count < count,
              let next = bestRange(curve, duration: duration, minLength: minLength, maxLength: maxLength, blocked: blocked),
              next.mean >= keep * first.mean {
            found.append(next.range)
            block(next.range)
        }
        return found.sorted { $0.start < $1.start }
    }

    /// Moves each end of `range` (by at most `search` seconds) to where the camera is steadiest and the
    /// sound quietest (a pause between words), preferring the original time when equal. Never shorter than
    /// `minLength` seconds and never outside the clip. `shake` and `loudness` are per second.
    static func snap(_ range: VideoTimeRange, duration: Double, shake: [Double], loudness: [Double],
                     search: Double = 1.5, minLength: Double = 4) -> VideoTimeRange {
        func value(_ list: [Double], _ t: Double) -> Double {
            guard !list.isEmpty else { return 0 }
            return list[min(list.count - 1, max(0, Int(saturating: t.rounded(.down))))]
        }
        func cost(_ t: Double, original: Double) -> Double {
            // The second before and after a cut both matter: average them.
            let sound = (value(loudness, t - 0.5) + value(loudness, t + 0.25)) / 2
            let motion = (value(shake, t - 0.5) + value(shake, t + 0.25)) / 2
            return sound + 0.7 * motion + 0.2 * abs(t - original) / max(0.25, search)
        }
        func candidates(around t: Double) -> [Double] {
            stride(from: -search, through: search + 1e-9, by: 0.25).map { t + $0 }.filter { $0 >= 0 && $0 <= duration }
        }
        var start = range.start
        var end = range.end
        if range.start > 0 {
            let options = candidates(around: range.start).filter { end - $0 >= minLength }
            if let best = options.min(by: { cost($0, original: range.start) < cost($1, original: range.start) }) { start = best }
        }
        if range.end < duration {
            let options = candidates(around: range.end).filter { $0 - start >= minLength }
            if let best = options.min(by: { cost($0, original: range.end) < cost($1, original: range.end) }) { end = best }
        }
        return VideoTimeRange(start: max(0, start), end: min(duration, end))
    }

    /// Worth saving a trimmed copy: it leaves out at least 4 s and at least a quarter of the clip.
    static func worthTrimming(_ range: VideoTimeRange, duration: Double) -> Bool {
        duration - range.duration >= 4 && range.duration <= duration * 0.75
    }

    // MARK: Summary

    /// Interest curve, best parts, signals and facts for one analysed video.
    static func summarize(_ analysis: VideoAnalysis, minLength: Int = 5, maxLength: Int = 15) -> BestVideoSummary {
        let duration = analysis.duration
        let samples = analysis.samples
        let shakeBySample = shake(samples)
        let loudWindows = relativeLoudness(analysis.audioLevels)
        let loudness = perSecond(windows: loudWindows, window: analysis.audioWindow, duration: duration)
        let hasSound = !analysis.audioLevels.isEmpty
        let interest = sampleInterest(samples, shake: shakeBySample) { time in
            hasSound ? loudness[Int.clamped(time, to: 0...(loudness.count - 1))] : nil
        }
        let times = samples.map(\.time)
        let curve = smooth(perSecond(times: times, values: interest, duration: duration), radius: 1)
        let shakeCurve = perSecond(times: times, values: shakeBySample, duration: duration)

        var facts = BestVideoFacts(duration: duration)
        var exclusion: BestExclusion?
        if duration < 1.5 { exclusion = .accidentalClip }
        let pocket = samples.filter(isPocket).count
        if !samples.isEmpty && Double(pocket) >= 0.8 * Double(samples.count) { exclusion = .pocketVideo }

        let parts = BestVideo.highlights(curve, duration: duration, minLength: minLength, maxLength: maxLength)
            .map { snap($0, duration: duration, shake: shakeCurve, loudness: hasSound ? loudness : []) }
        let main = parts.max { lhs, rhs in
            mean(curve, lhs) < mean(curve, rhs)
        }
        if let main, worthTrimming(main, duration: duration) {
            facts.best = main
            facts.highlights = parts.filter { worthTrimming($0, duration: duration) }
        }
        let stretch = facts.stretch
        let inside = samples.indices.filter { samples[$0].time >= stretch.start && samples[$0].time <= stretch.end }
        let chosen = inside.isEmpty ? Array(samples.indices) : inside
        let picked = chosen.map { samples[$0] }

        var signals: [BestSignal: Double] = [:]
        if !picked.isEmpty {
            let count = Double(picked.count)
            signals[.sharpness] = picked.map(\.sharpness).reduce(0, +) / count
            let meanShake = chosen.map { $0 < shakeBySample.count ? shakeBySample[$0] : 0 }.reduce(0, +) / count
            signals[.steadiness] = 1 - meanShake
            let clipped = picked.map(\.clipped).reduce(0, +) / count
            let luma = picked.map(\.meanLuma).reduce(0, +) / count
            signals[.exposure] = 1 - min(1, clipped)
            signals[.subject] = Double(picked.filter(\.subject).count) / count
            let aesthetics = picked.compactMap(\.aesthetics)
            if !aesthetics.isEmpty { signals[.aesthetics] = aesthetics.reduce(0, +) / Double(aesthetics.count) }
            let withFaces = picked.filter { $0.faces > 0 }
            if !withFaces.isEmpty {
                let faces = Double(withFaces.map(\.faces).reduce(0, +))
                signals[.eyesOpen] = Double(withFaces.map(\.eyesOpen).reduce(0, +)) / faces
                signals[.smiles] = Double(withFaces.map(\.smiling).reduce(0, +)) / faces
                let qualities = withFaces.compactMap(\.faceQuality)
                if !qualities.isEmpty { signals[.faceQuality] = qualities.reduce(0, +) / Double(qualities.count) }
            }
            if hasSound {
                // The stretch ends at the clip's duration, which a damaged file can report as NaN or infinity.
                let lo = Int.clamped(stretch.start, to: 0...loudness.count)
                let hi = min(loudness.count, max(lo + 1, Int.clamped(stretch.end.rounded(.up), to: 0...loudness.count)))
                let slice = loudness[lo..<hi]
                let level = slice.isEmpty ? 0 : slice.reduce(0, +) / Double(slice.count)
                signals[.liveliness] = level
                facts.lively = level >= 0.35
            }
            facts.faces = picked.map(\.faces).max() ?? 0
            facts.steady = meanShake < 0.25
            facts.heavyShake = meanShake > 0.5
            facts.dark = luma < 0.12
            facts.wellExposed = !facts.dark && clipped < 0.05
        }
        var penalty = 0.0
        if facts.heavyShake { penalty += 0.15 }
        if facts.dark { penalty += 0.15 }
        if duration < 3 { penalty += 0.1 }
        facts.penalty = penalty
        // People: a clear face in at least two sampled frames of the stretch (or one, for short clips), or bodies.
        let faceFrames = picked.filter { $0.faces > 0 }.count
        let bodyFrames = picked.filter { $0.bodies > 0 }.count
        let needed = picked.count >= 4 ? 2 : 1
        let isPeople = faceFrames >= needed || bodyFrames >= needed
        return BestVideoSummary(curve: curve, shake: shakeCurve, loudness: hasSound ? loudness : [],
                                facts: facts, signals: signals, isPeople: isPeople, exclusion: exclusion)
    }

    static func mean(_ curve: [Double], _ range: VideoTimeRange) -> Double {
        let lo = Int.clamped(range.start.rounded(.down), to: 0...curve.count)
        let hi = min(curve.count, max(lo + 1, Int.clamped(range.end.rounded(.up), to: 0...curve.count)))
        guard lo < hi else { return 0 }
        return curve[lo..<hi].reduce(0, +) / Double(hi - lo)
    }

    // MARK: Registration (shake)

    /// Best integer shift (dx, dy) of `b` against `a` (grey images of the same size, row-major) within
    /// ±`maxShift` pixels, by the smallest mean absolute difference over the overlap. Ties: the smallest
    /// shift.
    static func bestShift(_ a: [Float], _ b: [Float], width: Int, height: Int, maxShift: Int) -> (dx: Int, dy: Int) {
        guard width > 2 * maxShift, height > 2 * maxShift, a.count == width * height, b.count == a.count else { return (0, 0) }
        var best = (dx: 0, dy: 0)
        var bestCost = Float.greatestFiniteMagnitude
        for dy in -maxShift...maxShift {
            for dx in -maxShift...maxShift {
                var sum: Float = 0
                var n = 0
                for y in maxShift..<(height - maxShift) {
                    let rowA = y * width
                    let rowB = (y + dy) * width
                    for x in maxShift..<(width - maxShift) {
                        sum += abs(a[rowA + x] - b[rowB + x + dx])
                        n += 1
                    }
                }
                let cost = n > 0 ? sum / Float(n) : .greatestFiniteMagnitude
                let magnitude = abs(dx) + abs(dy)
                if cost < bestCost - 1e-6 || (abs(cost - bestCost) <= 1e-6 && magnitude < abs(best.dx) + abs(best.dy)) {
                    bestCost = cost
                    best = (dx, dy)
                }
            }
        }
        return best
    }

    /// RMS level in dBFS of each `windowSize`-sample window (silence: -120).
    static func levels(_ samples: [Float], windowSize: Int) -> [Double] {
        guard windowSize > 0, !samples.isEmpty else { return [] }
        var result: [Double] = []
        var start = 0
        while start < samples.count {
            let end = min(samples.count, start + windowSize)
            var sum: Double = 0
            for index in start..<end { sum += Double(samples[index]) * Double(samples[index]) }
            let rms = (sum / Double(end - start)).squareRoot()
            result.append(rms > 1e-6 ? max(-120, 20 * log10(rms)) : -120)
            start = end
        }
        return result
    }

    // MARK: Trimmed copies

    /// One trimmed copy to make.
    struct TrimPiece: Hashable, Sendable {
        var range: VideoTimeRange
        /// Seconds added before the suggested start so a passthrough copy can begin on a keyframe.
        var widenedBy: Double
        var title: String
    }

    struct TrimPlan: Hashable, Sendable {
        var pieces: [TrimPiece]
        var estimatedBytes: Int64
    }

    /// The copies for `ranges` of a clip named `name`: each start moves back to the keyframe at or before
    /// it when that is at most `maxWiden` seconds earlier (so nothing suggested is cut off), ends stay
    /// inside the clip. Size: the file size in proportion to the copied time.
    static func trimPlan(ranges: [VideoTimeRange], duration: Double, fileSize: Int64, name: String,
                         keyframes: [Double], maxWiden: Double = 3) -> TrimPlan {
        let sortedKeys = keyframes.sorted()
        let valid = ranges.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
        var pieces: [TrimPiece] = []
        for (index, range) in valid.enumerated() {
            var start = max(0, range.start)
            if let key = sortedKeys.last(where: { $0 <= start + 1e-6 }), start - key <= maxWiden {
                start = key
            }
            let end = min(duration, range.end)
            let title = valid.count > 1 ? "Best part of \(name) (\(index + 1) of \(valid.count))" : "Best part of \(name)"
            pieces.append(TrimPiece(range: VideoTimeRange(start: start, end: end), widenedBy: max(0, range.start - start), title: title))
        }
        let copied = pieces.reduce(0) { $0 + $1.range.duration }
        let bytes = duration > 0 ? Int64(saturating: (Double(fileSize) * copied / duration).rounded(.up)) : 0
        return TrimPlan(pieces: pieces, estimatedBytes: bytes)
    }
}

/// Wording for videos (durations, reasons).
enum BestVideoText {
    /// "45 s", "1 min 40 s", "2 min".
    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(saturating: seconds.rounded()))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        let rest = total % 60
        return rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
    }

    /// "9 seconds", "1 second".
    static func seconds(_ seconds: Double) -> String {
        let total = max(1, Int(saturating: seconds.rounded()))
        return total == 1 ? "1 second" : "\(total) seconds"
    }

    /// "Steady, well-exposed 9 seconds with 2 faces in frame, the best part of a 1 min 40 s clip."
    static func reason(_ facts: BestVideoFacts) -> String {
        var qualities: [String] = []
        if facts.steady { qualities.append("Steady") }
        if facts.wellExposed { qualities.append(qualities.isEmpty ? "Well-exposed" : "well-exposed") }
        var text: String
        if let best = facts.best {
            text = (qualities.isEmpty ? "" : qualities.joined(separator: ", ") + " ") + seconds(best.duration)
            text = text.prefix(1).uppercased() + text.dropFirst()
        } else {
            text = (qualities.isEmpty ? "" : qualities.joined(separator: ", ") + " ") + duration(facts.duration) + " clip"
        }
        var extras: [String] = []
        if facts.faces == 1 { extras.append("one face in frame") }
        if facts.faces > 1 { extras.append("\(facts.faces) faces in frame") }
        if facts.lively { extras.append("lively sound") }
        if !extras.isEmpty { text += " with " + extras.joined(separator: " and ") }
        if facts.best != nil {
            text += ", the best part of a \(duration(facts.duration)) clip."
        } else {
            text += "."
        }
        if facts.heavyShake { text += " Shaky in places." } else if facts.dark { text += " Dark in places." }
        return text
    }
}

extension BestOfDay {
    /// A video as a candidate: signals of its best stretch, its people / not-people side, its look-alike
    /// print (the best sampled frame). Nil when it is left out (`exclusion` says why).
    static func videoCandidate(id: CullContentID, time: Date?, summary: BestVideoSummary, featurePrint: Data?,
                               user: BestUserState, camera: String?) -> BestCandidate? {
        if summary.exclusion != nil && !user.pinned { return nil }
        var facts = BestFacts()
        facts.video = summary.facts
        facts.faces = summary.facts.faces
        return BestCandidate(id: id, time: time, featurePrint: featurePrint,
                             assessment: BestAssessment(signals: summary.signals, exclusion: nil, facts: facts),
                             user: user, kind: .video, isPeople: summary.isPeople, camera: camera)
    }
}
