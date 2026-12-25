import Foundation
import ActivityKit

// Compiled into both the app (which starts, updates and ends the activity) and the
// CameraTransferLiveActivity widget extension (which only draws it). ActivityKit matches the two by
// this type, so it lives in one shared folder that both targets include.
//
// Local updates only: the app never asks for a push token and nothing here touches the network.

/// A Live Activity for long work: imports, Wi-Fi downloads, culling analysis, RAW pairing, backup.
struct ImportActivityAttributes: ActivityAttributes {
    /// What kind of work; only picks the symbol.
    enum Kind: String, Codable, Hashable, Sendable {
        case importing
        case wireless
        case analysis
        case pairing
        case backup
        case editing
        case video
        case library
        case other

        var symbolName: String {
            switch self {
            case .importing: return "square.and.arrow.down"
            case .wireless: return "wifi"
            case .analysis: return "sparkles"
            case .pairing: return "link"
            case .backup: return "externaldrive"
            case .editing: return "wand.and.stars"
            case .video: return "film"
            case .library: return "chart.bar.xaxis"
            case .other: return "photo.on.rectangle"
            }
        }
    }

    enum RunState: String, Codable, Hashable, Sendable {
        case running
        /// Stopped for now (the app went to the background); it carries on when the app is open again.
        case paused
        /// Waiting for the user (a question, a permission, items that failed).
        case needsYou
        /// Final: finished.
        case done
        /// Final: stopped before the end.
        case stopped

        var isFinal: Bool { self == .done || self == .stopped }

        var label: String {
            switch self {
            case .running: return "Running"
            case .paused: return "Paused"
            case .needsYou: return "Needs you"
            case .done: return "Done"
            case .stopped: return "Stopped"
            }
        }

        var symbolName: String? {
            switch self {
            case .running: return nil
            case .paused: return "pause.circle.fill"
            case .needsYou: return "exclamationmark.circle.fill"
            case .done: return "checkmark.circle.fill"
            case .stopped: return "stop.circle.fill"
            }
        }
    }

    struct ContentState: Codable, Hashable, Sendable {
        /// "Importing from OM-3".
        var title: String
        /// "120 of 800 · About 14 min left", "Checking for duplicates".
        var phase: String
        /// Items done and in total; total 0 = no count.
        var done: Int
        var total: Int
        /// 0...1 when the work measures progress some other way (bytes); nil = use done/total.
        var fraction: Double?
        /// When the work should end, if an estimate exists (drawn as a countdown).
        var estimatedEnd: Date?
        var state: RunState

        init(title: String, phase: String = "", done: Int = 0, total: Int = 0, fraction: Double? = nil,
             estimatedEnd: Date? = nil, state: RunState = .running) {
            self.title = title
            self.phase = phase
            self.done = done
            self.total = total
            self.fraction = fraction
            self.estimatedEnd = estimatedEnd
            self.state = state
        }

        /// 0...1, or nil when the work has no measurable progress (an indeterminate bar).
        var progress: Double? {
            if state == .done { return 1 }
            if let fraction, fraction.isFinite { return min(1, max(0, fraction)) }
            if total > 0 { return min(1, max(0, Double(done) / Double(total))) }
            return nil
        }

        /// "1,120 of 1,800", nil without a count.
        var countLine: String? {
            guard total > 0 else { return nil }
            return "\(Self.grouped(min(max(0, done), total))) of \(Self.grouped(total))"
        }

        /// "120/800" for the narrow compact slot.
        var shortCount: String? {
            guard total > 0 else { return nil }
            return "\(min(max(0, done), total))/\(total)"
        }

        /// The count beside the detail line: only while the work runs or is paused (a result says it in words).
        var showsCountBesideDetail: Bool {
            state == .running || state == .paused
        }

        /// Thousands grouped with commas, the same as the app's own lines (JobStatusRules.grouped).
        static func grouped(_ value: Int) -> String {
            let digits = String(max(0, value))
            var out = ""
            for (index, character) in digits.reversed().enumerated() {
                if index > 0, index % 3 == 0 { out.append(",") }
                out.append(character)
            }
            return String(out.reversed())
        }

        /// "42%", nil when indeterminate.
        var percentText: String? {
            guard let progress else { return nil }
            return "\(Int((progress * 100).rounded(.down)))%"
        }

        /// A countdown is shown only while running and only for an end in the future.
        func showsCountdown(now: Date) -> Bool {
            guard state == .running, let estimatedEnd else { return false }
            return estimatedEnd > now
        }
    }

    var kind: Kind
}
