import Foundation

// Results sync: the portable document one device writes and another reads. It carries only results
// (keep / reject marks with the time they were made, analysis scores, Best Photos picks and dates, and
// summaries of past culls), never a photo, a thumbnail, a place, a person, an album, a device, a card or a
// network name. Photos are named by `ResultsPhotoKey` (a one-way hash), so not even a file name leaves the
// device. Pure value types; the rules for combining two documents are in ResultsMerge.swift.

/// One device's results (or several devices' results merged). Versioned: a reader ignores a document from a
/// newer format it does not know, and ignores fields it does not know inside a document it can read.
struct ResultsDocument: Codable, Equatable, Sendable {
    /// Written into every document so a stray JSON file is never mistaken for one.
    static let formatName = "photo-super-app.results"
    static let currentVersion = 1

    var format: String = ResultsDocument.formatName
    var version: Int = ResultsDocument.currentVersion
    /// The random per-install ID of the device that wrote it (`ResultsInstallID`), never a device name.
    var device: String
    /// Keep / reject marks, by photo key.
    var decisions: [String: ResultsDecisionEntry] = [:]
    /// Analysis results, by `ResultsAnalysisEntry.slot(photo:detector:)`.
    var analyses: [String: ResultsAnalysisEntry] = [:]
    /// Best Photos days that finished, by day ("2026-12-20").
    var bestDays: [String: ResultsBestDayEntry] = [:]
    /// Past culls of Photos days and date ranges, by a hash of the cull's identity.
    var sessions: [String: ResultsSessionEntry] = [:]
    /// Which part of a device's results this is when sync wrote it (`ResultsSyncPart.rawValue`: "marks",
    /// "analysis-07"); nil in a merged document, a shared file and files from earlier builds. Lets a reader
    /// tell an empty marks document from an analysis shard.
    var part: String?

    init(device: String) {
        self.device = device
    }

    var isEmpty: Bool { decisions.isEmpty && analyses.isEmpty && bestDays.isEmpty && sessions.isEmpty }

    /// It carries the device's marks (a marks part, or a whole document from an earlier build or a shared
    /// file), as opposed to an analysis shard.
    var carriesMarks: Bool {
        if let part { return part == ResultsSyncPart.marks.rawValue }
        return !decisions.isEmpty || !bestDays.isEmpty || !sessions.isEmpty
    }

    /// A missing section reads as empty (a document written by a later version may leave one out).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        version = try c.decode(Int.self, forKey: .version)
        device = try c.decodeIfPresent(String.self, forKey: .device) ?? ""
        decisions = try c.decodeIfPresent([String: ResultsDecisionEntry].self, forKey: .decisions) ?? [:]
        analyses = try c.decodeIfPresent([String: ResultsAnalysisEntry].self, forKey: .analyses) ?? [:]
        bestDays = try c.decodeIfPresent([String: ResultsBestDayEntry].self, forKey: .bestDays) ?? [:]
        sessions = try c.decodeIfPresent([String: ResultsSessionEntry].self, forKey: .sessions) ?? [:]
        part = try? c.decodeIfPresent(String.self, forKey: .part)
    }
}

/// A keep / reject mark, or a clear ("undecided": the mark was taken back at `at`). `decision` is kept as text, so a mark a later version invents ("maybe") is carried
/// along unchanged instead of failing the whole document; only the marks this version knows are applied.
struct ResultsDecisionEntry: Codable, Hashable, Sendable {
    /// `CullDecision.rawValue`.
    var decision: String
    /// When it was made, milliseconds since 1970 (a hybrid clock: see `ResultsDecisionLedger`).
    var at: Int64
    /// Install ID of the device that made it.
    var by: String

    init(decision: String, at: Int64, by: String) {
        self.decision = decision
        self.at = at
        self.by = by
    }

    init(_ decision: CullDecision, at: Int64, by: String) {
        self.init(decision: decision.rawValue, at: at, by: by)
    }

    var known: CullDecision? { CullDecision(rawValue: decision) }
    /// Anything but a clear (an unknown later mark counts as explicit).
    var isExplicit: Bool { decision != CullDecision.undecided.rawValue }
    /// The mark was taken back (set to undecided, or Forget All Decisions) at `at`.
    var isClear: Bool { !isExplicit }
}

/// One photo's analysis as this app saves it (`FrameAnalysis`), carried as its JSON text so a result from a
/// later analysis version travels unchanged even when this version cannot read it.
struct ResultsAnalysisEntry: Codable, Hashable, Sendable {
    /// `FrameAnalysis.version` of the result: a newer algorithm wins a merge.
    var version: Int
    /// The subject detector that made it (`SubjectDetectorChoice.rawValue`), "" for Built-in.
    var detector: String
    var by: String
    /// The `FrameAnalysis` encoded as JSON with sorted keys (see `ResultsAnalysisCodec`).
    var json: String

    static func slot(photo: String, detector: String) -> String {
        detector.isEmpty ? photo : photo + "#" + detector
    }

    /// The photo key of a slot.
    static func photo(ofSlot slot: String) -> String {
        slot.split(separator: "#", maxSplits: 1).first.map(String.init) ?? slot
    }
}

/// A Best Photos day that finished on some device.
struct ResultsBestDayEntry: Codable, Hashable, Sendable {
    var ranAt: Int64
    var analysisVersion: Int
    var photoCount: Int
    /// The picks, best first: "P:" (photo) or "V:" (video) and the photo key.
    var picks: [String]
    var by: String
}

/// A past cull of a Photos day or date range (cards, albums and this app's Library stay on their device:
/// their names and identities are private, and their photos cannot be found from another device).
struct ResultsSessionEntry: Codable, Hashable, Sendable {
    /// "day" or "range".
    var kind: String
    /// First and last day ("2026-12-18", "2026-12-20"); equal for a day.
    var firstDay: String
    var lastDay: String
    var excludeFavorites: Bool
    var photoCount: Int
    var burstsToReview: Int?
    var analysisComplete: Bool
    var analysisVersion: Int
    var lastOpened: Int64
    var by: String
}

/// Milliseconds since 1970, the unit of every time in the document.
enum ResultsTime {
    static func millis(_ date: Date) -> Int64 {
        let value = date.timeIntervalSince1970 * 1000
        guard value.isFinite else { return 0 }
        return Int64(max(-9.0e15, min(9.0e15, value)).rounded())
    }

    static func date(_ millis: Int64) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }
}
