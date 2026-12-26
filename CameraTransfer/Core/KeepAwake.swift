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

    /// Screens that keep the screen on for themselves (Cull's analysis, the format check) without an
    /// activity of their own. They go through here so that one of them ending never lets the screen
    /// lock while an import still runs (they used to set the idle timer directly).
    private(set) static var holders: Set<String> = []

    static func begin(_ reason: Reason) {
        let wasOn = isKeepingAwake
        active.insert(reason)
        if !wasOn { apply(true) }
        // The activity pill: "something of this kind is running" (richer reports replace it).
        if reportsActivity { ActivityCenter.shared.update(ActivityKind.from(reason), source: .keepAwake) }
        LiveActivityKeepAwake.began(reason)
    }

    static func end(_ reason: Reason) {
        guard active.remove(reason) != nil else { return }
        if !isKeepingAwake { apply(false) }
        if reportsActivity { ActivityCenter.shared.end(ActivityKind.from(reason), source: .keepAwake) }
        LiveActivityKeepAwake.ended(reason)
    }

    /// Keeps the screen on for `owner` (no activity pill).
    static func hold(_ owner: String) {
        let wasOn = isKeepingAwake
        holders.insert(owner)
        if !wasOn { apply(true) }
    }

    static func release(_ owner: String) {
        guard holders.remove(owner) != nil else { return }
        if !isKeepingAwake { apply(false) }
    }

    static var isKeepingAwake: Bool { !active.isEmpty || !holders.isEmpty }
}
