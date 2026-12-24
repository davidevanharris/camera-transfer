import SwiftUI

/// Where the one Cull settings page (`CullTuningView`) is shown: as Cull's sheet, or pushed in Settings.
enum CullSettingsPresentation: Equatable {
    /// Cull's "Cull Options…" sheet: its own navigation stack and a Close button.
    case sheet
    /// Settings › Cull Settings: pushed onto Settings' stack, Back instead of Close.
    case page

    var title: String {
        switch self {
        case .sheet: "Cull Options"
        case .page: "Cull Settings"
        }
    }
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

extension Optional where Wrapped == CullSessionModel {
    /// Re-ranks the given session (Cull's sheet). From Settings there is none: tell the Cull tab, which
    /// re-ranks its open cull; a cull opened later reads the settings when it starts.
    @MainActor
    func applyTuning() {
        if let session = self {
            session.applyTuning()
        } else {
            NotificationCenter.default.post(name: .cullTuningChangedInSettings, object: nil)
        }
    }
}
