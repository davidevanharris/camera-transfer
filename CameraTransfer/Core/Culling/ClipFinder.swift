import Foundation

// Clip finder: the best moments of a video as short clips to share. Pure logic (unit-tested with
// synthetic timelines); the AVFoundation / Vision / SoundAnalysis side is in ClipAnalyzer.swift and the
// copies are made in ClipExport.swift.
//
// 1. Measures (ClipAnalysis): every `interval` seconds a frame is measured (sharpness, exposure, Vision
//    aesthetics, clear faces with eyes open / smiles and the largest face, people's bodies, the cat / dog
//    recogniser, the subject kind the photo culling uses) and a second frame ~0.1 s later gives the camera's
//    motion (frame registration). Scene changes are found from brightness histograms and located to ~0.1 s.
//    The sound track gives loudness per 0.1 s and Apple's built-in sound classifier (SoundAnalysis,
//    on-device) gives laughter, speech, cheering, applause, music and wind per half second.
// 2. Timeline (ClipScoring): every half second a score (0...1) from those signals; shake is the camera
//    motion that does not follow its own local trend, a smooth pan is steady motion without shake.
// 3. Windows (ClipWindows): up to N non-overlapping highlights of 6...20 s that maximise "score above the
//    clip's own bar" (halfway between its low and high scores), then boundaries moved out of words (when
//    speech is heard) and away from scene changes.
// 4. Reason (ClipReasonText): one or two plain sentences from what was measured in the window.
// All weights and thresholds are first guesses (heuristics), named so they can be tuned.

// MARK: - Measures

/// One measured moment of a video.
struct ClipFrame: Codable, Hashable, Sendable {
    /// Seconds from the start.
    var time: Double
    /// Gradient sharpness at low resolution (compare only within one video).
    var sharpness: Double = 0
    var meanLuma: Double = 0.5
    /// Share of pixels clipped to black or white.
    var clipped: Double = 0
    /// Clear human faces, and how many have open eyes / smile with open eyes.
    var faces: Int = 0
    var eyesOpen: Int = 0
    var smiling: Int = 0
    /// Height of the largest clear face (fraction of the frame height).
    var largestFace: Double = 0
    /// People's bodies (human rectangles), for people seen from behind.
    var bodies: Int = 0
    /// Cat / dog recogniser confidence (0: none), and which one ("cat", "dog").
    var animal: Double = 0
    var animalName: String?
    /// The subject kind (the classifier the photo culling uses); nil when not classified at this moment.
    var kind: SubjectKind?
    /// Plants: "flower" or "plant".
    var kindNoun: String?
    /// Vision aesthetics (-1...1), iOS 18+.
    var aesthetics: Double?
    /// Camera motion at this moment (registration of two frames ~0.1 s apart), fraction of the frame per
    /// second. nil: not measured.
    var motionX: Double?
    var motionY: Double?
}

/// Sound classes at one moment (0...1 confidence each), from Apple's built-in sound classifier.
struct ClipAudioMoment: Codable, Hashable, Sendable {
    /// Centre of the classifier's window, seconds.
    var time: Double
    var laughter: Double = 0
    var speech: Double = 0
    var cheering: Double = 0
    var applause: Double = 0
    var music: Double = 0
    var wind: Double = 0
}

/// Everything measured for one video. Cached on disk per asset (see `ClipCache`).
struct ClipAnalysis: Codable, Hashable, Sendable {
    static let currentVersion = 1

    var version = ClipAnalysis.currentVersion
    var duration: Double
    /// Seconds between measured frames.
    var interval: Double = 0.5
    var frames: [ClipFrame] = []
    /// The video has a sound track.
    var hasSound = false
    /// Sound classes (empty: no sound, or the classifier was not available).
    var audio: [ClipAudioMoment] = []
    var soundClassified = false
    /// Loudness in dBFS per `loudnessWindow` seconds.
    var loudness: [Double] = []
    var loudnessWindow: Double = 0.1
    /// Scene changes (hard cuts), seconds.
    var sceneCuts: [Double] = []
    /// Stopped early (cancelled or out of time): not cached.
    var incomplete = false
}

// MARK: - Sound classes

enum ClipSoundClass: String, CaseIterable, Codable, Sendable {
    case laughter, speech, cheering, applause, music, wind

    /// The class a classifier identifier belongs to (nil: not one the clip finder uses). Identifiers are
    /// lowercase words joined with "_" ("baby_laughter", "wind_noise_microphone"); matched by whole words
    /// or word stems so "rising" never counts as singing.
    static func of(_ identifier: String) -> ClipSoundClass? {
        let words = identifier.lowercased().split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" }).map(String.init)
        func has(_ stems: [String]) -> Bool { words.contains { word in stems.contains { word.hasPrefix($0) } } }
        func hasWord(_ list: [String]) -> Bool { words.contains { list.contains($0) } }
        if has(["laugh", "giggl", "chuckl", "chortl", "snicker"]) { return .laughter }
        if has(["applause", "clap"]) { return .applause }
        if has(["cheer", "whoop", "crowd"]) || hasWord(["yell", "shout", "shouting"]) { return .cheering }
        if has(["speech", "conversation", "narration", "monologue", "whisper", "talk"]) || hasWord(["speaking"]) { return .speech }
        if has(["music", "singing", "choir", "guitar", "piano", "violin", "orchestra", "drum"]) || hasWord(["sing"]) { return .music }
        if hasWord(["wind"]) && !has(["chime", "instrument"]) { return .wind }
        return nil
    }

    /// The strongest confidence per class among classifier results.
    static func moment(time: Double, classifications: [(identifier: String, confidence: Double)]) -> ClipAudioMoment {
        var moment = ClipAudioMoment(time: time)
        for item in classifications {
            guard let kind = of(item.identifier) else { continue }
            let value = min(1, max(0, item.confidence))
            switch kind {
            case .laughter: moment.laughter = max(moment.laughter, value)
            case .speech: moment.speech = max(moment.speech, value)
            case .cheering: moment.cheering = max(moment.cheering, value)
            case .applause: moment.applause = max(moment.applause, value)
            case .music: moment.music = max(moment.music, value)
            case .wind: moment.wind = max(moment.wind, value)
            }
        }
        return moment
    }
}

