import Foundation

/// The app's one status language (docs/STATUS-LANGUAGE.md). Four states, each always shown as a symbol
/// plus a word, never by colour alone:
/// - done: green check, "Done"
/// - paused: amber pause, "Paused"
/// - needsYou: red exclamation mark, "Needs you"
/// - running: accent progress, "Running" (or a verb with a count: "Importing 12 of 80")
enum StatusKind: String, CaseIterable, Equatable, Sendable {
    case done
    case paused
    case needsYou
    case running

    /// The one word shown next to the symbol.
    var word: String {
        switch self {
        case .done: return "Done"
        case .paused: return "Paused"
        case .needsYou: return "Needs you"
        case .running: return "Running"
        }
    }

    /// SF Symbol (filled, so it reads at small sizes).
    var symbol: String {
        switch self {
        case .done: return "checkmark.circle.fill"
        case .paused: return "pause.circle.fill"
        case .needsYou: return "exclamationmark.circle.fill"
        case .running: return "arrow.triangle.2.circlepath.circle.fill"
        }
    }
}

/// Short wording shared by every screen (the table in docs/STATUS-LANGUAGE.md).
enum StatusWording {
    /// "Importing 12 of 80"; "Importing" when the total is not known yet.
    static func progress(verb: String, done: Int, total: Int) -> String {
        total > 0 ? "\(verb) \(done) of \(total)" : verb
    }

    /// "2 running" for the collapsed activity pill.
    static func running(count: Int) -> String {
        "\(count) running"
    }

    /// Percentage for VoiceOver ("45 percent").
    static func percent(_ fraction: Double) -> String {
        guard fraction.isFinite else { return "" }
        let value = Int((min(max(fraction, 0), 1) * 100).rounded())
        return "\(value) percent"
    }

    /// The status of a finished, stopped or interrupted import or Wi-Fi session.
    static func kind(for entry: ImportHistoryEntry) -> StatusKind {
        switch entry.outcome {
        case .finished: return .done
        case .finishedWithProblems: return .needsYou
        case .stopped:
            switch entry.stopReason {
            case .storageFull?, .photosAccess?, .folderAccess?: return .needsYou
            default: return .paused
            }
        case .interrupted: return entry.remaining > 0 ? .paused : .needsYou
        }
    }

    /// One short line under the status word for a history entry.
    static func detail(for entry: ImportHistoryEntry) -> String? {
        switch entry.outcome {
        case .finished: return nil
        case .finishedWithProblems: return entry.notImported == 1 ? "1 item didn't import" : "\(entry.notImported) items didn't import"
        case .stopped, .interrupted:
            return entry.remaining > 0 ? "\(entry.remaining) left to import" : nil
        }
    }
}
