import Foundation

// "Your taste": learning the owner's preferences from his own choices, on the device, in one local file
// of numbers (no images, no file names). Pure and unit-tested; the session records examples and applies
// the fitted model (TasteRanking) only to the ORDER of frames the app already suggests keeping.
//
// Model: for each subject kind, a Bradley-Terry / logistic fit over pairs (chosen frame vs passed-over
// frame of the same group). The app's own score difference is an offset, so only what the app's defaults
// do not already explain is learned. Strong L2 regularisation toward "no change", a minimum number of
// examples per kind, bounded coefficients, and recency weighting.

/// The named numbers recorded for each frame. Adding a feature later is safe: old examples simply lack it
/// and it starts at "no change".
enum TasteFeature: String, CaseIterable, Codable, Sendable {
    case sharpness          // log2 of the ranking sharpness (eye / head for animals and people)
    case separation         // log2 of subject / background sharpness: background blur
    case appleAesthetics
    case learnedAesthetic
    case learnedTechnical
    case exposure           // 1 − clipped share
    case eyesOpen
    case smiles
    case faceQuality
    case subjectSize        // √ subject area
    case wholeSubject       // 1 = not cut off by the frame
    case level              // −|tilt| in degrees (scenes)
    case frozenMotion       // −motion anisotropy: frozen (high) vs motion-blurred (low)

    /// "smoother background blur" (what more of this feature looks like).
    var phrase: String {
        switch self {
        case .sharpness: return "the sharpest frame"
        case .separation: return "a smoother, more separated background"
        case .appleAesthetics: return "Apple's aesthetics favourites"
        case .learnedAesthetic: return "the aesthetic model's favourites"
        case .learnedTechnical: return "the image quality model's favourites"
        case .exposure: return "less clipping"
        case .eyesOpen: return "open eyes"
        case .smiles: return "smiles"
        case .faceQuality: return "the most flattering faces"
        case .subjectSize: return "a larger subject"
        case .wholeSubject: return "the subject whole in the frame"
        case .level: return "a level horizon"
        case .frozenMotion: return "frozen motion over motion blur"
        }
    }

    /// Short label for the weights table.
    var label: String {
        switch self {
        case .sharpness: return "Sharpness"
        case .separation: return "Background blur"
        case .appleAesthetics: return "Apple aesthetics"
        case .learnedAesthetic: return "Aesthetic model"
        case .learnedTechnical: return "Image quality model"
        case .exposure: return "Exposure"
        case .eyesOpen: return "Eyes open"
        case .smiles: return "Smiles"
        case .faceQuality: return "Face quality"
        case .subjectSize: return "Subject size"
        case .wholeSubject: return "Subject whole"
        case .level: return "Level horizon"
        case .frozenMotion: return "Frozen motion"
        }
    }

    /// The features of one frame (gated analysis: only head / eye evidence the kind supports). Features
    /// that were not measured are left out.
    static func extract(_ analysis: FrameAnalysis, eye: EyeState?, kind: SubjectKind?, config: CullConfig) -> [String: Double] {
        var result: [String: Double] = [:]
        let sharpness: Double
        if let kind, kind.isScene, let scene = CullRanker.sceneSharpness(analysis, kind: kind, config: config.kinds) {
            sharpness = scene
        } else {
            sharpness = CullBlurJudge.rankingSharpness(analysis, config: config.blur)
        }
        if sharpness > 0 { result[TasteFeature.sharpness.rawValue] = log2(sharpness) }
        if analysis.subjectMethod != .centre, let ratio = analysis.subjectToBackground, ratio > 0 {
            result[TasteFeature.separation.rawValue] = log2(ratio)
        }
        if let aesthetics = analysis.aesthetics { result[TasteFeature.appleAesthetics.rawValue] = aesthetics }
        if let value = analysis.modelScores?[BestSignal.learnedAesthetic.rawValue] { result[TasteFeature.learnedAesthetic.rawValue] = value }
        if let value = analysis.modelScores?[BestSignal.learnedTechnical.rawValue] { result[TasteFeature.learnedTechnical.rawValue] = value }
        result[TasteFeature.exposure.rawValue] = 1 - min(1, max(0, analysis.clippedHighlights + analysis.clippedShadows))
        let faces = analysis.faces ?? []
        if !faces.isEmpty {
            let open = faces.compactMap { CullPeopleScoring.eyesOpen($0, config: config) }
            if !open.isEmpty { result[TasteFeature.eyesOpen.rawValue] = Double(open.filter { $0 }.count) / Double(open.count) }
            result[TasteFeature.smiles.rawValue] = Double(faces.filter { CullPeopleScoring.smilingWithEyesOpen($0, config: config) }.count) / Double(faces.count)
            let qualities = faces.compactMap(\.quality)
            if !qualities.isEmpty { result[TasteFeature.faceQuality.rawValue] = qualities.reduce(0, +) / Double(qualities.count) }
        } else if let eye, eye != .uncertain {
            result[TasteFeature.eyesOpen.rawValue] = eye == .open ? 1 : 0
        }
        if analysis.subjectMethod != .centre, !(kind?.isScene ?? false) {
            result[TasteFeature.subjectSize.rawValue] = analysis.subjectArea.squareRoot()
            result[TasteFeature.wholeSubject.rawValue] = analysis.subjectTouchesEdge ? 0 : 1
        }
        if let kind, kind.isScene, let tilt = CullRanker.tilt(analysis, kind: kind) {
            result[TasteFeature.level.rawValue] = -abs(tilt)
        }
        result[TasteFeature.frozenMotion.rawValue] = -analysis.motionAnisotropy
        return result
    }
}