// MARK: - Timeline

/// Named weights (first guesses).
struct ClipWeights: Equatable, Sendable {
    var sharpness = 0.15
    var exposure = 0.10
    var aesthetics = 0.15
    var steadiness = 0.15
    var subject = 0.20
    /// Laughter, cheering, applause (full), speech and music (part).
    var sound = 0.15
    /// Loudness peaks (relative to the clip's own quiet level).
    var loudness = 0.05
    /// Added for a smooth pan (steady motion without shake).
    var panBonus = 0.05
    /// Taken off for wind noise and for silence (weak negatives).
    var windPenalty = 0.08
    var silencePenalty = 0.04
    /// Taken off for wild shake beyond `wildShake`.
    var wildShakePenalty = 0.15
    var wildShake = 0.6
}

/// Per-step signals and the combined score of one video.
struct ClipTimeline: Hashable, Sendable {
    /// Seconds per step.
    var step: Double
    var duration: Double
    /// Combined score per step (0...1).
    var score: [Double]
    /// Camera shake (0...1) and smooth pan (0...1) per step.
    var shake: [Double]
    var pan: [Double]
    /// Whether motion was measured at all.
    var motionMeasured: Bool
    /// Sound class confidence per step (empty: not classified).
    var sounds: [ClipSoundClass: [Double]]
    /// Loudness per step relative to the clip's quiet level (0...1; empty: no sound).
    var loudness: [Double]
    /// Fine loudness (relative, 0...1) per `fineWindow` seconds, for placing cuts between words.
    var fineLoudness: [Double]
    var fineWindow: Double
    var sceneCuts: [Double]
    /// The frame nearest to each step (index into the analysis' frames; -1: none).
    var frameIndex: [Int]

    var count: Int { score.count }

    func time(_ index: Int) -> Double { Double(index) * step }

    func index(_ time: Double) -> Int {
        guard count > 0 else { return 0 }
        return min(count - 1, max(0, Int(saturating: (time / step).rounded(.down))))
    }

    /// Speech confidence at a time (0 when not classified).
    func speech(at time: Double) -> Double {
        guard let list = sounds[.speech], !list.isEmpty else { return 0 }
        return list[min(list.count - 1, max(0, Int(saturating: (time / step).rounded(.down))))]
    }

    /// Relative loudness at a time, averaged over ±0.1 s (0 when no sound).
    func quietCost(at time: Double) -> Double {
        guard !fineLoudness.isEmpty, fineWindow > 0, time.isFinite else { return 0 }
        // A tiny window makes this huge; -2 and count + 1 keep the "outside the clip" answer below.
        let centre = Int.clamped((time / fineWindow).rounded(.down), to: -2...(fineLoudness.count + 1))
        let lo = max(0, centre - 1)
        let hi = min(fineLoudness.count - 1, centre + 1)
        guard lo <= hi else { return 0 }
        let slice = fineLoudness[lo...hi]
        return slice.reduce(0, +) / Double(slice.count)
    }
}

enum ClipScoring {
    /// Seconds per timeline step.
    static let step = 0.5
    /// Motion deviation from the local trend (fraction of the frame per second) that counts as full shake.
    static let fullShake = 0.4
    /// Motion speed that counts as a full pan (fraction of the frame per second).
    static let fullPan = 0.15
    /// Faster than this is a whip, not a pan: counts as shake.
    static let whipSpeed = 0.9

    /// Pocket or lens-cap footage: almost black, or no detail at all.
    static func isPocket(_ frame: ClipFrame) -> Bool {
        frame.meanLuma < 0.04 || frame.sharpness < 1e-4
    }

    /// Shake and pan per frame from the measured motion: shake is the motion's distance from its own
    /// local trend (mean of the frames within ±`radius` seconds), a pan is a steady trend without shake.
    static func shakeAndPan(_ frames: [ClipFrame], radius: Double = 1.0) -> (shake: [Double], pan: [Double], measured: Bool) {
        var shake = [Double](repeating: 0, count: frames.count)
        var pan = [Double](repeating: 0, count: frames.count)
        var measured = false
        for (index, frame) in frames.enumerated() {
            guard let x = frame.motionX, let y = frame.motionY else { continue }
            measured = true
            var sx = 0.0, sy = 0.0, n = 0.0
            for other in frames where abs(other.time - frame.time) <= radius + 1e-9 {
                guard let ox = other.motionX, let oy = other.motionY else { continue }
                sx += ox
                sy += oy
                n += 1
            }
            let tx = n > 0 ? sx / n : x
            let ty = n > 0 ? sy / n : y
            let deviation = ((x - tx) * (x - tx) + (y - ty) * (y - ty)).squareRoot()
            let speed = (x * x + y * y).squareRoot()
            var s = min(1, deviation / fullShake)
            if speed > whipSpeed { s = max(s, min(1, (speed - whipSpeed) / whipSpeed)) }
            shake[index] = s
            let trend = (tx * tx + ty * ty).squareRoot()
            pan[index] = min(1, trend / fullPan) * (1 - s) * (speed > whipSpeed ? 0 : 1)
        }
        return (shake, pan, measured)
    }

    /// Relative loudness over `range` dB above the clip's quiet level (10th percentile), 0...1.
    static func relativeLoudness(_ levels: [Double], range: Double = 30) -> [Double] {
        BestVideo.relativeLoudness(levels, range: range)
    }

    /// The people / subject part of the score (0...1) of one frame.
    static func subjectValue(_ frame: ClipFrame) -> Double {
        if frame.faces > 0 {
            let faces = Double(frame.faces)
            let size = min(1, frame.largestFace / 0.15)
            return min(1, 0.55 + 0.15 * size + 0.15 * Double(frame.eyesOpen) / faces + 0.15 * Double(frame.smiling) / faces)
        }
        if frame.bodies > 0 { return 0.45 }
        if frame.animal >= 0.5 { return 0.6 + 0.3 * min(1, (frame.animal - 0.5) / 0.5) }
        switch frame.kind {
        case .landscape?, .plant?, .architecture?: return 0.4
        case .object?: return 0.35
        default: return 0.3
        }
    }

