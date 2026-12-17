import Foundation

// Story Edit: strings the best parts of several videos into one short edit, on this device only.
//
// Pipeline (each step is a separate file; everything below the UI is pure and unit-tested except the
// AVFoundation / Speech / Foundation Models seams):
//   1. StoryTranscriber   – audio → words with times (on-device speech recognition only), cached per video.
//   2. StoryHighlights    – per-second picture/sound scores and highlight windows per video (a protocol,
//                           so the clip finder's scorer can replace the stand-in after both merge).
//   3. StoryCandidates    – sentences and highlight windows become candidate moments with ids.
//   4. StoryPlanner       – the built-in narrative (no model): opening → development → peak → closing.
//      StoryModelPlanner  – the same choice made by Apple's on-device language model, validated strictly;
//                           any failure falls back to the built-in narrative.
//   5. StoryComposer      – an AVMutableComposition that plays at once (no export to watch).
//   6. StoryFeedback      – Shorter / Longer / More talking / … edits, each a new version with Undo.
//   7. StoryExport        – a NEW HEVC video added to Photos (album "Story Edits"); originals never change.

/// One recognised word, in seconds from the start of its video.
struct StoryWord: Codable, Hashable, Sendable {
    var text: String
    var start: Double
    var end: Double
    /// 0...1 when the recogniser reports it.
    var confidence: Double?

    init(_ text: String, _ start: Double, _ end: Double, confidence: Double? = nil) {
        self.text = text
        self.start = start
        self.end = max(start, end)
        self.confidence = confidence
    }
}

/// What the sound track of a video holds (from Apple's on-device sound classifier and levels).
enum StorySoundNote: String, Codable, Hashable, Sendable {
    case speech
    /// Sound, but no speech found.
    case noSpeech
    /// Mostly music: not transcribed (lyrics would only add noise).
    case musicOnly
    /// Strong wind noise: transcribed, but words may be missing.
    case windy
    /// Very quiet throughout.
    case silent
    /// The video has no sound track.
    case noAudioTrack

    var label: String {
        switch self {
        case .speech: return "Speech"
        case .noSpeech: return "No speech found"
        case .musicOnly: return "Music only"
        case .windy: return "Windy: some words may be missing"
        case .silent: return "Silent"
        case .noAudioTrack: return "No sound track"
        }
    }
}

/// Shares (0...1) of the sound classifier's windows, and loudness.
struct StorySoundProfile: Codable, Hashable, Sendable {
    var speech = 0.0
    var music = 0.0
    var wind = 0.0
    /// Loudest 0.25 s window, dBFS (−160 when silent or unknown).
    var peakLevel = -160.0
    /// Whether the classifier ran (false: only levels were measured).
    var classified = false

    /// The note shown for the video and whether recognition should run.
    var note: StorySoundNote {
        if peakLevel < -55 { return .silent }
        guard classified else { return .speech }
        if music >= 0.5 && speech < 0.15 { return .musicOnly }
        if speech < 0.04 { return wind >= 0.4 ? .windy : .noSpeech }
        if wind >= 0.4 { return .windy }
        return .speech
    }

    /// Run the recogniser for this sound (music-only, silent and speech-free videos are skipped).
    var worthTranscribing: Bool {
        switch note {
        case .speech, .windy: return true
        case .noSpeech, .musicOnly, .silent, .noAudioTrack: return false
        }
    }
}

/// The transcript of one video. Stored in Application Support (text stays on this device).
struct StoryTranscript: Codable, Hashable, Sendable {
    static let currentVersion = 1

    var version = StoryTranscript.currentVersion
    /// The video's cache key (identity + modification time).
    var key: String
    /// BCP-47 language used ("en-US"); empty when nothing was recognised.
    var locale: String
    /// "SpeechAnalyzer" or "SFSpeechRecognizer (on-device)" or "none".
    var engine: String
    var duration: Double
    var words: [StoryWord]
    var sound: StorySoundProfile
    var note: StorySoundNote
    var created: Date

    var text: String { words.map(\.text).joined(separator: " ") }