/// What the user did.
enum TasteDecision: String, Codable, CaseIterable, Sendable {
    /// Kept a frame that was not the pick.
    case keptOverPick
    /// Rejected the pick.
    case rejectedPick
    /// Kept the pick or rejected a frame the app also left out (agreement).
    case agreed
    /// Hearted a frame other than the pick (or the pick: agreement).
    case favorite
    /// Marked the blur as intentional.
    case blurIntentional
    /// Corrected the subject kind ("Treat as").
    case kindCorrected
    /// Best of the day: "Not this one".
    case bestDismissed
    /// Best of the day: picked another frame from "+N similar".
    case bestSwapped
    /// Clip finder: moved a suggested clip's handles (the part chosen over the part suggested).
    case clipAdjusted
    /// Clip finder: "Not this one" on a suggested clip (the best remaining suggestion over it).
    case clipRejected

    /// Default weight of one example.
    var weight: Double {
        switch self {
        case .keptOverPick, .blurIntentional, .bestSwapped: return 1
        case .rejectedPick: return 0.75
        case .favorite, .bestDismissed, .clipAdjusted, .clipRejected: return 0.5
        case .agreed: return 0.25
        case .kindCorrected: return 0
        }
    }
}

/// One recorded choice: numbers only.
struct TasteExample: Codable, Hashable, Sendable {
    var id: String
    var date: Date
    var kind: SubjectKind
    var decision: TasteDecision
    var weight: Double
    /// Features of the frame chosen and of the frame passed over (empty for `.kindCorrected`).
    var chosen: [String: Double]
    var passed: [String: Double]
    /// The app's score of chosen minus passed when the choice was made (nil when unknown).
    var scoreDifference: Double?
    /// Chosen sharpness / passed sharpness (linear), nil when unknown.
    var sharpnessRatio: Double?
    /// `.kindCorrected`: the kind the app had detected.
    var detectedKind: SubjectKind?

    var isPair: Bool { !chosen.isEmpty && !passed.isEmpty }

    static func pair(kind: SubjectKind, decision: TasteDecision, chosen: [String: Double], passed: [String: Double],
                     scoreDifference: Double?, date: Date = Date(), id: String = UUID().uuidString) -> TasteExample {
        var ratio: Double?
        if let c = chosen[TasteFeature.sharpness.rawValue], let p = passed[TasteFeature.sharpness.rawValue] {
            ratio = pow(2, c - p)
        }
        return TasteExample(id: id, date: date, kind: kind, decision: decision, weight: decision.weight, chosen: chosen,
                            passed: passed, scoreDifference: scoreDifference, sharpnessRatio: ratio)
    }
}

// MARK: - Store (append-only JSON lines, corruption-safe)

/// `Application Support/Preferences/taste.jsonl`: a header line, then one example per line. Appends only;
/// compacted (oldest dropped) past `maxExamples`. A line that cannot be read is skipped; a file whose
/// header cannot be read is moved aside (never overwritten) and a new file is started.
final class TasteStore: @unchecked Sendable {
    static let fileVersion = 1
    static let maxExamples = 5000

    struct Header: Codable {
        var taste: Int
    }

