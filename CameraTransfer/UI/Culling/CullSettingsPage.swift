import SwiftUI

/// Where the one Cull settings page (`CullTuningView`) is shown: as Cull's sheet, or pushed in Settings.
/// Both are titled "Cull Settings"; only the navigation differs.
enum CullSettingsPresentation: Equatable {
    /// Cull's "Cull Settings…" sheet: its own navigation stack and a Close button.
    case sheet
    /// Settings › Cull Settings: pushed onto Settings' stack, Back instead of Close.
    case page

    /// The page's one title, the same from Cull and from Settings.
    static let title = "Cull Settings"

    var title: String { Self.title }
}

/// A navigation stack for the sheet; nothing extra when the page is pushed inside Settings (a stack
/// inside a stack would break Back).
struct CullSettingsNavigation<Content: View>: View {
    let presentation: CullSettingsPresentation
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch presentation {
        case .sheet: NavigationStack { content() }
        case .page: content()
        }
    }
}

extension Notification.Name {
    /// Posted when Settings › Cull Settings changes the tuning; the Cull tab re-ranks its open cull.
    static let cullTuningChangedInSettings = Notification.Name("CullTuningChangedInSettings")
}

/// One re-rank per change. Cull's sheet re-ranks its own session; Settings has none, so it tells the Cull
/// tab (`cullTuningChangedInSettings`), which re-ranks its open cull; a cull opened later reads the
/// settings when it starts. Changes made in the same update (Reset to defaults sets about ten values) are
/// joined into one re-rank on the next turn of the main loop.
@MainActor
enum CullTuningChange {
    private static weak var pendingSession: CullSessionModel?
    private static var pendingBroadcast = false
    private static var scheduled = false

    /// A tuning value changed on the page; `session` is the sheet's session, nil from Settings.
    static func apply(to session: CullSessionModel?) {
        if let session { pendingSession = session } else { pendingBroadcast = true }
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor in flush() }
    }

    /// Re-ranks (or tells the Cull tab) once for everything asked since the last flush. Safe to call again:
    /// with nothing pending it does nothing.
    static func flush() {
        scheduled = false
        let session = pendingSession
        let broadcast = pendingBroadcast
        pendingSession = nil
        pendingBroadcast = false
        session?.applyTuning()
        if broadcast { NotificationCenter.default.post(name: .cullTuningChangedInSettings, object: nil) }
    }
}
