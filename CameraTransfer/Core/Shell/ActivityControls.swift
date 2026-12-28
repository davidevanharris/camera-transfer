import Foundation

/// The controls the activity pill offers for an import: a second place to reach actions the Import screen
/// already has (`ImporterModel.pause()`, `resume()`, `endImport()`). Nothing here is new behaviour.
/// Pause and Resume are direct; End Import… sits in the pill's menu and always asks first.
enum ActivityControl: Equatable, Sendable {
    case pause
    case resume
    case endImport

    /// Button or menu title (title case; ending always continues with a confirmation).
    var title: String {
        switch self {
        case .pause: return "Pause"
        case .resume: return "Resume"
        case .endImport: return "End Import\u{2026}"
        }
    }

    var symbol: String {
        switch self {
        case .pause: return "pause.fill"
        case .resume: return "play.fill"
        case .endImport: return "stop.fill"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .pause: return "Pause Import"
        case .resume: return "Resume Import"
        case .endImport: return "End Import"
        }
    }

    /// Ending is the only one that needs a confirmation.
    var asksFirst: Bool { self == .endImport }
}

enum ActivityControls {
    /// The import's own report (the importer model, not a background task or a keep-awake reason).
    static func isImportOwnedByImporter(_ item: ActivityItem) -> Bool {
        (item.kind == .cardImport || item.kind == .addingToPhotos) && item.source == .model && item.instance.isEmpty
    }

    /// What the pill offers for one activity: Pause (or Resume when paused) first, then End Import….
    /// Nothing for finished states or other kinds of work.
    static func controls(for item: ActivityItem) -> [ActivityControl] {
        guard isImportOwnedByImporter(item) else { return [] }
        switch item.status {
        case .running, .preparing, .waiting: return [.pause, .endImport]
        case .paused: return [.resume, .endImport]
        default: return []
        }
    }

    /// The pill shows controls only when one activity is on it (several: the list has them per row).
    static func controls(forPill items: [ActivityItem]) -> [ActivityControl] {
        items.count == 1 ? controls(for: items[0]) : []
    }

    /// The paused import's line: "Paused · 22 left to import" (STATUS-LANGUAGE).
    static func pausedTitle(left: Int) -> String {
        left > 0 ? "Paused \u{00B7} \(left.formatted()) left to import" : "Paused"
    }
}
