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

/// Settings › Advanced: switches most people never need, each with a one-line explanation.
struct AdvancedSettingsPage: View {
    @AppStorage(AutoTransferSettings.allowUnknownCameraBatteryKey) private var allowUnknownCameraBattery = true
    @AppStorage(AutoTransferSettings.keepCopyKey) private var keepCopy = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $allowUnknownCameraBattery) {
                    SettingText(title: "Also When the Camera Battery Is Unknown",
                                explanation: SettingsCatalog.explanation(SettingsCatalog.unknownBattery))
                }
                Toggle(isOn: $keepCopy) {
                    SettingText(title: "Keep a Copy in This App",
                                explanation: SettingsCatalog.explanation(SettingsCatalog.keepCopy))
                }
            } header: {
                Text("Auto-transfer")
            } footer: {
                Text("Without a copy, this app's own file is removed once the photo is in Photos.")
            }
            Section {
                NavigationLink(value: SettingsRoute.sonyReceiver) {
                    SettingText(title: "Sony A7CR Receiver", explanation: SettingsCatalog.explanation("sonyReceiver"))
                }
                NavigationLink(value: SettingsRoute.downloadHistory) {
                    SettingText(title: "Wi-Fi Download History", explanation: SettingsCatalog.explanation("downloadHistory"))
                }
                NavigationLink(value: SettingsRoute.diagnostics) {
                    SettingText(title: "Diagnostics", explanation: SettingsCatalog.explanation("diagnostics"))
                }
            } footer: {
                Text("You don't need these for everyday use. Nothing here deletes photos.")
            }
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: allowUnknownCameraBattery) { old, new in
            SettingsUndo.record(key: AutoTransferSettings.allowUnknownCameraBatteryKey,
                                title: new ? "Turned on Unknown Battery" : "Turned off Unknown Battery") {
                UserDefaults.standard.set(old, forKey: AutoTransferSettings.allowUnknownCameraBatteryKey)
            }
        }
        .onChange(of: keepCopy) { old, new in
            SettingsUndo.record(key: AutoTransferSettings.keepCopyKey,
                                title: new ? "Turned on Keep a Copy" : "Turned off Keep a Copy") {
                UserDefaults.standard.set(old, forKey: AutoTransferSettings.keepCopyKey)
            }
        }
    }
}