    var meanConfidence: Double? {
        let values = words.compactMap(\.confidence)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

/// A video taking part in a story.
struct StoryVideo: Identifiable, Sendable {
    /// Stable within a story ("v0", "v1", … in time order) for compact model prompts.
    var id: String
    var item: BestVideoItem
    var duration: Double
    var date: Date?
    /// Display size after the track's transform (portrait videos are taller than wide).
    var displaySize: CGSize = .zero

    var isPortrait: Bool { displaySize.height > displaySize.width }
}

/// What the candidate moment mostly is.
enum StoryMomentKind: String, Codable, Hashable, Sendable {
    /// Someone speaking (cut at sentence boundaries).
    case speech
    /// A high-scoring stretch without speech ("B-roll").
    case action
}

/// A moment the planners may choose. `id` is unique within one story.
struct StoryCandidate: Identifiable, Hashable, Sendable {
    var id: Int
    var videoID: String
    var range: VideoTimeRange
    var kind: StoryMomentKind
    /// Transcript text inside the range (empty for action).
    var text: String
    /// 0...1: picture/sound interest, plus speech clarity for speech.
    var score: Double
    /// Short visual tags for prompts and reasons ("faces", "steady", "lively").
    var tags: [String] = []
    /// Absolute time of the moment (video date + start), for chronological order.
    var time: Date?
    /// Order key when dates are missing: video order then start time.
    var order: Double = 0

    var duration: Double { range.duration }
}

/// One chosen moment, in story order.
struct StoryItem: Hashable, Codable, Sendable, Identifiable {
    var candidateID: Int
    var videoID: String
    var range: VideoTimeRange
    var kind: StoryMomentKind
    var text: String
    /// One short line: why this moment is in the edit.
    var reason: String

    var id: Int { candidateID }
    var duration: Double { range.duration }

    init(_ candidate: StoryCandidate, reason: String) {
        candidateID = candidate.id
        videoID = candidate.videoID
        range = candidate.range
        kind = candidate.kind
        text = candidate.text
        self.reason = reason
    }
}

/// Who chose the moments.
enum StoryPlanSource: String, Codable, Hashable, Sendable {
    case onDeviceModel
    case builtIn
    case yourEdit

    var label: String {
        switch self {
        case .onDeviceModel: return "Chosen by Apple Intelligence on this device"
        case .builtIn: return "Chosen by the app's built-in story rules"
        case .yourEdit: return "Your changes"
        }
    }
}

/// An ordered edit.
struct StoryPlan: Hashable, Codable, Sendable {
    var items: [StoryItem]
    var summary: String
    var source: StoryPlanSource
    /// Moments removed by hand, with where they were (shown at the end of the list with Restore).
    var removed: [StoryRemovedMoment] = []

    var duration: Double { items.reduce(0) { $0 + $1.duration } }
}

/// A moment removed by hand.
struct StoryRemovedMoment: Hashable, Codable, Sendable, Identifiable {
    var item: StoryItem
    /// Its place in the list when it was removed.
    var index: Int

    var id: Int { item.candidateID }
}

/// Length targets.
enum StoryLength: Int, CaseIterable, Identifiable, Codable, Sendable {
    case short = 30
    case medium = 60
    case long = 120

    var id: Int { rawValue }
    var seconds: Double { Double(rawValue) }
    var label: String {
        switch self {
        case .short: return "30 s"
        case .medium: return "1 min"
        case .long: return "2 min"
        }
    }
}

/// Limits every plan must meet (from the model or not).
struct StoryLimits: Hashable, Sendable {
    var target: Double
    /// Shortest and longest single moment.
    var minItem: Double = 1.0
    var maxItem: Double = 25
    /// The edit may be this much longer than the target (sentences are never cut mid-way).
    var overshoot: Double = 1.25
    /// A plan shorter than this share of the target (when enough material exists) is refused.
    var undershoot: Double = 0.4
    var maxItems: Int = 24

    init(target: Double) {
        self.target = target
        maxItems = max(4, Int(saturating: target / 2.5))
    }

    var maxTotal: Double { target * overshoot }
}

/// Plain text helpers used across the feature.
enum StoryText {
    /// "0:41"
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(saturating: seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// "45 s", "6 min", "1 min 30 s"
    static func length(_ seconds: Double) -> String {
        let total = max(0, Int(saturating: seconds.rounded()))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60, rest = total % 60
        if total >= 600 || rest == 0 { return "\(Int(saturating: (seconds / 60).rounded())) min" }
        return "\(minutes) min \(rest) s"
    }

    /// Shortens to `limit` characters on a word boundary with an ellipsis.
    static func shorten(_ text: String, limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let cut = trimmed.prefix(limit)
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > limit / 2 {
            return String(cut[..<space]) + "\u{2026}"
        }
        return String(cut) + "\u{2026}"
    }

    /// Lowercased word tokens (letters and digits) for matching.
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Common English function words left out of keyword matching.
    static let stopWords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "so", "to", "of", "in", "on", "at", "for", "with", "is", "it", "its",
        "this", "that", "these", "those", "i", "you", "we", "they", "he", "she", "me", "my", "our", "your", "their",
        "be", "was", "were", "are", "am", "been", "do", "did", "does", "have", "has", "had", "just", "like", "oh",
        "okay", "ok", "yeah", "yes", "no", "not", "um", "uh", "there", "here", "what", "now", "then", "go", "going",
        "get", "got", "can", "will", "would", "could", "all", "up", "out", "about", "from", "as", "if", "really",
        "very", "look", "see", "let", "lets", "s", "t", "don", "im", "it's", "that's", "gonna", "wanna", "us", "him",
        "her", "them", "too", "some", "one", "how", "when", "where", "who", "why", "which", "more", "much", "into",
        "right", "well", "know", "think", "come", "came", "say", "said", "kind", "thing", "things", "something"
    ]
}
