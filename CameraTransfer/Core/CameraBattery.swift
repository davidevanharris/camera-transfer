import Foundation
import Observation

// MARK: - Readings

/// Where a camera battery reading came from.
enum BatterySource: String, CaseIterable, Sendable {
    /// A Bluetooth LE characteristic (GR IV: Battery Level 875FC41D in the Camera service).
    case bluetooth
    /// A field of the camera's Wi-Fi HTTP API (GR IV: `battery` in `GET /v1/props`).
    case wifiAPI
    /// A status message the camera pushes by itself (DJI status push).
    case statusPush

    /// Short label shown next to the value.
    var shortLabel: String {
        switch self {
        case .bluetooth: return "via Bluetooth"
        case .wifiAPI: return "via Wi-Fi"
        case .statusPush: return "via status push"
        }
    }

    var detailLabel: String {
        switch self {
        case .bluetooth: return "Bluetooth characteristic"
        case .wifiAPI: return "Wi-Fi API field"
        case .statusPush: return "Status push"
        }
    }

    /// Lower is more authoritative. Ricoh's own apps use the Bluetooth value (GR WORLD shows it and
    /// gates firmware updates on it), so it wins over the Wi-Fi field when the two disagree.
    var authority: Int {
        switch self {
        case .bluetooth: return 0
        case .statusPush: return 1
        case .wifiAPI: return 2
        }
    }
}

/// A camera that reports only steps instead of a percentage.
enum BatteryCoarseLevel: Int, CaseIterable, Sendable {
    case low = 0
    case oneThird = 1
    case twoThirds = 2
    case full = 3

    var label: String {
        switch self {
        case .low: return "Low"
        case .oneThird: return "1/3"
        case .twoThirds: return "2/3"
        case .full: return "Full"
        }
    }

    /// The bottom of the step, so a threshold check never assumes more charge than reported.
    var conservativePercent: Int {
        switch self {
        case .low: return 0
        case .oneThird: return 10
        case .twoThirds: return 34
        case .full: return 67
        }
    }
}

/// One battery value actually read from a camera. A reading without `percent` and `level` records
/// that the camera answered without a usable value; it is logged but never shown as a number.
struct BatteryReading: Equatable, Sendable {
    var percent: Int?
    var level: BatteryCoarseLevel?
    /// Charging / running from external power, when the camera reports it (nil = not reported).
    var externalPower: Bool?
    var source: BatterySource
    /// The raw value as received (hex bytes or the JSON field text), for the debug log and details.
    var raw: String
    /// Which characteristic / field / message, e.g. "Battery Level 875FC41D".
    var detail: String?
    var date: Date

    init(percent: Int? = nil, level: BatteryCoarseLevel? = nil, externalPower: Bool? = nil,
         source: BatterySource, raw: String, detail: String? = nil, date: Date = Date()) {
        self.percent = percent.flatMap { (0...100).contains($0) ? $0 : nil }
        self.level = level
        self.externalPower = externalPower
        self.source = source
        self.raw = raw
        self.detail = detail
        self.date = date
    }

    var hasValue: Bool { percent != nil || level != nil }

    /// Value for threshold checks: the percentage, or the bottom of the reported step.
    var comparablePercent: Int? { percent ?? level?.conservativePercent }

    /// "80%", "2/3", or "—".
    var valueText: String {
        if let percent { return "\(percent)%" }
        if let level { return level.label }
        return "—"
    }

