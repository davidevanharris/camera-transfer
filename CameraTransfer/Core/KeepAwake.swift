import UIKit

/// Keeps the screen from auto-locking while long work runs (imports, wireless downloads, the
/// Sony receiver, finding and saving video clips, video editor exports). iOS suspends the app soon after the screen
/// locks, which stops an import, so
/// the idle timer is switched off for as long as at least one reason is active.
@MainActor
enum KeepAwake {
    enum Reason: String, CaseIterable {
        case cardImport, cullImport, wirelessDownload, sonyReceiver, backup, clipFinder, storyEdit, libraryTools, videoExport
    }

    private(set) static var active: Set<Reason> = []

    /// Injectable for tests; the default changes the real idle timer.
    static var apply: (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 }

    /// Reports each reason to the activity pill (`ActivityCenter`).
    static var reportsActivity = true

    static func begin(_ reason: Reason) {
        let wasEmpty = active.isEmpty
        active.insert(reason)
        if wasEmpty { apply(true) }
        // The activity pill: "something of this kind is running" (richer reports replace it).
        if reportsActivity { ActivityCenter.shared.update(ActivityKind.from(reason), source: .keepAwake) }
        LiveActivityKeepAwake.began(reason)
    }

    static func end(_ reason: Reason) {
        guard active.remove(reason) != nil else { return }
        if active.isEmpty { apply(false) }
        if reportsActivity { ActivityCenter.shared.end(ActivityKind.from(reason), source: .keepAwake) }
        LiveActivityKeepAwake.ended(reason)
    }

    static var isKeepingAwake: Bool { !active.isEmpty }
}