    let fileURL: URL
    private let lock = NSLock()
    private var cache: [TasteExample]?
    /// Set when an unreadable file was moved aside (for the Your Taste page).
    private(set) var movedAside: URL?

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Preferences", isDirectory: true)
    }

    static let shared = TasteStore()

    init(directory: URL = TasteStore.defaultDirectory) {
        fileURL = directory.appendingPathComponent("taste.jsonl")
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()

    var examples: [TasteExample] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    func append(_ example: TasteExample) {
        append([example])
    }

    func append(_ new: [TasteExample]) {
        guard !new.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var all = loadLocked()
        let known = Set(all.map(\.id))
        let fresh = new.filter { !known.contains($0.id) }
        guard !fresh.isEmpty else { return }
        all.append(contentsOf: fresh)
        if all.count > TasteStore.maxExamples {
            all = Array(all.sorted { $0.date < $1.date }.suffix(TasteStore.maxExamples))
            writeAllLocked(all)
        } else {
            appendLinesLocked(fresh)
        }
        cache = all
    }

    /// Merges another taste file's examples (by id; nothing is lost). Returns how many were new.
    @discardableResult
    func merge(contentsOf url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        guard let parsed = TasteStore.parse(data) else { throw CocoaError(.fileReadCorruptFile) }
        let before = examples.count
        append(parsed)
        return examples.count - before
    }

    /// Removes every example (kind nil) or those of one kind.
    func reset(kind: SubjectKind? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let kept = kind.map { k in loadLocked().filter { $0.kind != k } } ?? []
        writeAllLocked(kept)
        cache = kept
    }

    /// The whole file's bytes (for export).
    func exportData() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return TasteStore.serialise(loadLocked())
    }

    // MARK: Parsing

    static func serialise(_ examples: [TasteExample]) -> Data {
        var data = (try? encoder.encode(Header(taste: fileVersion))) ?? Data()
        data.append(0x0A)
        for example in examples {
            if let line = try? encoder.encode(example) {
                data.append(line)
                data.append(0x0A)
            }
        }
        return data
    }

    /// Examples in a file; nil when the header is not a taste file of a version this app reads.
    static func parse(_ data: Data) -> [TasteExample]? {
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        guard let first = lines.first, let header = try? decoder.decode(Header.self, from: Data(first)),
              header.taste >= 1, header.taste <= fileVersion else { return nil }
        return lines.dropFirst().compactMap { try? decoder.decode(TasteExample.self, from: Data($0)) }
    }

    private func loadLocked() -> [TasteExample] {
        if let cache { return cache }
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
            cache = []
            return []
        }
        if let parsed = TasteStore.parse(data) {
            cache = parsed
            return parsed
        }
        // Unreadable: keep it for inspection, start a new file.
        let aside = fileURL.deletingLastPathComponent()
            .appendingPathComponent("taste-unreadable-\(Int(Date().timeIntervalSince1970)).jsonl")
        try? FileManager.default.moveItem(at: fileURL, to: aside)
        movedAside = aside
        cache = []
        return []
    }

    private func appendLinesLocked(_ examples: [TasteExample]) {
        let manager = FileManager.default
        try? manager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard manager.fileExists(atPath: fileURL.path), let handle = try? FileHandle(forWritingTo: fileURL) else {
            writeAllLocked((cache ?? []) + examples)
            return
        }
        defer { try? handle.close() }
        var blob = Data()
        for example in examples {
            if let line = try? TasteStore.encoder.encode(example) {
                blob.append(line)
                blob.append(0x0A)
            }
        }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: blob)
    }

    private func writeAllLocked(_ examples: [TasteExample]) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? TasteStore.serialise(examples).write(to: fileURL, options: .atomic)
    }
}

// MARK: - Model and fitter

/// What was learned for one kind.
struct TasteKindModel: Codable, Hashable, Sendable {
    /// Pairwise examples used (after the minimum was met).
    var examples: Int
    /// Coefficient per feature (logit per standardised unit; 0 = no change from the app's defaults).
    var coefficients: [String: Double]
    /// Standardisation scale per feature (RMS of the chosen − passed differences).
    var scales: [String: Double]
    /// Lowest relative sharpness (vs the pick) a learned reorder may promote; default 0.9.
    var sharpnessGate: Double
    /// Whether the gate was relaxed by the user's own consistent choices.
    var gateLearned: Bool
}

struct TasteModel: Codable, Hashable, Sendable {
    static let version = 1
    var version = TasteModel.version
    var kinds: [SubjectKind: TasteKindModel] = [:]
    /// Pairwise examples per kind, also below the minimum (for "n more choices needed").
    var counts: [SubjectKind: Int] = [:]