    /// The timeline of an analysis: every signal on a `step` grid, and the combined score.
    static func timeline(_ analysis: ClipAnalysis, weights: ClipWeights = ClipWeights(), step: Double = ClipScoring.step) -> ClipTimeline {
        // A damaged file can report NaN, infinity or an absurd length; no real clip runs longer than a day.
        let duration = analysis.duration.isFinite ? min(Double(VideoSeconds.maximum), max(0, analysis.duration)) : 0
        let count = Int.clamped((duration / step).rounded(.up), to: 1...(VideoSeconds.maximum * 4))
        let frames = analysis.frames
        let (frameShake, framePan, measured) = shakeAndPan(frames)

        // Nearest frame per step.
        var frameIndex = [Int](repeating: -1, count: count)
        if !frames.isEmpty {
            var cursor = 0
            for index in 0..<count {
                let t = (Double(index) + 0.5) * step
                while cursor + 1 < frames.count && abs(frames[cursor + 1].time - t) <= abs(frames[cursor].time - t) {
                    cursor += 1
                }
                frameIndex[index] = cursor
            }
        }

        // Sharpness relative to the clip's own sharp frames (90th percentile).
        let sortedSharpness = frames.map(\.sharpness).sorted()
        let sharpReference = sortedSharpness.isEmpty ? 1 : max(1e-6, sortedSharpness[min(sortedSharpness.count - 1, Int(Double(sortedSharpness.count) * 0.9))])

        // Sound classes per step: the strongest moment whose window covers the step centre (±0.5 s).
        var sounds: [ClipSoundClass: [Double]] = [:]
        if analysis.soundClassified && !analysis.audio.isEmpty {
            for kind in ClipSoundClass.allCases { sounds[kind] = [Double](repeating: 0, count: count) }
            for moment in analysis.audio {
                let lo = Int.clamped(((moment.time - 0.5) / step).rounded(.down), to: 0...count)
                let hi = min(count - 1, Int.clamped(((moment.time + 0.5) / step).rounded(.down), to: -1...count))
                guard lo <= hi else { continue }
                for index in lo...hi {
                    sounds[.laughter]![index] = max(sounds[.laughter]![index], moment.laughter)
                    sounds[.speech]![index] = max(sounds[.speech]![index], moment.speech)
                    sounds[.cheering]![index] = max(sounds[.cheering]![index], moment.cheering)
                    sounds[.applause]![index] = max(sounds[.applause]![index], moment.applause)
                    sounds[.music]![index] = max(sounds[.music]![index], moment.music)
                    sounds[.wind]![index] = max(sounds[.wind]![index], moment.wind)
                }
            }
        }

        // Loudness: relative per fine window, then per step; silence from absolute level.
        let fine = analysis.loudness.isEmpty ? [] : relativeLoudness(analysis.loudness)
        var loudness: [Double] = []
        var silent = [Bool](repeating: false, count: count)
        if !fine.isEmpty && analysis.loudnessWindow > 0 {
            loudness = (0..<count).map { index in
                let lo = Int.clamped((Double(index) * step / analysis.loudnessWindow).rounded(.down), to: 0...fine.count)
                let hi = Int.clamped((Double(index + 1) * step / analysis.loudnessWindow).rounded(.down), to: 0...fine.count)
                let a = min(lo, fine.count - 1), b = min(max(lo + 1, hi), fine.count)
                guard a < b else { return 0 }
                let slice = fine[a..<b]
                return slice.reduce(0, +) / Double(slice.count)
            }
            for index in 0..<count {
                let lo = Int.clamped((Double(index) * step / analysis.loudnessWindow).rounded(.down), to: 0...analysis.loudness.count)
                let hi = Int.clamped((Double(index + 1) * step / analysis.loudnessWindow).rounded(.down), to: 0...analysis.loudness.count)
                let a = min(lo, analysis.loudness.count - 1), b = min(max(lo + 1, hi), analysis.loudness.count)
                guard a < b else { continue }
                silent[index] = analysis.loudness[a..<b].allSatisfy { $0 < -55 }
            }
        }

        var shake = [Double](repeating: 0, count: count)
        var pan = [Double](repeating: 0, count: count)
        var raw = [Double](repeating: 0, count: count)
        for index in 0..<count {
            let fi = frameIndex[index]
            guard fi >= 0 else { continue }
            let frame = frames[fi]
            shake[index] = frameShake[fi]
            pan[index] = framePan[fi]
            if isPocket(frame) { raw[index] = 0; continue }
            var parts: [(weight: Double, value: Double)] = []
            parts.append((weights.sharpness, min(1, frame.sharpness / sharpReference)))
            let darkness: Double = frame.meanLuma < 0.08 ? 0 : (frame.meanLuma < 0.18 ? (frame.meanLuma - 0.08) / 0.1 : 1)
            parts.append((weights.exposure, max(0, 1 - frame.clipped * 2) * darkness))
            if let aesthetics = frame.aesthetics { parts.append((weights.aesthetics, min(1, max(0, (aesthetics + 1) / 2)))) }
            if measured { parts.append((weights.steadiness, 1 - shake[index])) }
            parts.append((weights.subject, subjectValue(frame)))
            if !sounds.isEmpty {
                let lively = max(sounds[.laughter]![index], sounds[.cheering]![index], sounds[.applause]![index])
                let value = min(1, lively + 0.5 * sounds[.speech]![index] + 0.4 * sounds[.music]![index])
                parts.append((weights.sound, value))
            }
            if !loudness.isEmpty { parts.append((weights.loudness, loudness[index])) }
            let total = parts.reduce(0) { $0 + $1.weight }
            var value = total > 0 ? parts.reduce(0) { $0 + $1.weight * $1.value } / total : 0
            value += weights.panBonus * pan[index]
            if !sounds.isEmpty { value -= weights.windPenalty * sounds[.wind]![index] }
            if silent[index] { value -= weights.silencePenalty }
            if shake[index] > weights.wildShake {
                value -= weights.wildShakePenalty * (shake[index] - weights.wildShake) / max(1e-6, 1 - weights.wildShake)
            }
            raw[index] = min(1, max(0, value))
        }
        let score = BestVideo.smooth(raw, radius: 1)
        return ClipTimeline(step: step, duration: duration, score: score, shake: shake, pan: pan, motionMeasured: measured,
                            sounds: sounds, loudness: loudness, fineLoudness: fine, fineWindow: analysis.loudnessWindow,
                            sceneCuts: analysis.sceneCuts.sorted(), frameIndex: frameIndex)
    }
}

