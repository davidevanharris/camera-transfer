import Foundation

// Alerts for a low camera battery and a nearly full card. Thresholds with hysteresis: an alert fires
// when a value crosses into a worse level and does not fire again until the value has recovered past
// the threshold plus a margin (or got worse still). Produces values a banner or a local notification
// can show; scheduling notifications is left to the UI.

enum CameraAlertKind: String, Codable, Sendable {
    case batteryLow
    case batteryCritical
    case cardNearlyFull
    case cardFull
}

enum CameraAlertSeverity: Int, Comparable, Codable, Sendable {
    case warning = 1
    case critical = 2

    static func < (lhs: CameraAlertSeverity, rhs: CameraAlertSeverity) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct CameraAlert: Identifiable, Equatable, Sendable {
    var cameraKey: String
    var cameraName: String
    var kind: CameraAlertKind
    var severity: CameraAlertSeverity
    var title: String
    var message: String
    var date: Date

    /// Stable per camera and kind, usable as a notification identifier (a newer alert replaces it).
    var id: String { "camera-alert.\(cameraKey).\(kind.rawValue)" }
}

struct CameraAlertThresholds: Equatable, Codable, Sendable {
    var batteryLowPercent = 20
    var batteryCriticalPercent = 10
    /// Percent points a battery must climb above a threshold before it can alert again.
    var batteryHysteresis = 5
    /// Card fraction used at which to warn / at which it counts as full.
    var cardNearlyFullFraction = 0.9
    var cardFullFraction = 0.98
    /// Fraction a card must drop below a threshold (files deleted, card swapped) before it can alert again.
    var cardHysteresis = 0.03
    /// Readings older than this are ignored.
    var staleAfter: TimeInterval = 600

    init() {}
}

/// Free space on a camera's card, when the camera reports it.
struct CardSpaceReading: Equatable, Sendable {
    var totalBytes: Int64
    var freeBytes: Int64
    var date: Date

    var usedFraction: Double? {
        guard totalBytes > 0, freeBytes >= 0, freeBytes <= totalBytes else { return nil }
        return Double(totalBytes - freeBytes) / Double(totalBytes)
    }
}

/// Keeps the per-camera alert levels. Feed readings in; it returns alerts that should be shown now.
struct CameraAlertEvaluator: Sendable {
    var thresholds: CameraAlertThresholds

    /// 0 = fine, 1 = warning, 2 = critical; per camera and family ("battery" / "card").
    private var levels: [String: Int] = [:]

    init(thresholds: CameraAlertThresholds = CameraAlertThresholds()) {
        self.thresholds = thresholds
    }

    func level(cameraKey: String, family: String) -> Int { levels[cameraKey + "|" + family] ?? 0 }

    /// Battery: uses `BatteryReading.comparablePercent` (coarse steps count at their bottom). Readings
    /// on external power clear the battery level without alerting.
    mutating func evaluate(battery reading: BatteryReading, cameraKey: String, cameraName: String, now: Date = Date()) -> CameraAlert? {
        let key = cameraKey + "|battery"
        guard now.timeIntervalSince(reading.date) <= thresholds.staleAfter else { return nil }
        if reading.externalPower == true {
            levels[key] = 0
            return nil
        }
        guard let percent = reading.comparablePercent else { return nil }
        let current = levels[key] ?? 0
        var target: Int
        if percent <= thresholds.batteryCriticalPercent {
            target = 2
        } else if percent <= thresholds.batteryLowPercent {
            target = 1
        } else {
            target = 0
        }
        // Hysteresis: step down one level at a time, only past thresholds cleared by the margin.
        if target < current {
            var level = current
            while level > target {
                let threshold = level == 2 ? thresholds.batteryCriticalPercent : thresholds.batteryLowPercent
                guard percent >= threshold + thresholds.batteryHysteresis else { break }
                level -= 1
            }
            target = level
        }
        levels[key] = target
        guard target > current else { return nil }
        let critical = target == 2
        return CameraAlert(cameraKey: cameraKey, cameraName: cameraName,
                           kind: critical ? .batteryCritical : .batteryLow,
                           severity: critical ? .critical : .warning,
                           title: critical ? "\(cameraName) battery critical" : "\(cameraName) battery low",
                           message: "Battery at \(reading.valueText).",
                           date: now)
    }

    mutating func evaluate(card reading: CardSpaceReading, cameraKey: String, cameraName: String, now: Date = Date()) -> CameraAlert? {
        let key = cameraKey + "|card"
        guard now.timeIntervalSince(reading.date) <= thresholds.staleAfter, let used = reading.usedFraction else { return nil }
        let current = levels[key] ?? 0
        var target: Int
        if used >= thresholds.cardFullFraction {
            target = 2
        } else if used >= thresholds.cardNearlyFullFraction {
            target = 1
        } else {
            target = 0
        }
        if target < current {
            var level = current
            while level > target {
                let threshold = level == 2 ? thresholds.cardFullFraction : thresholds.cardNearlyFullFraction
                guard used <= threshold - thresholds.cardHysteresis else { break }
                level -= 1
            }
            target = level
        }
        levels[key] = target
        guard target > current else { return nil }
        let full = target == 2
        return CameraAlert(cameraKey: cameraKey, cameraName: cameraName,
                           kind: full ? .cardFull : .cardNearlyFull,
                           severity: full ? .critical : .warning,
                           title: full ? "\(cameraName) card full" : "\(cameraName) card nearly full",
                           message: "\(ImportFormat.bytes(reading.freeBytes)) free of \(ImportFormat.bytes(reading.totalBytes)).",
                           date: now)
    }

    /// Forget a camera's state (e.g. after it disconnects for good).
    mutating func reset(cameraKey: String) {
        levels = levels.filter { !$0.key.hasPrefix(cameraKey + "|") }
    }
}
