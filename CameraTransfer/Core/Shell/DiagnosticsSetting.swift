import Foundation

/// Settings › Advanced › Diagnostics: one switch, off by default, that shows the tools meant for troubleshooting
/// and tuning (score numbers in a photo's Details, the Assessment Lab, the responsiveness line, the species
/// benchmark and experimental features). Logs do not depend on it: they are always in Logs and Troubleshooting.
/// Pure reads of the defaults, so the gating is tested without a screen.
enum DiagnosticsSetting {
    static let key = "showDiagnostics"
    static let title = "Diagnostics"
    static let footer = "Shows tools for troubleshooting: score numbers in a photo's Details, the Assessment Lab, the responsiveness line, the species benchmark and experimental features. Logs are always in Logs and Troubleshooting."

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    /// An experimental or lab switch takes effect only while Diagnostics is on, so turning Diagnostics off
    /// hides the feature as well as its switch.
    static func allows(_ settingKey: String, _ defaults: UserDefaults = .standard) -> Bool {
        isOn(defaults) && defaults.bool(forKey: settingKey)
    }
}