    var isEmpty: Bool { kinds.isEmpty }
}

struct TasteConfig: Equatable, Sendable {
    /// Pairwise examples a kind needs before anything changes.
    var minimumExamples = 30
    /// L2 strength toward "no change".
    var regularisation = 10.0
    /// Largest coefficient (logit per standardised unit).
    var maxCoefficient = 1.5
    /// Score units per logit: the app's score difference is multiplied by this as the offset.
    var scoreToLogit = 8.0
    /// Largest change of a frame's burst score (0.12 ≈ a 15% sharpness difference).
    var maxBurstAdjustment = 0.12
    /// Largest change of a Best of the day score (0...1 scale).
    var maxDayAdjustment = 0.05
    /// Half-life of an example's weight, days.
    var halfLifeDays = 180.0
    /// Default and lowest learned sharpness gate, and the softer choices needed to relax it.
    var defaultGate = 0.9
    var lowestGate = 0.75
    var gateExamples = 15
    var newtonSteps = 25
}

enum TasteFitter {
    /// Fits every kind with enough pairwise examples. Deterministic (no randomness).
    static func fit(_ examples: [TasteExample], now: Date = Date(), config: TasteConfig = TasteConfig()) -> TasteModel {
        var model = TasteModel()
        let pairs = examples.filter { $0.isPair && $0.weight > 0 }
        for kind in SubjectKind.allCases {
            let mine = pairs.filter { $0.kind == kind }
            model.counts[kind] = mine.count
            guard mine.count >= config.minimumExamples, let fitted = fitKind(mine, now: now, config: config) else { continue }
            model.kinds[kind] = fitted
        }
        return model
    }

    static func fitKind(_ examples: [TasteExample], now: Date, config: TasteConfig) -> TasteKindModel? {
        let weights = examples.map { example -> Double in
            let age = max(0, now.timeIntervalSince(example.date)) / 86_400
            return example.weight * pow(0.5, age / config.halfLifeDays)
        }
        let totalWeight = weights.reduce(0, +)
        guard totalWeight > 0 else { return nil }
        // Features present in enough examples, with a usable spread.
        var features: [String] = []
        var scales: [String: Double] = [:]
        for feature in TasteFeature.allCases.map(\.rawValue) {
            var sum = 0.0
            var present = 0
            for (example, weight) in zip(examples, weights) {
                guard let c = example.chosen[feature], let p = example.passed[feature] else { continue }
                sum += weight * (c - p) * (c - p)
                present += 1
            }
            guard present >= max(10, config.minimumExamples / 3) else { continue }
            let rms = (sum / totalWeight).squareRoot()
            guard rms > 1e-6 else { continue }
            features.append(feature)
            scales[feature] = rms
        }
        let n = features.count
        var beta = [Double](repeating: 0, count: n)
        if n > 0 {
            let rows: [(x: [Double], offset: Double, w: Double)] = zip(examples, weights).map { example, weight in
                let x = features.map { f -> Double in
                    guard let c = example.chosen[f], let p = example.passed[f], let s = scales[f] else { return 0 }
                    return (c - p) / s
                }
                return (x, config.scoreToLogit * (example.scoreDifference ?? 0), weight)
            }
            for _ in 0..<config.newtonSteps {
                // Gradient and Hessian of Σ w log(1 + e^−(o + βx)) + λ/2 |β|².
                var gradient = beta.map { config.regularisation * $0 }
                var hessian = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
                for i in 0..<n { hessian[i][i] = config.regularisation }
                for row in rows {
                    var z = row.offset
                    for i in 0..<n { z += beta[i] * row.x[i] }
                    let p = 1 / (1 + exp(-z))
                    let g = row.w * (p - 1)
                    let h = row.w * p * (1 - p)
                    for i in 0..<n {
                        gradient[i] += g * row.x[i]
                        for j in 0..<n { hessian[i][j] += h * row.x[i] * row.x[j] }
                    }
                }
                guard let step = solve(hessian, gradient) else { break }
                var change = 0.0
                for i in 0..<n {
                    beta[i] -= step[i]
                    change = max(change, abs(step[i]))
                }
                if change < 1e-8 { break }
            }
        }
        var coefficients: [String: Double] = [:]
        for (i, feature) in features.enumerated() {
            coefficients[feature] = min(config.maxCoefficient, max(-config.maxCoefficient, beta[i]))
        }
        // Sharpness gate: relaxed only by consistent softer choices.
        let softer = examples.compactMap(\.sharpnessRatio).filter { $0 < 1 }.sorted()
        var gate = config.defaultGate
        var learned = false
        if softer.count >= config.gateExamples {
            let tenth = softer[min(softer.count - 1, softer.count / 10)]
            gate = min(config.defaultGate, max(config.lowestGate, tenth))
            learned = gate < config.defaultGate - 1e-9
        }
        return TasteKindModel(examples: examples.count, coefficients: coefficients, scales: scales,
                              sharpnessGate: gate, gateLearned: learned)
    }

