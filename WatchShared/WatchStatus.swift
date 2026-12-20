import Foundation

// What the iPhone app tells the Apple Watch app. This folder is compiled into the iPhone app (where
// the unit tests read it) and into the watch app. Foundation only: no UIKit, no WatchConnectivity, no
// network. The snapshot is plain Codable data, decoded leniently: a missing field gets a default and an
// unknown word becomes `.unknown` / `.other`, so an older watch app never fails on a newer phone app.

/// What kind of work a job is. Only picks the symbol and the verb.
enum WatchJobKind: String, Codable, Sendable, CaseIterable {
    case importing
    case download
    case analysis
    case pairing
    case backup
    case other

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = WatchJobKind(rawValue: raw) ?? .other
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var symbolName: String {
        switch self {
        case .importing: return "square.and.arrow.down"
        case .download: return "wifi"
        case .analysis: return "sparkles"
        case .pairing: return "link"
        case .backup: return "externaldrive"
        case .other: return "photo.on.rectangle"
        }
    }

    /// The job as a noun: "Import finished".
    var noun: String {
        switch self {
        case .importing: return "Import"
        case .download: return "Download"
        case .analysis: return "Analysis"
        case .pairing: return "RAW pairing"
        case .backup: return "Backup"
        case .other: return "Job"
        }
    }

    /// The word for a running job: "Importing".
    var runningWord: String {
        switch self {
        case .importing: return "Importing"
        case .download: return "Downloading"
        case .analysis: return "Analyzing"
        case .pairing: return "Pairing RAWs"
        case .backup: return "Backing up"
        case .other: return "Working"
        }
    }
}

/// Where a job stands. Mirrors the phone's status kinds, in the watch's own words.
enum WatchRunState: String, Codable, Sendable, CaseIterable {
    case preparing
    case waiting
    case running
    case paused
    case needsYou
    case couldntFinish
    case partlyDone
    case finished
    case nothingNew
    case stopped
    /// A state this version does not know.
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = WatchRunState(rawValue: raw) ?? .unknown
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// The phone keeps sending while the job is in this state, so silence means something is wrong.
    var expectsUpdates: Bool { self == .preparing || self == .waiting || self == .running }

    /// An outcome rather than work in progress.
    var isResult: Bool {
        switch self {
        case .couldntFinish, .partlyDone, .finished, .nothingNew, .stopped: return true
        default: return false
        }
    }

    /// The person should look at the iPhone.
    var needsAttention: Bool {
        switch self {
        case .needsYou, .couldntFinish, .partlyDone: return true
        default: return false
        }
    }

    /// What to show first when several jobs run: attention, then work, then outcomes (same order as the
    /// phone's activity pill). Lower is first.
    var priority: Int {
        switch self {
        case .needsYou: return 0
        case .couldntFinish: return 1
        case .running: return 2
        case .preparing: return 3
        case .waiting: return 4
        case .paused: return 5
        case .partlyDone: return 6
        case .finished: return 7
        case .nothingNew: return 8
        case .stopped: return 9
        case .unknown: return 10
        }
    }
}

/// A control the watch may ask the phone for.
enum WatchCommand: String, Codable, Sendable, CaseIterable {
    case pause
    case resume
    /// "End import" on the phone: stops now and keeps everything already imported.
    case stop
    /// The camera remote's shutter button (a connected remote only).
    case pressShutter

    /// Ending asks first.
    var needsConfirmation: Bool { self == .stop }

    var title: String {
        switch self {
        case .pause: return "Pause"
        case .resume: return "Resume"
        case .stop: return "End import"
        case .pressShutter: return "Press shutter"
        }
    }

    var symbolName: String {
        switch self {
        case .pause: return "pause.fill"
        case .resume: return "play.fill"
        case .stop: return "stop.fill"
        case .pressShutter: return "camera.shutter.button.fill"
        }
    }
}

/// One job as the watch shows it.
struct WatchJob: Codable, Equatable, Sendable, Identifiable {
    /// Stable for the life of the job on the phone.
    var id: String
    var kind: WatchJobKind
    var state: WatchRunState
    /// "From OM-3": where it comes from, if known.
    var source: String?
    /// 0...1 when the work is measurable; nil = no measure (a spinner).
    var fraction: Double?
    var done: Int
    var total: Int
    /// Estimated seconds left when the phone has a settled estimate; nil = none.
    var secondsLeft: Double?
    /// Items that did not make it (import only).
    var failures: Int
    /// What the watch may ask for on this job.
    var allowed: [WatchCommand]
    /// For the End import confirmation: photos already in Photos, and how many stay on the card.
    var addedCount: Int?
    var leftCount: Int?
    var sourceName: String?