// MARK: - Windows

struct ClipFinderOptions: Equatable, Sendable {
    /// Clip length, seconds.
    var minLength = 6.0
    var maxLength = 20.0
    /// Most clips (nil: from the video's length, see `defaultCount`).
    var maxCount: Int?
    /// Seconds kept free between two suggestions before their ends are moved.
    var gap = 2.0
    /// A boundary is never closer than this to a scene change.
    var sceneMargin = 0.3
    /// How far a boundary may move to get out of a word, seconds.
    var speechSearch = 1.5
    /// Speech at least this confident means "someone is talking here".
    var speechThreshold = 0.5
    /// Suggestions must average at least this score (0...1) ...
    var minimumScore = 0.3
    /// ... and, after the first, at least this share of the first one's score.
    var relativeKeep = 0.7

    /// 1 clip per started 40 s, at most 8.
    static func defaultCount(duration: Double) -> Int {
        Int.clamped(duration / 40, to: 0...7) + 1
    }
}

/// What a suggested clip shows (for its reason and for taste learning).
struct ClipFacts: Hashable, Sendable {
    var duration: Double = 0
    /// Most clear faces (else bodies) seen together; 0 when the clip is not of people.
    var people = 0
    var isPeople = false
    var smiling = false
    var animalName: String?
    var isAnimal = false
    var kind: SubjectKind?
    var kindNoun: String?
    var laughter = false
    var cheering = false
    var applause = false
    var speech = false
    var music = false
    var wind = false
    var steady = false
    var smoothPan = false
    var shaky = false
    var dark = false
    var wellComposed = false
    var loudPeak = false
}

struct ClipSuggestion: Identifiable, Hashable, Sendable {
    /// Stable within one analysis: the order found (1 = best).
    var id: Int
    var range: VideoTimeRange
    /// Mean timeline score inside the range (0...1).
    var score: Double
    var facts: ClipFacts
    var reason: String
}

enum ClipWindows {
    /// The best window of `minSteps`...`maxSteps` steps not touching `blocked`: the largest sum of
    /// (score − bar), so a window grows while the video stays better than usual and stops when it gets
    /// worse. Ties: the earlier, then the shorter window.
    static func bestWindow(_ score: [Double], bar: Double, minSteps: Int, maxSteps: Int, blocked: [Bool]) -> (start: Int, length: Int, gain: Double, mean: Double)? {
        let n = score.count
        guard n > 0, minSteps > 0 else { return nil }
        var prefix = [0.0]
        var blockedPrefix = [0]
        for index in 0..<n {
            prefix.append(prefix[index] + score[index])
            blockedPrefix.append(blockedPrefix[index] + ((index < blocked.count && blocked[index]) ? 1 : 0))
        }
        let lo = min(minSteps, n)
        let hi = min(max(lo, maxSteps), n)
        var best: (start: Int, length: Int, gain: Double, mean: Double)?
        for length in lo...hi {
            for start in 0...(n - length) where blockedPrefix[start + length] - blockedPrefix[start] == 0 {
                let sum = prefix[start + length] - prefix[start]
                let gain = sum - bar * Double(length)
                if best == nil || gain > best!.gain + 1e-9 {
                    best = (start, length, gain, sum / Double(length))
                }
            }
        }
        return best
    }

