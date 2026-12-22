import SwiftUI

/// Settings › Appearance: the app follows the system by default; Cull's review is always dark.
enum ShellAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    static let key = "appAppearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// For the segmented control.
    var shortTitle: String { self == .system ? "System" : title }

    /// nil follows the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// A setting's title with its one-line explanation underneath.
struct SettingText: View {
    let title: String
    let explanation: String
    /// Search results: where the setting lives ("Advanced › Sony A7CR Receiver").
    var path: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
            if let path {
                Text(path)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !explanation.isEmpty {
                Text(explanation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Offers Undo for each settings change. A change made by Undo itself is not offered again.
@MainActor
enum SettingsUndo {
    private static var restoring: Set<String> = []

    static func record(key: String, title: String, restore: @escaping @MainActor () -> Void) {
        if restoring.remove(key) != nil { return }
        UndoCenter.shared.post(title) {
            restoring.insert(key)
            restore()
            // Bindings that change no observed value never call back: clear the mark soon after.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                restoring.remove(key)
            }
        }
    }
}

/// Settings › Advanced: pages most people never need, each with a one-line explanation.
struct AdvancedSettingsPage: View {
    @AppStorage(DiagnosticsSetting.key) private var diagnostics = false

    var body: some View {
        Form {
            Section {
                NavigationLink(value: SettingsRoute.sonyReceiver) {
                    SettingText(title: "Camera Receiver", explanation: SettingsCatalog.explanation("sonyReceiver"))
                }
                NavigationLink(value: SettingsRoute.downloadHistory) {
                    SettingText(title: "Reset Download History", explanation: SettingsCatalog.explanation("downloadHistory"))
                }
                NavigationLink(value: SettingsRoute.firmware) {
                    SettingText(title: "Firmware", explanation: SettingsCatalog.explanation("firmware"))
                }
                NavigationLink(value: SettingsRoute.diagnostics) {
                    SettingText(title: "Logs and Troubleshooting", explanation: SettingsCatalog.explanation("diagnostics"))
                }
            } footer: {
                Text("You don't need these for everyday use. Nothing here deletes photos or videos.")
            }
            Section {
                Toggle(DiagnosticsSetting.title, isOn: $diagnostics)
            } footer: {
                Text(DiagnosticsSetting.footer)
            }
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
    }
}