    var symbolName: String {
        if externalPower == true { return "battery.100.bolt" }
        guard let value = comparablePercent else { return "battery.0percent" }
        switch value {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var isLow: Bool { (comparablePercent ?? 100) <= 20 && externalPower != true }

    /// One line for the debug log.
    var logDescription: String {
        var text = "\(source.detailLabel)"
        if let detail { text += " (\(detail))" }
        text += ": raw \(raw) -> \(hasValue ? valueText : "no usable value")"
        if let externalPower { text += externalPower ? ", on external power" : ", on battery" }
        return text
    }
}

// MARK: - Decoding (pure, unit tested)

enum CameraBatteryDecoding {
    struct RicohBLEValue: Equatable, Sendable {
        let percent: Int?
        let externalPower: Bool?
    }

    /// GR IV Battery Level characteristic 875FC41D-4980-434C-A653-FD4A4D4410C4 (Camera service
    /// 4B445988). Byte 0 is the level, signed 8-bit. In the 2-byte form byte 1 is the power source
    /// (0 battery, 1 AC adapter). GR WORLD also accepts a long form (130+ bytes with byte 1 == 1)
    /// whose remaining bytes are other data. A level outside 0...100 is not a percentage: unknown.
    static func ricohBatteryLevel(_ data: Data) -> RicohBLEValue? {
        let bytes = [UInt8](data)
        guard let first = bytes.first else { return nil }
        let level = Int(Int8(bitPattern: first))
        let percent = (0...100).contains(level) ? level : nil
        var external: Bool?
        if bytes.count == 2 {
            switch bytes[1] {
            case 0: external = false
            case 1: external = true
            default: external = nil
            }
        }
        return RicohBLEValue(percent: percent, externalPower: external)
    }

    /// Standard Battery Level 0x2A19: uint8 0...100; anything else (e.g. 0xFF) is unknown, never 100.
    static func standardBatteryLevel(_ data: Data) -> Int? {
        guard let first = data.first, first <= 100 else { return nil }
        return Int(first)
    }
}

/// "just now", "5 min ago", "2 h ago", "3 d ago".
enum BatteryAge {
    static func text(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        let minutes = Int(saturating: seconds / 60)
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        if hours < 48 { return "\(hours) h ago" }
        return "\(hours / 24) d ago"
    }
}

// MARK: - Per-camera state (pure, unit tested)

/// Links over which a camera can be reached. A camera counts as connected while any link is up.
enum BatteryLink: String, Sendable {
    case wifi
    case bluetooth
}

struct CameraBatteryState: Equatable, Sendable {
    enum Connection: Equatable, Sendable {
        case connected
        case lastSeen(Date)
        case never
    }

    /// Latest reading per source (only readings with a value are kept).
    var readings: [BatterySource: BatteryReading] = [:]
    var links: Set<BatteryLink> = []
    /// True once anything reported a link state; cameras whose code never does (e.g. a status push
    /// only) count as connected while their latest reading is fresh.
    var tracksLinks = false
    var lastSeen: Date?

    func isFresh(_ reading: BatteryReading, now: Date, staleAfter: TimeInterval) -> Bool {
        guard reading.hasValue else { return false }
        if tracksLinks && links.isEmpty { return false }
        return now.timeIntervalSince(reading.date) <= staleAfter
    }

    /// Readings with a value, most authoritative first.
    var orderedReadings: [BatteryReading] {
        readings.values.filter(\.hasValue).sorted { lhs, rhs in
            if lhs.source.authority != rhs.source.authority { return lhs.source.authority < rhs.source.authority }
            return lhs.date > rhs.date
        }
    }

    /// The reading to show: the most authoritative fresh one; otherwise the latest one, marked stale.
    func preferred(now: Date, staleAfter: TimeInterval) -> (reading: BatteryReading?, isStale: Bool) {
        let ordered = orderedReadings
        if let fresh = ordered.first(where: { isFresh($0, now: now, staleAfter: staleAfter) }) {
            return (fresh, false)
        }
        let latest = ordered.max { $0.date < $1.date }
        return (latest, true)
    }

    func connection(now: Date, staleAfter: TimeInterval) -> Connection {
        if tracksLinks {
            if !links.isEmpty { return .connected }
        } else if preferred(now: now, staleAfter: staleAfter).isStale == false {
            return .connected
        }
        if let lastSeen { return .lastSeen(lastSeen) }
        return .never
    }

    /// What the auto-transfer policy may use: only a fresh value. Stale or missing is `.unknown`,
    /// which the "Allow when camera battery is unknown" setting decides. Never 100 by default.
    func policyReading(now: Date, staleAfter: TimeInterval) -> CameraBatteryReading {
        let best = self.preferred(now: now, staleAfter: staleAfter)
        guard let reading = best.reading, !best.isStale, let value = reading.comparablePercent else {
            return .unknown
        }
        return .percent(value)
    }

    /// Fresh readings from different sources that differ by more than `margin` points.
    func disagreement(now: Date, staleAfter: TimeInterval, margin: Int) -> (BatteryReading, BatteryReading)? {
        let fresh = orderedReadings.filter { isFresh($0, now: now, staleAfter: staleAfter) }
        guard let best = fresh.first, let bestValue = best.comparablePercent else { return nil }
        for other in fresh.dropFirst() {
            if let value = other.comparablePercent, abs(value - bestValue) > margin {
                return (best, other)
            }
        }
        return nil
    }

    /// Records a reading. One without a value removes that source's previous value (the camera no
    /// longer reports a usable one there); it never overwrites another source.
    mutating func record(_ reading: BatteryReading) {
        lastSeen = max(lastSeen ?? reading.date, reading.date)
        if reading.hasValue {
            readings[reading.source] = reading
        } else {
            readings[reading.source] = nil
        }
    }

    mutating func setLink(_ link: BatteryLink, connected: Bool, now: Date) {
        tracksLinks = true
        let wasUp = links.contains(link)
        if connected {
            links.insert(link)
            lastSeen = now
        } else {
            links.remove(link)
            if wasUp { lastSeen = now }
        }
    }
}

// MARK: - What each camera can report

enum CameraBatteryAvailability: Equatable, Sendable {
    /// The app reads it; the text names the sources.
    case readable(String)
    /// The camera has no channel for it; the text is shown instead of a value.
    case unavailable(String)
    /// Supplied when the camera pushes it (DJI status push); nothing to poll.
    case pending(String)
}

extension CameraModel {
    var batteryAvailability: CameraBatteryAvailability {
        switch self {
        case .ricoh:
            return .readable("Bluetooth Battery Level (preferred, works without Wi-Fi) or the \"battery\" field of GET /v1/props over Wi-Fi. Ricoh does not document the scale; the GR IV's own app shows it as four steps.")
        case .olympus, .om5:
            return .unavailable("Not reported by this camera")
        case .sony:
            return .unavailable("Not available over FTP")
        case .djiAction6:
            // Recorded by DJIBatteryReporter from the camera's status pushes once one carries a value;
            // the Action 6 may not send one on every link, so until then this text and "—" are shown.
            return .pending("Not reported by the camera yet")
        }
    }
}

/// What the UI shows for one camera.
struct CameraBatteryStatus: Equatable, Sendable {
    let reading: BatteryReading?
    let isStale: Bool
    let connection: CameraBatteryState.Connection
    let allReadings: [BatteryReading]
    let availability: CameraBatteryAvailability
    let disagreement: (BatteryReading, BatteryReading)?

    static func == (lhs: CameraBatteryStatus, rhs: CameraBatteryStatus) -> Bool {
        lhs.reading == rhs.reading && lhs.isStale == rhs.isStale && lhs.connection == rhs.connection
            && lhs.allReadings == rhs.allReadings && lhs.availability == rhs.availability
            && lhs.disagreement?.0 == rhs.disagreement?.0 && lhs.disagreement?.1 == rhs.disagreement?.1
    }

    /// Text when there is no value to show.
    var placeholderText: String {
        switch availability {
        case .readable: return "Not read yet"
        case .unavailable(let text), .pending(let text): return text
        }
    }
}

// MARK: - Store

/// App-wide latest camera battery readings, per camera. Everything that reads a camera battery
/// records it here; the UI and the auto-transfer policy read only from here.
@MainActor
@Observable
final class CameraBatteryStore {
    static let shared = CameraBatteryStore()
    static let defaultStaleAfter: TimeInterval = 120
    /// Points of difference above which two fresh sources are logged as disagreeing.
    static let disagreementMargin = 10
    private static let maxLogLines = 500

    /// A reading older than this (or any reading once the camera disconnects) is shown as stale.
    var staleAfter: TimeInterval
    private(set) var states: [CameraModel: CameraBatteryState] = [:]
    private(set) var logs: [CameraModel: [String]] = [:]

    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var lastDisagreement: [CameraModel: String] = [:]

    init(staleAfter: TimeInterval = CameraBatteryStore.defaultStaleAfter, clock: @escaping () -> Date = { Date() }) {
        self.staleAfter = staleAfter
        self.clock = clock
    }

    // MARK: Writing

    /// Records a battery reading for a camera. This is the one call other code needs, e.g. the DJI
    /// status push: `CameraBatteryStore.shared.update(camera: .djiAction6, reading: BatteryReading(percent: 80, source: .statusPush, raw: "..."))`.
    func update(camera: CameraModel, reading: BatteryReading) {
        var state = states[camera] ?? CameraBatteryState()
        state.record(reading)
        states[camera] = state
        appendLog(camera, "Battery read, \(reading.logDescription)")
        checkDisagreement(camera, state: state)
    }

    /// Marks a link (Wi-Fi session or Bluetooth) to the camera as up or down. With every link down,
    /// readings are shown as last-known values.
    func setLink(_ link: BatteryLink, connected: Bool, camera: CameraModel) {
        var state = states[camera] ?? CameraBatteryState()
        let before = state.links.contains(link)
        state.setLink(link, connected: connected, now: clock())
        states[camera] = state
        if before != connected {
            appendLog(camera, "Battery: \(link.rawValue) link \(connected ? "up" : "down")")
        }
    }

    /// Adds a line to the camera's battery log (failed reads and the like).
    func note(camera: CameraModel, _ text: String) {
        appendLog(camera, "Battery: \(text)")
    }

    func clearLog(camera: CameraModel) {
        logs[camera] = []
    }

    // MARK: Reading

    func status(for camera: CameraModel, now date: Date? = nil) -> CameraBatteryStatus {
        let now = date ?? clock()
        let state = states[camera] ?? CameraBatteryState()
        let preferred = state.preferred(now: now, staleAfter: staleAfter)
        return CameraBatteryStatus(reading: preferred.reading,
                                   isStale: preferred.isStale,
                                   connection: state.connection(now: now, staleAfter: staleAfter),
                                   allReadings: state.orderedReadings,
                                   availability: camera.batteryAvailability,
                                   disagreement: state.disagreement(now: now, staleAfter: staleAfter,
                                                                    margin: CameraBatteryStore.disagreementMargin))
    }

    /// The camera battery for the auto-transfer policy: a fresh value, or `.unknown`.
    func policyReading(for camera: CameraModel, now: Date? = nil) -> CameraBatteryReading {
        let state = states[camera] ?? CameraBatteryState()
        return state.policyReading(now: now ?? clock(), staleAfter: staleAfter)
    }

    func logLines(for camera: CameraModel) -> [String] {
        logs[camera] ?? []
    }

    // MARK: Helpers

    private func checkDisagreement(_ camera: CameraModel, state: CameraBatteryState) {
        guard let pair = state.disagreement(now: clock(), staleAfter: staleAfter,
                                            margin: CameraBatteryStore.disagreementMargin) else {
            lastDisagreement[camera] = nil
            return
        }
        let best = pair.0
        let other = pair.1
        let key = "\(best.source.rawValue)=\(best.valueText) \(other.source.rawValue)=\(other.valueText)"
        guard lastDisagreement[camera] != key else { return }
        lastDisagreement[camera] = key
        appendLog(camera, "Battery sources disagree: \(best.source.detailLabel) \(best.valueText) (raw \(best.raw)) vs \(other.source.detailLabel) \(other.valueText) (raw \(other.raw)); showing \(best.source.detailLabel)")
    }

    private func appendLog(_ camera: CameraModel, _ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        var lines = logs[camera] ?? []
        lines.append("\(formatter.string(from: clock())) \(text)")
        if lines.count > CameraBatteryStore.maxLogLines {
            lines.removeFirst(lines.count - CameraBatteryStore.maxLogLines)
        }
        logs[camera] = lines
    }
}