    init(id: String, kind: WatchJobKind, state: WatchRunState, source: String? = nil, fraction: Double? = nil,
         done: Int = 0, total: Int = 0, secondsLeft: Double? = nil, failures: Int = 0,
         allowed: [WatchCommand] = [], addedCount: Int? = nil, leftCount: Int? = nil, sourceName: String? = nil) {
        self.id = id
        self.kind = kind
        self.state = state
        self.source = source
        self.fraction = fraction
        self.done = done
        self.total = total
        self.secondsLeft = secondsLeft
        self.failures = failures
        self.allowed = allowed
        self.addedCount = addedCount
        self.leftCount = leftCount
        self.sourceName = sourceName
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, state, source, fraction, done, total, secondsLeft, failures, allowed
        case addedCount, leftCount, sourceName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? "job"
        kind = try c.decodeIfPresent(WatchJobKind.self, forKey: .kind) ?? .other
        state = try c.decodeIfPresent(WatchRunState.self, forKey: .state) ?? .unknown
        source = try c.decodeIfPresent(String.self, forKey: .source)
        fraction = try c.decodeIfPresent(Double.self, forKey: .fraction)
        done = try c.decodeIfPresent(Int.self, forKey: .done) ?? 0
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        secondsLeft = try c.decodeIfPresent(Double.self, forKey: .secondsLeft)
        failures = try c.decodeIfPresent(Int.self, forKey: .failures) ?? 0
        // A command word this version does not know is dropped, not an error.
        let words = try c.decodeIfPresent([String].self, forKey: .allowed) ?? []
        allowed = words.compactMap { WatchCommand(rawValue: $0) }
        addedCount = try c.decodeIfPresent(Int.self, forKey: .addedCount)
        leftCount = try c.decodeIfPresent(Int.self, forKey: .leftCount)
        sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(state, forKey: .state)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(fraction, forKey: .fraction)
        try c.encode(done, forKey: .done)
        try c.encode(total, forKey: .total)
        try c.encodeIfPresent(secondsLeft, forKey: .secondsLeft)
        try c.encode(failures, forKey: .failures)
        try c.encode(allowed.map(\.rawValue), forKey: .allowed)
        try c.encodeIfPresent(addedCount, forKey: .addedCount)
        try c.encodeIfPresent(leftCount, forKey: .leftCount)
        try c.encodeIfPresent(sourceName, forKey: .sourceName)
    }
}

/// A camera's battery as the phone last knew it.
struct WatchBattery: Codable, Equatable, Sendable, Identifiable {
    var name: String
    /// 0...100, nil when the camera reports steps only.
    var percent: Int?
    /// "2/3" for cameras that report steps.
    var step: String?
    /// Charging or on external power, when the camera says so.
    var onExternalPower: Bool?
    /// The camera is connected to the phone now (otherwise this is the last value seen).
    var connected: Bool
    /// When the phone read it.
    var readAt: Date

    var id: String { name }

    init(name: String, percent: Int? = nil, step: String? = nil, onExternalPower: Bool? = nil,
         connected: Bool, readAt: Date) {
        self.name = name
        self.percent = percent
        self.step = step
        self.onExternalPower = onExternalPower
        self.connected = connected
        self.readAt = readAt
    }

    private enum CodingKeys: String, CodingKey {
        case name, percent, step, onExternalPower, connected, readAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Camera"
        percent = try c.decodeIfPresent(Int.self, forKey: .percent)
        step = try c.decodeIfPresent(String.self, forKey: .step)
        onExternalPower = try c.decodeIfPresent(Bool.self, forKey: .onExternalPower)
        connected = try c.decodeIfPresent(Bool.self, forKey: .connected) ?? false
        readAt = try c.decodeIfPresent(Date.self, forKey: .readAt) ?? Date(timeIntervalSince1970: 0)
    }

    var isLow: Bool { (percent ?? 100) <= 20 && onExternalPower != true }
}

