import Foundation
import Observation
import UIKit

// App-wide Undo: a screen posts a reversible action ("Deleted 3 files") and the Undo banner at the
// bottom offers to reverse it for a few seconds. One action at a time: posting a new one, or the time
// running out, commits the previous one (its `commit` runs, for example to really remove held files).
// Shake to undo is off app-wide (CameraTransferApp sets it); the banner, ⌘Z while it shows, and
// VoiceOver's announcement are the ways in.
//
// Adopting it is one call after the change is made:
//   UndoCenter.shared.post("Rejected 4 photos") { session.restore(previous) }

struct UndoAction: Identifiable {
    let id = UUID()
    /// What happened, past tense: "Deleted 3 files", "Turned off Keep a Copy".
    var title: String
    /// Reverses the change.
    var undo: @MainActor () -> Void
    /// Runs once the action can no longer be undone (timeout or replaced). Optional.
    var commit: (@MainActor () -> Void)?
    /// The undo finishes later and reports its own outcome with `reportUndoOutcome` (for example
    /// files moved back on a background queue): nothing says "Undone" before that.
    var reportsOutcomeLater = false
}

@MainActor
@Observable
final class UndoCenter {
    static let shared = UndoCenter()

    /// How long the banner offers Undo (design rules v2: 8 s; the owner's brief said 6 s).
    static let standardDuration: TimeInterval = 8
    /// With VoiceOver on, more time to reach the button after the announcement.
    static let voiceOverDuration: TimeInterval = 20

    /// The action the banner shows (nil: no banner).
    private(set) var current: UndoAction?
    /// The last outcome, for the banner's short confirmation ("Undone").
    private(set) var lastUndoneTitle: String?
    /// An undo's reported outcome the banner shows for a few seconds when no offer is on screen
    /// ("Photos did not take them out of the album…"): it was only announced to VoiceOver, so a refusal
    /// by Photos showed nothing at all.
    private(set) var outcomeNote: String?
    /// Whether the banner draws anything (an offer or an outcome note): the room it needs at the bottom
    /// is reserved for both, so the note never covers a screen's bottom buttons.
    var reservesBottomRoom: Bool { current != nil || outcomeNote != nil }
    /// How long the outcome stays (tests use 0 and call `clearOutcomeNote`).
    @ObservationIgnored var outcomeNoteDuration: TimeInterval = 4
    @ObservationIgnored private var noteTimer: Task<Void, Never>?

    @ObservationIgnored var duration: () -> TimeInterval = {
        UIAccessibility.isVoiceOverRunning ? UndoCenter.voiceOverDuration : UndoCenter.standardDuration
    }
    /// VoiceOver announcement (injectable for tests).
    @ObservationIgnored var announce: (String) -> Void = { text in
        UIAccessibility.post(notification: .announcement, argument: text)
    }
    /// Waits out the countdown (injectable for tests, which then need no real time).
    @ObservationIgnored var wait: (TimeInterval) async -> Void = { seconds in
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// The countdown running now (for tests).
    var countdown: Task<Void, Never>? { timer }
    /// Set while the timer is held (the banner has VoiceOver focus or a finger on it).
    @ObservationIgnored private var holds = 0

    init() {}

    /// Offers Undo for a change that was just made.
    func post(_ title: String, commit: (@MainActor () -> Void)? = nil, undo: @escaping @MainActor () -> Void) {
        commitCurrent()
        lastUndoneTitle = nil
        clearOutcomeNote()
        current = UndoAction(title: title, undo: undo, commit: commit)
        announce("\(title). Undo available.")
        restartTimer()
    }

    /// Offers Undo for a change whose undo finishes later and then calls `reportUndoOutcome` with what
    /// really happened ("Undone" is said only by that report, never in advance).
    func postReportingOutcome(_ title: String, commit: (@MainActor () -> Void)? = nil,
                              undo: @escaping @MainActor () -> Void) {
        post(title, commit: commit, undo: undo)
        current?.reportsOutcomeLater = true
    }

    /// Reverses the current action.
    func undoCurrent() {
        guard let action = current else { return }
        timer?.cancel()
        current = nil
        holds = 0
        action.undo()
        guard !action.reportsOutcomeLater else { return }
        lastUndoneTitle = action.title
        announce("Undone")
    }

    /// Takes the offer away without undoing or committing anything: its change was undone another way.
    /// Only the action with this id; a newer offer stays.
    func withdraw(id: UUID) {
        guard current?.id == id else { return }
        timer?.cancel()
        timer = nil
        current = nil
        holds = 0
    }

    /// The outcome of an undo posted with `postReportingOutcome`, in words that are true
    /// ("Undone. All 3 items are back." only when they are).
    /// `shows` false: the screen says it itself (no second copy in the banner).
    func reportUndoOutcome(_ text: String, shows: Bool = true) {
        lastUndoneTitle = text
        announce(text)
        guard shows, current == nil else { return }
        outcomeNote = text
        noteTimer?.cancel()
        let seconds = outcomeNoteDuration
        guard seconds > 0 else { return }
        let wait = self.wait
        noteTimer = Task { @MainActor [weak self] in
            await wait(seconds)
            guard !Task.isCancelled, let self, self.outcomeNote == text else { return }
            self.outcomeNote = nil
        }
    }

    func clearOutcomeNote() {
        noteTimer?.cancel()
        noteTimer = nil
        outcomeNote = nil
    }

    /// Hides the banner and keeps the change.
    func dismiss() {
        commitCurrent()
    }

    /// Time ran out (also called by tests).
    func expire() {
        commitCurrent()
    }

    /// Whether the countdown is held now (for tests).
    var isHeld: Bool { holds > 0 }

    /// Pauses the countdown while the banner is being used (VoiceOver focus, a finger on it).
    func hold(_ holding: Bool) {
        holds = max(0, holds + (holding ? 1 : -1))
        if holds == 0, current != nil { restartTimer() } else { timer?.cancel() }
    }

    private func commitCurrent() {
        timer?.cancel()
        timer = nil
        // The banner that held the countdown is gone with its action; a finger or VoiceOver focus that
        // was on it may never report letting go, so a stale hold must not stop the next banner's timer.
        holds = 0
        guard let action = current else { return }
        current = nil
        action.commit?()
    }

    private func restartTimer() {
        timer?.cancel()
        let seconds = duration()
        guard seconds > 0 else { return }
        let id = current?.id
        let wait = self.wait
        timer = Task { @MainActor [weak self] in
            await wait(seconds)
            guard !Task.isCancelled, let self, self.current?.id == id, self.holds == 0 else { return }
            self.expire()
        }
    }
}