    /// The bar a highlight must beat: halfway between the clip's low (10th percentile) and high (90th
    /// percentile) scores. Ordinary footage then counts against a window, so a window never bridges two
    /// moments over a long ordinary stretch, and a highlight that fills most of the video still counts.
    static func bar(_ score: [Double]) -> Double {
        guard !score.isEmpty else { return 0 }
        let sorted = score.sorted()
        let low = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.1))]
        let high = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
        return (low + high) / 2
    }

    /// Up to N non-overlapping windows, best first: each must gain over the clip's bar (or, for the first,
    /// simply be the best `minLength` stretch when the video is the same all the way through)
    /// and average at least `minimumScore`. Ranges in seconds, before snapping.
    static func select(_ timeline: ClipTimeline, options: ClipFinderOptions) -> [(range: VideoTimeRange, mean: Double)] {
        let step = timeline.step
        let n = timeline.count
        guard n > 0, timeline.duration >= options.minLength else { return [] }
        let minSteps = max(1, Int((options.minLength / step).rounded(.up)))
        let maxSteps = max(minSteps, Int((options.maxLength / step).rounded(.down)))
        let gapSteps = max(0, Int((options.gap / step).rounded(.up)))
        let count = options.maxCount ?? ClipFinderOptions.defaultCount(duration: timeline.duration)
        let level = bar(timeline.score)
        var blocked = [Bool](repeating: false, count: n)
        var found: [(range: VideoTimeRange, mean: Double)] = []
        while found.count < count {
            guard let window = bestWindow(timeline.score, bar: level, minSteps: minSteps, maxSteps: maxSteps, blocked: blocked) else { break }
            let floor = max(options.minimumScore, (found.first?.mean ?? 0) * options.relativeKeep)
            let acceptable = window.mean >= floor && (window.gain > 1e-9 || found.isEmpty)
            guard acceptable else { break }
            // An even clip (no gain anywhere): one window of the shortest length.
            var start = window.start
            var length = window.length
            if window.gain <= 1e-9 {
                guard let even = bestWindow(timeline.score, bar: level, minSteps: minSteps, maxSteps: minSteps, blocked: blocked) else { break }
                start = even.start
                length = even.length
            }
            let range = VideoTimeRange(start: Double(start) * step, end: min(timeline.duration, Double(start + length) * step))
            let mean = timeline.score[start..<(start + length)].reduce(0, +) / Double(length)
            found.append((range, mean))
            let lo = max(0, start - gapSteps)
            let hi = min(n, start + length + gapSteps)
            for index in lo..<hi { blocked[index] = true }
            if window.gain <= 1e-9 { break }
        }
        return found
    }

    // MARK: Snapping

    /// Whether `t` is inside a word: speech heard there.
    static func inSpeech(_ t: Double, timeline: ClipTimeline, options: ClipFinderOptions) -> Bool {
        timeline.speech(at: t) >= options.speechThreshold
    }

    /// The nearest scene change closer than `margin` to `t`, if any.
    static func nearCut(_ t: Double, cuts: [Double], margin: Double) -> Double? {
        cuts.filter { abs($0 - t) < margin - 1e-9 }.min { abs($0 - t) < abs($1 - t) }
    }

    /// Moves a boundary out of a scene change's margin: a start goes just after the change, an end just
    /// before it (the clip never shows a flash of the other scene). Moved boundaries are rounded to the
    /// millisecond away from the change, so rounding never brings them back inside the margin.
    static func clearOfCuts(_ t: Double, isStart: Bool, cuts: [Double], margin: Double, duration: Double) -> Double {
        var value = t
        // Two cuts closer together than the margin: repeat a few times.
        for _ in 0..<4 {
            guard let cut = nearCut(value, cuts: cuts, margin: margin) else { break }
            value = isStart ? ceil3(cut + margin) : floor3(cut - margin)
        }
        return min(duration, max(0, value))
    }

    /// Millisecond rounding up / down (ignoring floating-point dust below a microsecond).
    static func ceil3(_ value: Double) -> Double { ((value * 1000) - 1e-6).rounded(.up) / 1000 }
    static func floor3(_ value: Double) -> Double { ((value * 1000) + 1e-6).rounded(.down) / 1000 }

    /// Moves a boundary that falls in speech to the quietest moment within `speechSearch` seconds
    /// (preferring moments without speech and close to where it was), never across a scene change,
    /// keeping the clip's length within `minLength * 0.8 ... maxLength + speechSearch`. Boundaries outside
    /// speech stay.
    static func snapOutOfSpeech(_ t: Double, isStart: Bool, other: Double, timeline: ClipTimeline,
                                options: ClipFinderOptions) -> Double {
        guard inSpeech(t, timeline: timeline, options: options) else { return t }
        let fine = timeline.fineWindow > 0 ? timeline.fineWindow : 0.1
        let minLength = options.minLength * 0.8
        let maxLength = options.maxLength + options.speechSearch
        var best = t
        var bestCost = Double.greatestFiniteMagnitude
        var offset = -options.speechSearch
        while offset <= options.speechSearch + 1e-9 {
            let candidate = t + offset
            offset += fine
            guard candidate >= 0, candidate <= timeline.duration else { continue }
            // Never across a scene change (that would bring in a moment of the other scene).
            guard !timeline.sceneCuts.contains(where: { ($0 - t) * ($0 - candidate) < 0 }) else { continue }
            let length = isStart ? other - candidate : candidate - other
            guard length >= minLength - 1e-9, length <= maxLength + 1e-9 else { continue }
            let speech = timeline.speech(at: candidate)
            let cost = timeline.quietCost(at: candidate) + (speech >= options.speechThreshold ? 1 : 0) + 0.5 * speech
                + 0.15 * abs(candidate - t) / max(0.1, options.speechSearch)
            if cost < bestCost - 1e-9 {
                bestCost = cost
                best = candidate
            }
        }
        return best
    }

    /// Both ends: out of words, rounded to the millisecond, then clear of scene changes.
    static func snap(_ range: VideoTimeRange, timeline: ClipTimeline, options: ClipFinderOptions) -> VideoTimeRange {
        var start = range.start
        var end = range.end
        if start > 0 { start = snapOutOfSpeech(start, isStart: true, other: end, timeline: timeline, options: options) }
        if end < timeline.duration { end = snapOutOfSpeech(end, isStart: false, other: start, timeline: timeline, options: options) }
        start = clearOfCuts(round3(start), isStart: true, cuts: timeline.sceneCuts, margin: options.sceneMargin, duration: timeline.duration)
        end = clearOfCuts(min(timeline.duration, round3(end)), isStart: false, cuts: timeline.sceneCuts, margin: options.sceneMargin,
                          duration: timeline.duration)
        return VideoTimeRange(start: start, end: max(start, end))
    }

    /// In time order, a later clip never starts before the earlier one ends (after snapping), and is
    /// dropped when that leaves it shorter than `minLength * 0.6`.
    static func removeOverlaps(_ ranges: [VideoTimeRange], cuts: [Double], options: ClipFinderOptions, duration: Double) -> [Int: VideoTimeRange] {
        let order = ranges.indices.sorted { ranges[$0].start < ranges[$1].start }
        var result: [Int: VideoTimeRange] = [:]
        var lastEnd = -Double.greatestFiniteMagnitude
        for index in order {
            var range = ranges[index]
            if range.start < lastEnd {
                range.start = clearOfCuts(lastEnd, isStart: true, cuts: cuts, margin: options.sceneMargin, duration: duration)
            }
            guard range.duration >= options.minLength * 0.6 else { continue }
            result[index] = range
            lastEnd = range.end
        }
        return result
    }

    static func round3(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

    // MARK: Facts

    /// What the frames and sounds inside `range` show.
    static func facts(_ range: VideoTimeRange, timeline: ClipTimeline, analysis: ClipAnalysis) -> ClipFacts {
        var facts = ClipFacts(duration: range.duration)
        let frames = analysis.frames.filter { $0.time >= range.start - 1e-9 && $0.time <= range.end + 1e-9 }
        let lo = timeline.index(range.start)
        let hi = max(lo, min(timeline.count - 1, timeline.index(max(range.start, range.end - 1e-6))))
        let steps = Array(lo...hi)
        func mean(_ values: [Double]) -> Double {
            let picked = steps.compactMap { $0 < values.count ? values[$0] : nil }
            return picked.isEmpty ? 0 : picked.reduce(0, +) / Double(picked.count)
        }
        func share(_ values: [Double], above threshold: Double) -> Double {
            let picked = steps.compactMap { $0 < values.count ? values[$0] : nil }
            return picked.isEmpty ? 0 : Double(picked.filter { $0 >= threshold }.count) / Double(picked.count)
        }
        if !frames.isEmpty {
            let count = Double(frames.count)
            let faceFrames = frames.filter { $0.faces > 0 }
            let bodyFrames = frames.filter { $0.bodies > 0 }
            let peopleShare = Double(frames.filter { $0.faces > 0 || $0.bodies > 0 }.count) / count
            facts.isPeople = peopleShare >= 0.4
            if facts.isPeople {
                facts.people = faceFrames.map(\.faces).max() ?? bodyFrames.map(\.bodies).max() ?? 0
                if facts.people == 0 { facts.people = bodyFrames.map(\.bodies).max() ?? 1 }
                facts.smiling = !faceFrames.isEmpty && Double(faceFrames.filter { $0.smiling > 0 }.count) / Double(faceFrames.count) >= 0.3
            }
            let animalFrames = frames.filter { $0.animal >= 0.5 }
            if !facts.isPeople && Double(animalFrames.count) / count >= 0.4 {
                facts.isAnimal = true
                var names: [String: Int] = [:]
                for frame in animalFrames { if let name = frame.animalName { names[name, default: 0] += 1 } }
                facts.animalName = names.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
            }
            var kinds: [SubjectKind: Int] = [:]
            for frame in frames { if let kind = frame.kind, kind != .unknown { kinds[kind, default: 0] += 1 } }
            if let top = kinds.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key.rawValue > $1.key.rawValue }),
               Double(top.value) / Double(max(1, frames.filter { $0.kind != nil }.count)) >= 0.5 {
                facts.kind = top.key
                if top.key == .plant {
                    let nouns = frames.compactMap(\.kindNoun)
                    facts.kindNoun = nouns.filter { $0 == "flower" }.count * 2 >= max(1, nouns.count) && !nouns.isEmpty ? "flower" : "plant"
                }
            }
            if !facts.isPeople && facts.kind == .person { facts.kind = nil }
            if facts.isAnimal && facts.kind != .animal { facts.kind = .animal }
            let luma = frames.map(\.meanLuma).reduce(0, +) / count
            facts.dark = luma < 0.12
            let aesthetics = frames.compactMap(\.aesthetics)
            facts.wellComposed = !aesthetics.isEmpty && aesthetics.reduce(0, +) / Double(aesthetics.count) >= 0.3
        }
        if timeline.motionMeasured {
            let shake = mean(timeline.shake)
            let pan = mean(timeline.pan)
            facts.shaky = shake > 0.45
            facts.steady = shake < 0.2 && pan < 0.4
            facts.smoothPan = !facts.shaky && pan >= 0.4
        }
        if !timeline.sounds.isEmpty {
            facts.laughter = share(timeline.sounds[.laughter] ?? [], above: 0.5) >= 0.1
            facts.cheering = share(timeline.sounds[.cheering] ?? [], above: 0.5) >= 0.1
            facts.applause = share(timeline.sounds[.applause] ?? [], above: 0.5) >= 0.1
            facts.speech = share(timeline.sounds[.speech] ?? [], above: 0.5) >= 0.25
            facts.music = share(timeline.sounds[.music] ?? [], above: 0.5) >= 0.3
            facts.wind = share(timeline.sounds[.wind] ?? [], above: 0.5) >= 0.3
        }
        if !timeline.loudness.isEmpty {
            facts.loudPeak = steps.contains { $0 < timeline.loudness.count && timeline.loudness[$0] >= 0.7 }
        }
        return facts
    }

    // MARK: Everything

    /// The suggestions for an analysed video: windows, snapped, without overlaps, with facts and reasons,
    /// best first.
    static func suggestions(_ analysis: ClipAnalysis, options: ClipFinderOptions = ClipFinderOptions(),
                            weights: ClipWeights = ClipWeights()) -> (timeline: ClipTimeline, suggestions: [ClipSuggestion]) {
        let timeline = ClipScoring.timeline(analysis, weights: weights)
        return (timeline, suggestions(timeline: timeline, analysis: analysis, options: options))
    }

    static func suggestions(timeline: ClipTimeline, analysis: ClipAnalysis, options: ClipFinderOptions) -> [ClipSuggestion] {
        let picked = select(timeline, options: options)
        let snapped = picked.map { snap($0.range, timeline: timeline, options: options) }
        let kept = removeOverlaps(snapped, cuts: timeline.sceneCuts, options: options, duration: timeline.duration)
        var result: [ClipSuggestion] = []
        for index in picked.indices {
            guard let range = kept[index] else { continue }
            let measured = ClipWindows.facts(range, timeline: timeline, analysis: analysis)
            result.append(ClipSuggestion(id: result.count + 1, range: range, score: ClipWindows.mean(timeline, range),
                                         facts: measured, reason: ClipReasonText.reason(measured)))
        }
        return result
    }

    /// Mean score of the steps inside a range.
    static func mean(_ timeline: ClipTimeline, _ range: VideoTimeRange) -> Double {
        guard timeline.count > 0 else { return 0 }
        let lo = timeline.index(range.start)
        let hi = max(lo, timeline.index(max(range.start, range.end - 1e-6)))
        let slice = timeline.score[lo...hi]
        return slice.reduce(0, +) / Double(slice.count)
    }
}

