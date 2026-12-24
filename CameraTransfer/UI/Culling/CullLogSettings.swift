import SwiftUI

/// Where Settings finds the Cull Log: the Cull tab's own session registers itself when it appears. Weak, so
/// Settings never keeps a session alive; nil until the Cull tab has been shown in this launch.
@MainActor
enum CullLogCenter {
    static weak var tabSession: CullSessionModel?
}

/// Settings › Logs and Troubleshooting › Cull Log, beside the Import Log.
@MainActor
struct CullLogSettingsLink: View {
    var body: some View {
        NavigationLink {
            CullLogPage()
        } label: {
            SettingsLabel(title: "Cull Log", symbol: "rectangle.stack.badge.minus", tint: .gray)
        }
    }
}

@MainActor
private struct CullLogPage: View {
    var body: some View {
        let session = CullLogCenter.tabSession
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.s) {
                DebugLogView(lines: session?.log ?? [], title: "Cull Log",
                             onClear: session.map { model -> () -> Void in { model.clearLog() } }, startsExpanded: true)
                Text(session == nil
                     ? "Open the Cull tab to start the Cull Log."
                     : "The Cull Log covers the Cull tab since the app was opened.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle("Cull Log")
        .navigationBarTitleDisplayMode(.inline)
    }
}
