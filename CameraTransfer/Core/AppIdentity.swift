import Foundation
import UIKit

/// The app's name as people see it on the Home Screen and in iOS Settings, read from the bundle
/// (CFBundleDisplayName), so messages that tell people where to look can never name a different app.
/// Every user-visible mention of the app's name goes through here.
enum AppIdentity {
    /// Used only when the bundle carries no name at all (never in a shipped build).
    static let fallbackName = "Photo Super App"

    /// Pure, for tests: the display name from an Info dictionary.
    static func name(from info: [String: Any]?) -> String {
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = (info?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return fallbackName
    }

    /// The Home Screen name, for example "Photo Super App".
    static var displayName: String {
        let localized = Bundle.main.localizedInfoDictionary
        let merged = (Bundle.main.infoDictionary ?? [:]).merging(localized ?? [:]) { _, new in new }
        return name(from: merged)
    }

    /// "iPhone" or "iPad", as the Files app and iOS Settings call this device.
    static var deviceWord: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    /// Pure, for tests: "Files › On My iPad › Photo Super App › Sony A7CR".
    static func filesPath(_ components: [String] = [], appName: String, device: String) -> String {
        (["Files", "On My \(device)", appName] + components).joined(separator: " \u{203A} ")
    }

    /// Where the app's own folder is in the Files app, optionally with sub-folders.
    static func filesPath(_ components: String...) -> String {
        filesPath(components, appName: displayName, device: deviceWord)
    }

    /// Pure, for tests: the iOS Settings path for a permission ("Settings › Privacy & Security › Photos").
    static func settingsPath(_ permission: String) -> String {
        "Settings \u{203A} Privacy & Security \u{203A} \(permission)"
    }
}