// MARK: - For other features

/// The suggested highlight windows of an analysed video, for other features (for example story
/// editing) that build on the clip finder. Get the analysis from `ClipCache.shared.analysis(forKey:)`
/// (key: `BestVideoItem.cacheKey`) or `ClipAnalyzer().analyze(_:progress:)`.
protocol ClipHighlightProviding: Sendable {
    /// Best first, non-overlapping, snapped out of words and clear of scene changes.
    func highlights(for analysis: ClipAnalysis, maxCount: Int?) -> [ClipSuggestion]
}

/// The clip finder's own highlights.
struct ClipHighlights: ClipHighlightProviding {
    var options = ClipFinderOptions()
    var weights = ClipWeights()

    func highlights(for analysis: ClipAnalysis, maxCount: Int?) -> [ClipSuggestion] {
        var options = self.options
        if let maxCount { options.maxCount = max(1, maxCount) }
        return ClipWindows.suggestions(analysis, options: options, weights: weights).suggestions
    }
}

// MARK: - Reasons

enum ClipReasonText {
    static func number(_ n: Int) -> String {
        let words = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        return n < words.count ? words[n] : String(n)
    }

    static func capitalised(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// "Two people laughing, steady camera." One or two plain sentences. Faces, eyes and smiles are only
    /// ever mentioned for people.
    static func reason(_ facts: ClipFacts) -> String {
        var subject: String?
        var usedSound: Set<String> = []
        if facts.isPeople {
            let who: String
            switch facts.people {
            case ...1: who = "a person"
            case 2...10: who = number(facts.people) + " people"
            default: who = "a group of people"
            }
            if facts.laughter {
                subject = who + " laughing"
                usedSound.insert("laughter")
            } else if facts.cheering {
                subject = who + " cheering"
                usedSound.insert("cheering")
            } else if facts.smiling {
                subject = who + " smiling"
            } else if facts.speech {
                subject = who + " talking"
                usedSound.insert("speech")
            } else {
                subject = who + " in the frame"
            }
        } else if facts.isAnimal {
            subject = facts.animalName.map { "a " + $0 } ?? "an animal"
        } else if let kind = facts.kind {
            switch kind {
            case .landscape: subject = "a landscape"
            case .plant: subject = "a " + (facts.kindNoun ?? "plant")
            case .architecture: subject = "buildings and streets"
            case .animal: subject = "an animal"
            case .object: subject = "a close subject"
            case .person, .unknown: subject = nil
            }
        }
        if subject == nil {
            if facts.laughter { subject = "laughter"; usedSound.insert("laughter") }
            else if facts.cheering { subject = "cheering"; usedSound.insert("cheering") }
            else if facts.applause { subject = "applause"; usedSound.insert("applause") }
            else if facts.music { subject = "music"; usedSound.insert("music") }
        }

        var camera: String?
        if facts.smoothPan { camera = "smooth pan" }
        else if facts.steady { camera = "steady camera" }

        var first: String
        if let subject {
            first = capitalised(subject)
            if let camera { first += ", " + camera }
        } else if let camera {
            first = facts.wellComposed ? "Well composed, " + camera : capitalised(camera)
        } else if facts.wellComposed {
            first = "Well composed"
        } else if facts.loudPeak {
            first = "The liveliest moment"
        } else {
            first = "The best-looking stretch"
        }
        first += "."

        var extras: [String] = []
        if facts.isPeople || facts.isAnimal || facts.kind != nil {
            if facts.laughter && !usedSound.contains("laughter") { extras.append("laughter") }
            if facts.cheering && !usedSound.contains("cheering") { extras.append("cheering") }
        }
        if facts.applause && !usedSound.contains("applause") { extras.append("applause") }
        if facts.music && !usedSound.contains("music") { extras.append("music") }
        var second: String?
        if !extras.isEmpty {
            let list = extras.count == 1 ? extras[0] : extras.dropLast().joined(separator: ", ") + " and " + extras.last!
            second = "You can hear " + list + "."
        } else if facts.shaky {
            second = "A bit shaky."
        } else if facts.dark {
            second = "Dark in places."
        } else if facts.wind {
            second = "Some wind noise."
        } else if facts.wellComposed && subject != nil {
            second = "Well composed."
        }
        return second.map { first + " " + $0 } ?? first
    }
}

// MARK: - Pacing (heat and Low Power Mode)

/// How hard the analysis may work: thermal state 0 nominal ... 3 critical, Low Power Mode.
struct ClipPacing: Equatable, Sendable {
    /// Seconds between measured frames.
    var interval: Double
    /// Classify the subject kind every this many frames.
    var classifyEvery: Int
    var aesthetics: Bool
    /// Rest after each frame, seconds.
    var pause: Double