    /// Solves A x = b (Gaussian elimination with partial pivoting); nil when singular.
    static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        let n = b.count
        var m = a
        var v = b
        for column in 0..<n {
            guard let pivot = (column..<n).max(by: { abs(m[$0][column]) < abs(m[$1][column]) }), abs(m[pivot][column]) > 1e-12 else { return nil }
            m.swapAt(column, pivot)
            v.swapAt(column, pivot)
            for row in (column + 1)..<max(column + 1, n) {
                let factor = m[row][column] / m[column][column]
                for k in column..<n { m[row][k] -= factor * m[column][k] }
                v[row] -= factor * v[column]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            var sum = v[row]
            for k in (row + 1)..<max(row + 1, n) { sum -= m[row][k] * x[k] }
            x[row] = sum / m[row][row]
        }
        return x
    }
}

// MARK: - Applying the model

enum TasteRanking {
    /// Score change (score units) for frames with these features, relative to their group's mean;
    /// bounded by `limit`. Empty when the kind has no learned model.
    static func adjustments(_ features: [CullContentID: [String: Double]], model: TasteKindModel,
                            config: TasteConfig, limit: Double) -> [CullContentID: Double] {
        var result: [CullContentID: Double] = [:]
        var means: [String: Double] = [:]
        for feature in model.coefficients.keys {
            let values = features.values.compactMap { $0[feature] }
            if !values.isEmpty { means[feature] = values.reduce(0, +) / Double(values.count) }
        }
        for (id, values) in features {
            var logit = 0.0
            for (feature, beta) in model.coefficients {
                guard let value = values[feature], let mean = means[feature], let scale = model.scales[feature], scale > 0 else { continue }
                logit += beta * (value - mean) / scale
            }
            result[id] = min(limit, max(-limit, logit / config.scoreToLogit))
        }
        return result
    }

    /// Reorders the frames the app already suggests keeping (best and keep candidates) by score plus the
    /// learned adjustment. Nothing else changes: no frame becomes soft, a near-duplicate or unusable, and
    /// a frame softer than the gate (relative to the sharpest of them) is never moved above one that
    /// passes it. Returns the new ranks and the unlearned top pick when it changed.
    static func apply(_ ranks: [CullContentID: FrameRank], features: [CullContentID: [String: Double]],
                      sharpness: [CullContentID: Double], kind: SubjectKind, model: TasteKindModel,
                      config: TasteConfig = TasteConfig()) -> (ranks: [CullContentID: FrameRank], unlearnedPick: CullContentID?) {
        let eligible = ranks.filter { $0.value.suggestion == .best || $0.value.suggestion == .keep }
        guard eligible.count >= 2 else { return (ranks, nil) }
        let bestCount = eligible.values.filter { $0.suggestion == .best }.count
        let unlearned = eligible.sorted { lhs, rhs in
            lhs.value.score != rhs.value.score ? lhs.value.score > rhs.value.score : lhs.key < rhs.key
        }
        let originalTop = unlearned.first { $0.value.suggestion == .best }?.key ?? unlearned[0].key
        let adjustments = adjustments(features.filter { eligible[$0.key] != nil }, model: model, config: config,
                                      limit: config.maxBurstAdjustment)
        let topSharpness = eligible.keys.compactMap { sharpness[$0] }.max() ?? 0
        func passes(_ id: CullContentID) -> Bool {
            guard topSharpness > 0, let value = sharpness[id] else { return true }
            return value / topSharpness >= model.sharpnessGate
        }
        let learned = eligible.keys.sorted { lhs, rhs in
            let lp = passes(lhs), rp = passes(rhs)
            if lp != rp { return lp }
            let l = (eligible[lhs]?.score ?? 0) + (adjustments[lhs] ?? 0)
            let r = (eligible[rhs]?.score ?? 0) + (adjustments[rhs] ?? 0)
            return l != r ? l > r : lhs < rhs
        }
        var result = ranks
        for (index, id) in learned.enumerated() {
            guard var rank = result[id] else { continue }
            rank.why.unlearnedScore = rank.score
            rank.score += adjustments[id] ?? 0
            rank.suggestion = index < bestCount ? .best : .keep
            result[id] = rank
        }
        // Keep the order strict for `picks` (sorted by score): the learned order wins.
        var floor = Double.infinity
        for id in learned {
            guard var rank = result[id] else { continue }
            if rank.score >= floor { rank.score = floor - 1e-6 }
            floor = rank.score
            result[id] = rank
        }
        let newTop = learned[0]
        guard newTop != originalTop else { return (result, nil) }
        let overSharper = (sharpness[originalTop] ?? 0) > (sharpness[newTop] ?? 0)
        for id in ranks.keys {
            result[id]?.why.unlearnedPick = originalTop
        }
        result[newTop]?.why.taste = CullTasteWhy(kind: kind, overSharper: overSharper)
        return (result, originalTop)
    }
}