/// The whole picture the phone sends: the jobs, the batteries, and when it was true.
struct WatchStatus: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version: Int
    /// When the phone built this. Everything on the watch is judged by how old this is.
    var sentAt: Date
    /// Rises with each snapshot of one run of the phone app (a tie-breaker for equal `sentAt`).
    var sequence: Int
    /// The phone app was in the background when it built this: iOS may suspend it soon.
    var phoneInBackground: Bool
    var jobs: [WatchJob]
    var batteries: [WatchBattery]
    /// A camera remote is connected and its shutter can be pressed from the watch.
    var remoteReady: Bool

    init(version: Int = WatchStatus.currentVersion, sentAt: Date, sequence: Int = 0, phoneInBackground: Bool = false,
         jobs: [WatchJob] = [], batteries: [WatchBattery] = [], remoteReady: Bool = false) {
        self.version = version
        self.sentAt = sentAt
        self.sequence = sequence
        self.phoneInBackground = phoneInBackground
        self.jobs = jobs
        self.batteries = batteries
        self.remoteReady = remoteReady
    }

    private enum CodingKeys: String, CodingKey {
        case version, sentAt, sequence, phoneInBackground, jobs, batteries, remoteReady
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        sentAt = try c.decodeIfPresent(Date.self, forKey: .sentAt) ?? Date(timeIntervalSince1970: 0)
        sequence = try c.decodeIfPresent(Int.self, forKey: .sequence) ?? 0
        phoneInBackground = try c.decodeIfPresent(Bool.self, forKey: .phoneInBackground) ?? false
        jobs = try c.decodeIfPresent([WatchJob].self, forKey: .jobs) ?? []
        batteries = try c.decodeIfPresent([WatchBattery].self, forKey: .batteries) ?? []
        remoteReady = try c.decodeIfPresent(Bool.self, forKey: .remoteReady) ?? false
    }

    /// Later than `other`: the later `sentAt`, then the higher sequence.
    func isNewer(than other: WatchStatus) -> Bool {
        if sentAt != other.sentAt { return sentAt > other.sentAt }
        return sequence > other.sequence
    }

    /// Seconds since the phone built this (never negative: the two clocks may differ a little).
    func age(at now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince(sentAt))
    }

    /// Jobs worth showing at `now`: outcomes leave `WatchStaleness.resultLifetime` after they were sent,
    /// the rest as sorted by priority (stable: the phone's order breaks ties).
    func visibleJobs(at now: Date) -> [WatchJob] {
        let expired = age(at: now) > WatchStaleness.resultLifetime
        let kept = jobs.filter { !(expired && $0.state.isResult) }
        return kept.enumerated().sorted { a, b in
            if a.element.state.priority != b.element.state.priority { return a.element.state.priority < b.element.state.priority }
            return a.offset < b.offset
        }.map { $0.element }
    }

    /// The job the first screen is about.
    func primaryJob(at now: Date) -> WatchJob? { visibleJobs(at: now).first }

    /// Both snapshots would draw the same screen apart from small progress steps (`step` of a fraction)
    /// and the timestamps: the phone does not need to resend for a change this small.
    func looksLike(_ other: WatchStatus, fractionStep: Double) -> Bool {
        guard sameStructure(as: other), jobs.count == other.jobs.count else { return false }
        for (a, b) in zip(jobs, other.jobs) {
            if a.done != b.done {
                guard a.total > 0, a.total == b.total, Double(abs(a.done - b.done)) / Double(a.total) < fractionStep else { return false }
            }
            switch (a.fraction, b.fraction) {
            case (nil, nil): break
            case let (x?, y?): if abs(x - y) >= fractionStep { return false }
            default: return false
            }
        }
        return true
    }

    /// Same jobs in the same states with the same controls, failures, batteries and flags: a change in
    /// any of these is sent at once.
    func sameStructure(as other: WatchStatus) -> Bool {
        guard phoneInBackground == other.phoneInBackground, remoteReady == other.remoteReady,
              jobs.count == other.jobs.count, batteries.count == other.batteries.count else { return false }
        for (a, b) in zip(jobs, other.jobs) {
            guard a.id == b.id, a.kind == b.kind, a.state == b.state, a.failures == b.failures,
                  a.allowed == b.allowed, a.total == b.total, a.source == b.source else { return false }
        }
        for (a, b) in zip(batteries, other.batteries) {
            guard a.name == b.name, a.percent == b.percent, a.step == b.step, a.connected == b.connected,
                  a.onExternalPower == b.onExternalPower else { return false }
        }
        return true
    }
}
