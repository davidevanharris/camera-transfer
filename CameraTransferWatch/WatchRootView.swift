import SwiftUI

/// Pages you move between with the Digital Crown: what is running, what you can do about it, batteries.
struct WatchRootView: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        TabView {
            StatusPage()
            if (store.status?.visibleJobs(at: Date()).count ?? 0) > 1 {
                JobsPage()
            }
            ControlsPage()
            BatteriesPage()
        }
        .tabViewStyle(.verticalPage)
    }
}

/// How a presentation is coloured. Dim states (old numbers) are grey; Always-On lowers brightness further.
func watchTint(for tone: WatchJobPresentation.Tone) -> Color {
    switch tone {
    case .normal: return .accentColor
    case .good: return .green
    case .attention: return .orange
    case .dim: return .gray
    }
}