/// Learning changed this frame's place: for the reason text.
struct CullTasteWhy: Hashable, Sendable {
    var kind: SubjectKind
    /// The app's own pick was sharper.
    var overSharper: Bool
}

// MARK: - Plain sentences

enum TasteText {
    /// "plants and macro".
    static func kindPlural(_ kind: SubjectKind) -> String {
        switch kind {
        case .person: return "people"
        case .animal: return "animals"
        case .plant: return "plants and macro"
        case .landscape: return "landscapes"
        case .architecture: return "architecture"
        case .object: return "objects"
        case .unknown: return "other photos"
        }
    }

    /// The reason sentence for a pick that learning changed.
    static func reason(_ why: CullTasteWhy) -> String {
        if why.overSharper {
            return "Chosen over a slightly sharper frame because of what you usually choose for \(kindPlural(why.kind))."
        }
        return "Moved ahead of the app's first choice because of what you usually choose for \(kindPlural(why.kind))."
    }

    /// What was learned for one kind, strongest first, in plain sentences with the evidence count.
    static func sentences(_ kind: SubjectKind, model: TasteKindModel, minimum: Double = 0.25) -> [String] {
        var result: [String] = []
        let strong = model.coefficients.filter { abs($0.value) >= minimum }
            .sorted { abs($0.value) != abs($1.value) ? abs($0.value) > abs($1.value) : $0.key < $1.key }
        for (name, beta) in strong.prefix(3) {
            guard let feature = TasteFeature(rawValue: name) else { continue }
            let direction = beta > 0 ? "more" : "less"
            result.append("For \(kindPlural(kind)) you favour \(feature.phrase) \(direction) than the app's defaults do (\(model.examples) choices).")
        }
        if model.gateLearned {
            result.append("For \(kindPlural(kind)) you often keep a softer frame, so a frame down to \(Int((model.sharpnessGate * 100).rounded()))% of the sharpest can now be suggested first.")
        }
        if result.isEmpty {
            result.append("For \(kindPlural(kind)) your choices match the app's defaults so far (\(model.examples) choices).")
        }
        return result
    }
}

// MARK: - Learner (shared state)

/// The current fitted model; refitted in the background after a session, never while you swipe.
final class TasteLearner: @unchecked Sendable {
    static let shared = TasteLearner()

    private let lock = NSLock()
    private var model = TasteModel()
    let store: TasteStore
    let config = TasteConfig()

    init(store: TasteStore = .shared) {
        self.store = store
    }

    static let enabledKey = "tasteLearningEnabled"
    static let applyKey = "tasteApplyLearned"
    static let noticeKey = "tasteNoticeShown"

    /// Recording and using what was learned (on by default).
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Using what was learned in suggestions (off shows the unlearned ranking).
    static func isApplied(_ defaults: UserDefaults = .standard) -> Bool {
        isEnabled(defaults) && (defaults.object(forKey: applyKey) as? Bool ?? true)
    }

    var current: TasteModel {
        lock.lock()
        defer { lock.unlock() }
        return model
    }

    /// The model to rank with, or nil when learning is off or nothing was learned.
    var active: TasteModel? {
        guard TasteLearner.isApplied() else { return nil }
        let model = current
        return model.isEmpty ? nil : model
    }

    func refit() {
        let fitted = TasteFitter.fit(store.examples, config: config)
        lock.lock()
        model = fitted
        lock.unlock()
    }

    func refitInBackground(then done: (@Sendable () -> Void)? = nil) {
        DispatchQueue.global(qos: .utility).async { [self] in
            refit()
            done?()
        }
    }
}
