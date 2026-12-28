import Foundation

// Speed, time remaining, stop reasons and the pipeline choice for imports. Everything here is pure
// (no clocks, no files), so it is unit-tested.

// MARK: - Durations and rates in words

enum ImportDurationText {
    /// "0.4 s", "12 s", "3 min", "1 h 5 min" (for timings already measured).
    static func short(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0 s" }
        if seconds < 10 { return String(format: "%.1f s", seconds) }
        if seconds < 60 { return "\(Int(saturating: seconds.rounded())) s" }
        let minutes = Int(saturating: (seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// "about 14 min" style estimate with rounding that does not pretend to be precise:
    /// under 45 s "less than a minute"; under 10 min to the minute; under an hour to 5 minutes;
    /// longer to 10 minutes.
    static func estimate(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "" }
        if seconds < 45 { return "less than a minute" }
        // A rate close to zero gives an absurd figure (and, unclamped, a number too large for Int,
        // which stopped the app): past a day there is no honest estimate to give.
        if seconds >= 86_400 { return "more than a day" }
        let minutes = seconds / 60
        if minutes < 10 { return "about \(max(1, Int(saturating: minutes.rounded()))) min" }
        if minutes < 60 {
            let rounded = Int(saturating: (minutes / 5).rounded()) * 5
            return rounded >= 60 ? "about 1 h" : "about \(rounded) min"
        }
        let total = Int(saturating: (minutes / 10).rounded()) * 10
        let hours = total / 60
        let rest = total % 60
        return rest == 0 ? "about \(hours) h" : "about \(hours) h \(rest) min"
    }

    /// "96 MB/s" (decimal megabytes, like the speeds printed on cards and readers).
    static func speed(bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond > 0 else { return "0 MB/s" }
        let megabytes = bytesPerSecond / 1_000_000
        if megabytes >= 10 { return "\(Int(saturating: min(megabytes, 1_000_000).rounded()).formatted()) MB/s" }
        return String(format: "%.1f MB/s", megabytes)
    }
}

// MARK: - Timings

/// Where the time of an import went, aggregated per session (and across resumed runs of it).
struct ImportTimings: Codable, Equatable, Sendable {
    /// Reading from the card into this device (bytes and the seconds spent in those reads).
    var cardBytes: Int64 = 0
    var cardSeconds: Double = 0
    var cardFiles = 0
    /// Adding to Photos (or the chosen folder): items, change blocks and seconds.
    var photosItems = 0
    var photosBlocks = 0
    var photosSeconds: Double = 0
    /// Checking what is already imported (the ledger here; the model adds its own scan checks).
    var duplicateCheckSeconds: Double = 0
    /// Checksum verification (only when "Delete from the card" is on).
    var verifySeconds: Double = 0
    var verifyBytes: Int64 = 0
    /// Reading new items back from Photos after each change (part of `photosSeconds`). Optional so
    /// history written by older versions still decodes.
    var readBackSeconds: Double?
    var readBackItems: Int?
    /// Hashing RAW copies after the copy (only for sources that cannot hash while copying).
    var fingerprintSeconds: Double?
    /// Recording delivered items (ledger, journal, staged copies removed).
    var recordingSeconds: Double?
    /// Adding to Photos waited for files from the card.
    var photosWaitingSeconds: Double = 0
    /// Reading the card waited for space or for Photos to catch up.
    var cardWaitingSeconds: Double = 0
    /// Wall-clock time of the run(s).
    var wallSeconds: Double = 0

    init() {}

    var isEmpty: Bool { self == ImportTimings() }

    mutating func addCardRead(bytes: Int64, seconds: Double) {
        cardBytes += max(0, bytes)
        cardSeconds += max(0, seconds)
        cardFiles += 1
    }

    mutating func addPhotosBlock(items: Int, seconds: Double) {
        photosItems += max(0, items)
        photosBlocks += 1
        photosSeconds += max(0, seconds)
    }

    mutating func addRecording(seconds: Double) {
        recordingSeconds = (recordingSeconds ?? 0) + max(0, seconds)
    }

    mutating func addFingerprint(seconds: Double) {
        fingerprintSeconds = (fingerprintSeconds ?? 0) + max(0, seconds)
    }

    mutating func addReadBack(items: Int, seconds: Double) {
        readBackItems = (readBackItems ?? 0) + max(0, items)
        readBackSeconds = (readBackSeconds ?? 0) + max(0, seconds)
    }

    /// Seconds per item spent reading back from Photos; nil when nothing was read back.
    var readBackSecondsPerItem: Double? {
        guard let items = readBackItems, items > 0, let seconds = readBackSeconds else { return nil }
        return seconds / Double(items)
    }

    mutating func addVerify(bytes: Int64, seconds: Double) {
        verifyBytes += max(0, bytes)
        verifySeconds += max(0, seconds)
    }

    mutating func merge(_ other: ImportTimings) {
        cardBytes += other.cardBytes
        cardSeconds += other.cardSeconds
        cardFiles += other.cardFiles
        photosItems += other.photosItems
        photosBlocks += other.photosBlocks
        photosSeconds += other.photosSeconds
        duplicateCheckSeconds += other.duplicateCheckSeconds
        verifySeconds += other.verifySeconds
        verifyBytes += other.verifyBytes
        if let seconds = other.fingerprintSeconds { addFingerprint(seconds: seconds) }
        if let seconds = other.recordingSeconds { addRecording(seconds: seconds) }
        if other.readBackItems != nil || other.readBackSeconds != nil {
            addReadBack(items: other.readBackItems ?? 0, seconds: other.readBackSeconds ?? 0)
        }
        photosWaitingSeconds += other.photosWaitingSeconds
        cardWaitingSeconds += other.cardWaitingSeconds
        wallSeconds += other.wallSeconds
    }

    /// Bytes per second while reading the card; nil until something measurable was read.
    var cardBytesPerSecond: Double? {
        guard cardSeconds >= 0.05, cardBytes > 0 else { return nil }
        return Double(cardBytes) / cardSeconds
    }

    var photosSecondsPerItem: Double? {
        guard photosItems > 0 else { return nil }
        return photosSeconds / Double(photosItems)
    }

    /// "Card read 96 MB/s · Photos 0.42 s per item · duplicate check 3 min"
    var line: String {
        var parts: [String] = []
        if let rate = cardBytesPerSecond { parts.append("Card read \(ImportDurationText.speed(bytesPerSecond: rate))") }
        if let perItem = photosSecondsPerItem { parts.append("Photos \(String(format: "%.2f", perItem)) s per item") }
        if duplicateCheckSeconds >= 0.05 { parts.append("duplicate check \(ImportDurationText.short(duplicateCheckSeconds))") }
        if let perItem = readBackSecondsPerItem { parts.append("verify \(String(format: "%.2f", perItem)) s per item") }
        if verifySeconds >= 0.05 { parts.append("checksum \(ImportDurationText.short(verifySeconds))") }
        if photosWaitingSeconds >= 1 { parts.append("Photos waited for the card \(ImportDurationText.short(photosWaitingSeconds))") }
        if cardWaitingSeconds >= 1 { parts.append("card waited \(ImportDurationText.short(cardWaitingSeconds))") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// Every figure, for the shareable log.
    var logLine: String {
        "Timing: wall \(ImportDurationText.short(wallSeconds)); card \(cardFiles) files, \(ImportFormat.bytes(cardBytes)) in \(ImportDurationText.short(cardSeconds))"
            + (cardBytesPerSecond.map { " (\(ImportDurationText.speed(bytesPerSecond: $0)))" } ?? "")
            + "; Photos \(photosItems) items in \(photosBlocks) blocks, \(ImportDurationText.short(photosSeconds))"
            + (photosSecondsPerItem.map { String(format: " (%.2f s per item)", $0) } ?? "")
            + "; duplicate check \(ImportDurationText.short(duplicateCheckSeconds))"
            + (readBackSecondsPerItem.map { "; read back from Photos \(readBackItems ?? 0) items in \(ImportDurationText.short(readBackSeconds ?? 0))" + String(format: " (%.2f s per item)", $0) } ?? "")
            + (recordingSeconds.map { "; recording \(ImportDurationText.short($0))" } ?? "")
            + (fingerprintSeconds.map { "; RAW checksums after copy \(ImportDurationText.short($0))" } ?? "")
            + "; checksum \(ImportFormat.bytes(verifyBytes)) in \(ImportDurationText.short(verifySeconds))"
            + "; Photos waited \(ImportDurationText.short(photosWaitingSeconds)); card waited \(ImportDurationText.short(cardWaitingSeconds))"
    }
}

// MARK: - Rate meter and time remaining

/// Throughput over a recent window, smoothed so one slow file does not make the estimate jump.
struct ImportRateMeter: Equatable, Sendable {
    struct Sample: Equatable, Sendable {
        var time: Date
        var value: Double
    }

    /// Seconds of history the rate is measured over.
    var window: TimeInterval = 20
    /// Weight of a new measurement in the smoothed rate.
    var smoothing: Double = 0.3
    private(set) var samples: [Sample] = []
    private(set) var smoothed: Double?

    init(window: TimeInterval = 20, smoothing: Double = 0.3) {
        self.window = window
        self.smoothing = smoothing
    }

    /// `value` is a running total (bytes done, items done). Totals that go down restart the meter.
    mutating func add(_ value: Double, at time: Date) {
        if let last = samples.last, value < last.value {
            samples = []
            smoothed = nil
        }
        // No report for more than a minute: the work was paused (the app away), not slow. Measure again from here.
        if let last = samples.last, time.timeIntervalSince(last.time) > 60 {
            samples = []
        }
        samples.append(Sample(time: time, value: value))
        // Keep one sample older than the window so the span covers the whole window.
        while samples.count > 2, time.timeIntervalSince(samples[1].time) > window {
            samples.removeFirst()
        }
        guard let first = samples.first, let last = samples.last else { return }
        // Measured up to when the total last moved: while nothing moves (Photos busy with a block, a short
        // stall) the speed is unknown for now, not almost zero. Measured up to the latest report, the stall
        // pulled the smoothed speed down on every report until the time left read hours. Once the total
        // moves again, the stall is inside the span and counts as it should.
        let moved = samples.first { $0.value == last.value } ?? last
        let span = moved.time.timeIntervalSince(first.time)
        guard span > 0.5 else { return }
        let rate = (last.value - first.value) / span
        guard rate.isFinite, rate > 0 else { return }
        smoothed = smoothed.map { $0 + smoothing * (rate - $0) } ?? rate
    }

    /// Units per second; nil until there is a measurable span.
    var rate: Double? { smoothed.flatMap { $0 > 0 ? $0 : nil } }

    mutating func reset() {
        samples = []
        smoothed = nil
    }
}

/// What the progress card, the system progress and VoiceOver say about time remaining.
struct ImportETA: Equatable, Sendable {
    /// "Off the card in about 6 min" (only while files are still being read from the card).
    var cardLine: String?
    /// "In Photos in about 14 min".
    var photosLine: String?
    /// "About 14 min left".
    var overallLine: String?
    /// "96 MB/s" (reading the card), when known.
    var speed: String?
    var cardSecondsLeft: Double?
    var photosSecondsLeft: Double?
}

/// Estimates time remaining from smoothed throughput per stage: bytes per second for reading the
/// card, items and bytes per second for adding to Photos. Hidden until there is enough data (a few
/// items and about 10 seconds), and published at most once a second.
struct ImportETAEstimator: Equatable, Sendable {
    struct Input: Equatable, Sendable {
        var cardBytesDone: Int64
        var cardBytesTotal: Int64
        var cardFinished: Bool
        var photosItemsDone: Int
        var photosItemsTotal: Int
        var photosBytesDone: Int64
        var photosBytesTotal: Int64
        /// Card reading and adding to Photos run side by side (false: one item at a time).
        var pipelined: Bool
    }

    var minimumSeconds: TimeInterval = 10
    var minimumItems = 3
    var publishInterval: TimeInterval = 1

    private(set) var startedAt: Date?
    private(set) var lastPublished: Date?
    private(set) var card = ImportRateMeter()
    private(set) var photosItems = ImportRateMeter()
    private(set) var photosBytes = ImportRateMeter()
    private var startItems: Int?

    init() {}

    mutating func reset() { self = ImportETAEstimator() }

    /// Feeds a progress snapshot. Returns a new estimate when one is due (at most once per
    /// `publishInterval`), nil otherwise.
    mutating func update(_ input: Input, now: Date) -> ImportETA? {
        if startedAt == nil {
            startedAt = now
            startItems = input.photosItemsDone
        }
        card.add(Double(input.cardBytesDone), at: now)
        photosItems.add(Double(input.photosItemsDone), at: now)
        photosBytes.add(Double(input.photosBytesDone), at: now)
        if let lastPublished, now.timeIntervalSince(lastPublished) < publishInterval { return nil }
        lastPublished = now
        return estimate(input, now: now)
    }

    /// The estimate for `input` with the rates measured so far (no throttling).
    func estimate(_ input: Input, now: Date) -> ImportETA {
        var result = ImportETA()
        if let rate = card.rate, !input.cardFinished { result.speed = ImportDurationText.speed(bytesPerSecond: rate) }
        guard let startedAt, now.timeIntervalSince(startedAt) >= minimumSeconds else { return result }
        let itemsSinceStart = input.photosItemsDone - (startItems ?? 0)

        var cardLeft: Double?
        if input.pipelined && !input.cardFinished, let rate = card.rate {
            let remaining = Double(max(0, input.cardBytesTotal - input.cardBytesDone))
            cardLeft = remaining / rate
        }

        var photosLeft: Double?
        let itemsRemaining = max(0, input.photosItemsTotal - input.photosItemsDone)
        if itemsRemaining == 0 {
            photosLeft = 0
        } else if itemsSinceStart >= minimumItems {
            var candidates: [Double] = []
            if let rate = photosItems.rate { candidates.append(Double(itemsRemaining) / rate) }
            if let rate = photosBytes.rate {
                candidates.append(Double(max(0, input.photosBytesTotal - input.photosBytesDone)) / rate)
            }
            // Items and bytes can disagree (videos vs. photos): the slower one is the honest one.
            photosLeft = candidates.max()
        }
        // Photos can never finish before the last file is off the card.
        if let cardLeft, let current = photosLeft { photosLeft = max(current, cardLeft) }

        if let cardLeft {
            result.cardSecondsLeft = cardLeft
            result.cardLine = "Off the card in \(ImportDurationText.estimate(cardLeft))"
        }
        if let photosLeft, itemsRemaining > 0 {
            result.photosSecondsLeft = photosLeft
            let destination = ImportDurationText.estimate(photosLeft)
            result.photosLine = "In Photos in \(destination)"
            let text = destination.prefix(1).uppercased() + destination.dropFirst()
            result.overallLine = photosLeft < 45 ? "Less than a minute left" : "\(text) left"
        }
        return result
    }
}

/// The one time-left line of a running import. Reading the card and adding to Photos are timed
/// apart, and the longer of the two is shown: the import cannot end before both do. While the card
/// is read, Photos counts only while it is taking photos: its speed says nothing when it stands
/// still, and timing it alone made the figure run to thousands of hours.
struct ImportStageTimeLeft: Sendable {
    private(set) var card = TimeEstimate()
    private(set) var photos = TimeEstimate()
    private(set) var cardFinished = false
    /// Photos has copies waiting to be added: when it stands still it is Photos itself that is slow (a
    /// long change block), not Photos waiting for the card, and its figure still counts.
    private(set) var photosHasWork = false

    init() {}

    /// `cardBytesSkipped`/`photosBytesSkipped`: bytes finished with no work in that stage (already
    /// imported, already copied, skipped). They are left out of both what is done and what is to do,
    /// so a skip of many files at once is never taken for speed ("Less than a minute left" for a stage
    /// with an hour of work still ahead).
    mutating func add(cardBytesDone: Int64, photosBytesDone: Int64, bytesTotal: Int64, cardFinished: Bool, at now: Date,
                      cardBytesSkipped: Int64 = 0, photosBytesSkipped: Int64 = 0, photosHasWork: Bool = false) {
        self.photosHasWork = photosHasWork
        let cardSkipped = min(max(0, cardBytesSkipped), max(0, cardBytesDone))
        let photosSkipped = min(max(0, photosBytesSkipped), max(0, photosBytesDone))
        card.add(done: Double(cardBytesDone - cardSkipped), total: Double(max(bytesTotal - cardSkipped, 1)), at: now)
        photos.add(done: Double(photosBytesDone - photosSkipped), total: Double(max(bytesTotal - photosSkipped, 1)), at: now)
        self.cardFinished = cardFinished
    }

    /// Seconds left, once at least one of the two has a figure.
    var seconds: TimeInterval? {
        if cardFinished { return photos.shownSeconds }
        // Photos standing still between its change blocks while copies wait for it is still Photos'
        // time: without it the line switched to the card's "Less than a minute" between two blocks.
        let photosNow = photos.isMoving(within: 15) || photosHasWork ? photos.shownSeconds : nil
        return [card.shownSeconds, photosNow].compactMap { $0 }.max() ?? photos.shownSeconds
    }

    /// "Estimating…" or "About 12 min left".
    var text: String {
        guard let seconds else { return "Estimating\u{2026}" }
        return TimeEstimate.text(seconds: seconds)
    }
}

// MARK: - Why an import stopped

/// Who asked an import to stop.
enum ImportStopRequest: String, Codable, Sendable {
    /// The user tapped Stop.
    case user
    /// iOS ended the app's background time (or the system UI's Stop: the app cannot tell which).
    case system
}

/// Why an import ended before it was done, in words the summary shows. Never silent.
enum ImportStopReason: String, Codable, Equatable, Sendable {
    case userStopped
    case systemPaused
    case sourceDisconnected
    case storageFull
    case photosAccess
    case folderAccess
    /// The app ended (or was ended) while the import was running; found at the next launch.
    case appEnded
    /// Stopped without a known request (should not happen; kept so it is never silent).
    case interrupted

    /// Classifies a finished run. nil when the run went through to the end.
    static func resolve(cancelled: Bool, request: ImportStopRequest?, stopCause: ImportFailureCause?) -> ImportStopReason? {
        if let request {
            switch request {
            case .user: return .userStopped
            case .system: return .systemPaused
            }
        }
        if let stopCause {
            switch stopCause {
            case .sourceDisconnected: return .sourceDisconnected
            case .storageFull: return .storageFull
            case .photosPermission: return .photosAccess
            case .folderAccessLost: return .folderAccess
            case .suspended: return .systemPaused
            case .cancelled: return .userStopped
            default: return .interrupted
            }
        }
        return cancelled ? .interrupted : nil
    }

    /// The summary's sentence.
    var sentence: String {
        switch self {
        case .userStopped: return "Stopped: you tapped Stop."
        case .systemPaused: return "Paused: iOS ended background time; continues when you return."
        case .sourceDisconnected: return "Stopped: the card was disconnected."
        case .storageFull: return "Stopped: this device is out of space."
        case .photosAccess: return "Stopped: Photos access is off for this app."
        case .folderAccess: return "Stopped: the app lost access to the card folder."
        case .appEnded: return "Stopped: the app was closed before the import finished."
        case .interrupted: return "Stopped before the end; tap Resume to carry on."
        }
    }

    /// Continues by itself when the app is back in front and the source is still there.
    var resumesAutomatically: Bool { self == .systemPaused }

    /// Continues by itself when the app is in front and the same source is connected (again).
    var resumesWhenSourceReturns: Bool { self == .systemPaused || self == .sourceDisconnected }
}

// MARK: - Pipeline choice

enum ImportPipelineMode: String, Codable, Sendable {
    /// Reading the card and adding to Photos run side by side (files are staged in the app).
    case pipelined
    /// Each item is copied, added and cleaned up before the next one (needs the least space).
    case oneAtATime
}

/// Chooses how to run an import from the free space before it starts.
struct ImportPipelinePlan: Equatable, Sendable {
    var mode: ImportPipelineMode
    /// Free space kept untouched while staging (card reading waits for Photos below this).
    var reserve: Int64
    /// Why the slower method was chosen (shown to the user); nil for the pipeline.
    var reason: String?

    static let minimumReserve: Int64 = 5_000_000_000
    /// Room the pipeline wants beyond the reserve, so card reading can run ahead of Photos.
    static let minimumHeadroom: Int64 = 2_000_000_000

    /// Keep max(5 GB, 10 % of the device's capacity) free.
    static func reserve(capacity: Int64?) -> Int64 {
        guard let capacity, capacity > 0 else { return minimumReserve }
        return max(minimumReserve, capacity / 10)
    }

    static func choose(largestUnit: Int64, free: Int64?, capacity: Int64?) -> ImportPipelinePlan {
        let reserve = reserve(capacity: capacity)
        guard let free else {
            // Free space unknown: run the pipeline; each item's own space check still applies.
            return ImportPipelinePlan(mode: .pipelined, reserve: reserve, reason: nil)
        }
        // Each item needs its staged copy plus Photos' copy while it is added.
        let headroom = max(minimumHeadroom, largestUnit * 2 + ImportSpace.margin)
        if free - reserve >= headroom {
            return ImportPipelinePlan(mode: .pipelined, reserve: reserve, reason: nil)
        }
        let reason = "Only \(ImportFormat.bytes(free)) free, so files are copied and added to Photos one at a time, which is slower. Free up space to import faster."
        return ImportPipelinePlan(mode: .oneAtATime, reserve: 0, reason: reason)
    }

    /// Whether card reading should wait for Photos before staging `size` more bytes.
    static func shouldWait(size: Int64, free: Int64?, reserve: Int64, queuedUnits: Int) -> Bool {
        guard let free, queuedUnits > 0 else { return false }
        return free - size * 2 < reserve
    }
}