    /// Frames every 0.5 s up to 2 min, 1 s up to 10 min, then at most 600 frames; Low Power Mode doubles
    /// the interval and skips aesthetics; a hot device rests between frames (and, when critical, measures
    /// at a third of the rate).
    static func plan(duration: Double, thermal: Int, lowPower: Bool) -> ClipPacing {
        var interval: Double
        if duration <= 120 { interval = 0.5 } else if duration <= 600 { interval = 1 } else { interval = duration / 600 }
        var pacing = ClipPacing(interval: interval, classifyEvery: 4, aesthetics: true, pause: 0)
        if lowPower {
            pacing.interval *= 2
            pacing.aesthetics = false
            pacing.classifyEvery = 8
        }
        switch thermal {
        case 2:
            pacing.pause = 0.15
        case 3...:
            pacing.pause = 0.5
            pacing.interval *= 3
            pacing.aesthetics = false
        default:
            break
        }
        return pacing
    }

    /// Rest per frame for the current thermal state (re-checked during the analysis).
    static func pause(thermal: Int) -> Double {
        thermal >= 3 ? 0.5 : (thermal == 2 ? 0.15 : 0)
    }

    /// Frame times for an interval.
    static func times(duration: Double, interval: Double) -> [Double] {
        guard duration.isFinite, duration > 0, interval > 0 else { return [] }
        var times: [Double] = []
        var t = min(0.25, duration / 2)
        while t < duration {
            times.append(t)
            t += interval
        }
        return times
    }
}

// MARK: - Scene changes

enum ClipScenes {
    /// 32-bin brightness histogram, normalised to sum 1.
    static func histogram(_ pixels: [Float], bins: Int = 32) -> [Double] {
        guard !pixels.isEmpty, bins > 0 else { return [] }
        var counts = [Double](repeating: 0, count: bins)
        for value in pixels {
            let index = Int.clamped(Double(value) * Double(bins), to: 0...(bins - 1))
            counts[index] += 1
        }
        let total = Double(pixels.count)
        return counts.map { $0 / total }
    }

