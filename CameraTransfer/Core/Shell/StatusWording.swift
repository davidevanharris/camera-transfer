import Foundation

/// The app's one status language (docs/STATUS-LANGUAGE.md; design spec v2 "OperationStatus"). Ten
/// states, each always shown as a symbol plus a word, never by colour alone. Colour is on the icon only:
/// accent for preparing and running, grey for waiting, paused, stopped and nothing new, amber for needs
/// you and partly done, red only for "Couldn't …", green for done (something was added or made).
enum StatusKind: String, CaseIterable, Equatable, Sendable {
    case preparing
    case waiting
    case running
    case paused
    case needsYou
    case couldnt
    case partlyDone
    case done
    case nothingNew
    case stopped

    /// The word shown next to the symbol (screens may give a more specific one: "Importing",
    /// "Couldn't Read Card A").
    var word: String {
        switch self {
        case .preparing: return "Preparing"
        case .waiting: return "Waiting"
        case .running: return "Running"
        case .paused: return "Paused"
        case .needsYou: return "Needs You"
        case .couldnt: return "Couldn't Finish"
        case .partlyDone: return "Partly Done"
        case .done: return "Done"
        case .nothingNew: return "Nothing New"
        case .stopped: return "Stopped"
        }
    }

    /// SF Symbol (running and preparing draw a progress indicator instead where they can).
    var symbol: String {
        switch self {
        case .preparing: return "circle.dotted"
        case .waiting: return "clock.fill"
        case .running: return "arrow.triangle.2.circlepath.circle.fill"
        case .paused: return "pause.circle.fill"
        case .needsYou: return "exclamationmark.circle.fill"
        case .couldnt: return "xmark.octagon.fill"
        case .partlyDone: return "circle.lefthalf.filled"
        case .done: return "checkmark.circle.fill"
        case .nothingNew: return "minus.circle.fill"
        case .stopped: return "stop.circle.fill"
        }
    }

    /// Order for the activity pill: what needs attention first, results last.
    var priority: Int {
        switch self {
        case .needsYou: return 0
        case .couldnt: return 1
        case .running: return 2
        case .preparing: return 3
        case .waiting: return 4
        case .paused: return 5
        case .partlyDone: return 6
        case .done: return 7
        case .nothingNew: return 8
        case .stopped: return 9
        }
    }

    /// Results stay on the pill for a few seconds, then leave.
    var isResult: Bool { [.done, .partlyDone, .nothingNew, .stopped].contains(self) }
}

/// The spec's name for the same type.
typealias OperationStatus = StatusKind

/// Short wording shared by every screen (the table in docs/STATUS-LANGUAGE.md).
enum StatusWording {
    /// "Importing photos · 12 of 80"; the verb alone when the total is not known yet. The verb names its
    /// object ("Identifying wildlife", not "Identifying"), so the pill says what is being counted.
    static func progress(verb: String, done: Int, total: Int) -> String {
        total > 0 ? "\(verb) \u{00B7} \(done.formatted()) of \(total.formatted())" : verb
    }

    /// "2 running" (kept for callers that only know a count).
    static func running(count: Int) -> String {
        "\(count.formatted()) running"
    }

    /// The collapsed activity pill for several activities, from their real states: "2 running",
    /// "1 running, 1 paused", "Needs you", "1 needs you, 2 more", "Done". Never "running" for an
    /// activity that is paused, waiting for you or finished.
    static func collapsed(_ statuses: [StatusKind]) -> String? {
        guard !statuses.isEmpty else { return nil }
        enum Group: Int, CaseIterable { case needsYou, running, waiting, paused, done }
        func group(_ kind: StatusKind) -> Group {
            switch kind {
            case .needsYou, .couldnt: return .needsYou
            case .running, .preparing: return .running
            case .waiting: return .waiting
            case .paused: return .paused
            case .done, .partlyDone, .nothingNew, .stopped: return .done
            }
        }
        var counts: [Group: Int] = [:]
        for kind in statuses { counts[group(kind), default: 0] += 1 }
        let present = Group.allCases.filter { (counts[$0] ?? 0) > 0 }
        func part(_ group: Group) -> String {
            let n = counts[group] ?? 0
            switch group {
            case .needsYou: return n == 1 ? "1 needs you" : "\(n) need you"
            case .running: return "\(n) running"
            case .waiting: return "\(n) waiting"
            case .paused: return "\(n) paused"
            case .done: return "\(n) done"
            }
        }
        if present.count == 1, let only = present.first {
            switch only {
            case .needsYou: return statuses.count == 1 ? "Needs You" : part(.needsYou).capitalizedFirst
            case .done: return "Done"
            default: return part(only)
            }
        }
        if present.count == 2 {
            return "\(part(present[0])), \(part(present[1]))"
        }
        let rest = statuses.count - (counts[present[0]] ?? 0)
        return "\(part(present[0])), \(rest) more"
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
        case .finished:
            return entry.imported > 0 ? .done : .nothingNew
        case .finishedWithProblems:
            return entry.imported > 0 ? .partlyDone : .couldnt
        case .stopped:
            switch entry.stopReason {
            case .storageFull?, .photosAccess?, .folderAccess?, .sourceDisconnected?: return .needsYou
            case .systemPaused?: return entry.remaining > 0 ? .paused : .stopped
            default: return .stopped
            }
        case .interrupted: return entry.remaining > 0 ? .paused : .needsYou
        }
    }

    /// One short line under the status word for a history entry.
    static func detail(for entry: ImportHistoryEntry) -> String? {
        switch entry.outcome {
        case .finished: return nil
        case .finishedWithProblems: return entry.notImported == 1 ? "1 item couldn't be imported" : "\(entry.notImported.formatted()) items couldn't be imported"
        case .stopped, .interrupted:
            return entry.remaining > 0 ? "\(entry.remaining.formatted()) left to import" : nil
        }
    }
}

/// One rule for a name the person or a device chose (card, album, camera label, folder, story) inside a
/// sentence: it goes in curly quotes, so it never runs into the words around it ("in the album 2025 Move
/// to Lightroom later if upgrade storage." read as one sentence). Generic stand-ins ("the card") and
/// names already quoted are left as they are.
enum NameInText {
    static func quoted(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return name }
        if trimmed.hasPrefix("\u{201C}") || trimmed.hasPrefix("\"") { return trimmed }
        let lower = trimmed.lowercased()
        for generic in ["the ", "this ", "your ", "a "] where lower.hasPrefix(generic) { return trimmed }
        // A stand-in used when the card has no name of its own is a plain word, not a name.
        if ["memory card", "card", "camera"].contains(lower) { return trimmed }
        return "\u{201C}\(trimmed)\u{201D}"
    }
}