    /// L1 distance of two histograms (0...2).
    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        return zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) }
    }

    /// A hard cut between two frames: the brightness distribution changes a lot.
    static let cutDistance = 0.6

    static func isCut(_ a: [Double], _ b: [Double]) -> Bool {
        distance(a, b) >= cutDistance
    }

    /// Locates a cut between `lo` (looks like `left`) and `hi` (looks like `right`) to `precision`
    /// seconds by halving; `signature` gives a frame's histogram (nil: unreadable, stop).
    static func locate(lo: Double, hi: Double, left: [Double], right: [Double], precision: Double = 0.1,
                       signature: (Double) async -> [Double]?) async -> Double {
        var a = lo
        var b = hi
        var steps = 0
        while b - a > precision && steps < 8 {
            steps += 1
            let mid = (a + b) / 2
            guard let middle = await signature(mid) else { break }
            if distance(middle, left) <= distance(middle, right) { a = mid } else { b = mid }
        }
        return (a + b) / 2
    }
}

// MARK: - Taste

/// Turning "you moved the handles" and "not this one" into examples for the offline taste learning: only
/// features measured the same way for video frames and photos (Apple aesthetics, exposure, and, for
/// people, eyes open and smiles).
enum ClipTaste {
    static func features(_ range: VideoTimeRange, analysis: ClipAnalysis, isPeople: Bool) -> [String: Double] {
        let frames = analysis.frames.filter { $0.time >= range.start - 1e-9 && $0.time <= range.end + 1e-9 }
        guard !frames.isEmpty else { return [:] }
        var result: [String: Double] = [:]
        let count = Double(frames.count)
        let aesthetics = frames.compactMap(\.aesthetics)
        if !aesthetics.isEmpty { result[TasteFeature.appleAesthetics.rawValue] = aesthetics.reduce(0, +) / Double(aesthetics.count) }
        result[TasteFeature.exposure.rawValue] = frames.map { 1 - min(1, max(0, $0.clipped)) }.reduce(0, +) / count
        if isPeople {
            let faces = frames.filter { $0.faces > 0 }
            if !faces.isEmpty {
                let total = Double(faces.map(\.faces).reduce(0, +))
                result[TasteFeature.eyesOpen.rawValue] = Double(faces.map(\.eyesOpen).reduce(0, +)) / total
                result[TasteFeature.smiles.rawValue] = Double(faces.map(\.smiling).reduce(0, +)) / total
            }
        }
        return result
    }

    /// The kind an example is filed under.
    static func kind(_ facts: ClipFacts) -> SubjectKind {
        if facts.isPeople { return .person }
        if facts.isAnimal { return .animal }
        return facts.kind ?? .unknown
    }

    /// A handle move worth learning from: the chosen part differs from the suggestion by at least 1 s
    /// at either end.
    static func isMeaningfulChange(from suggested: VideoTimeRange, to chosen: VideoTimeRange) -> Bool {
        abs(suggested.start - chosen.start) >= 1 || abs(suggested.end - chosen.end) >= 1
    }

    /// The example, or nil when the two parts measure the same.
    static func example(kind: SubjectKind, decision: TasteDecision, chosen: [String: Double], passed: [String: Double],
                        scoreDifference: Double?) -> TasteExample? {
        let shared = Set(chosen.keys).intersection(passed.keys)
        guard !shared.isEmpty, shared.contains(where: { abs((chosen[$0] ?? 0) - (passed[$0] ?? 0)) > 1e-9 }) else { return nil }
        return TasteExample.pair(kind: kind, decision: decision, chosen: chosen, passed: passed, scoreDifference: scoreDifference)
    }
}

// MARK: - Copies

enum ClipCopyPlan {
    /// One copy to make.
    struct Piece: Hashable, Sendable {
        var range: VideoTimeRange
        /// Copy without re-encoding (the start moved back to a keyframe by `widenedBy`).
        var passthrough: Bool
        var widenedBy: Double
    }

    /// Passthrough when a keyframe lies at most `maxWiden` seconds before the start and no scene change
    /// lies between it and the start (that would show a flash of the other scene); otherwise an exact
    /// re-encoded copy.
    static func piece(_ range: VideoTimeRange, keyframes: [Double], cuts: [Double], maxWiden: Double = 2) -> Piece {
        let start = max(0, range.start)
        if let key = keyframes.filter({ $0 <= start + 1e-6 }).max(), start - key <= maxWiden + 1e-9,
           !cuts.contains(where: { $0 > key + 1e-6 && $0 <= start + 1e-6 }) {
            return Piece(range: VideoTimeRange(start: key, end: range.end), passthrough: true, widenedBy: max(0, start - key))
        }
        return Piece(range: VideoTimeRange(start: start, end: range.end), passthrough: false, widenedBy: 0)
    }

    /// "IMG_0042 clip 2 (0.12-0.24)": the file name of a copy (no characters Files or Photos refuse).
    static func title(name: String, index: Int, range: VideoTimeRange) -> String {
        "\(safe(name)) clip \(index) (\(clock(range.start, separator: "."))-\(clock(range.end, separator: ".")))"
    }

    static func reelTitle(name: String) -> String { "\(safe(name)) highlights" }

    static func safe(_ name: String) -> String {
        let cleaned = name.map { "/:\\?*\"<>|".contains($0) ? "-" : $0 }
        let text = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Video" : text
    }

    /// "1:05" (or "1.05" for file names).
    static func clock(_ seconds: Double, separator: String = ":") -> String {
        let total = max(0, Int(saturating: seconds.rounded()))
        return "\(total / 60)\(separator)\(String(format: "%02d", total % 60))"
    }

    /// The reel's segments in time order, never overlapping (a widened start never reaches back into the
    /// previous segment).
    static func reelSegments(_ pieces: [Piece]) -> [VideoTimeRange] {
        var result: [VideoTimeRange] = []
        for piece in pieces.sorted(by: { $0.range.start < $1.range.start }) {
            var range = piece.range
            if let last = result.last, range.start < last.end { range.start = last.end }
            if range.duration > 0.05 { result.append(range) }
        }
        return result
    }
}
