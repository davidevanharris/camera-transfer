import Foundation

/// Whether the three-screen welcome shows: once, on the first launch of a new install. People who used
/// the app before this welcome existed are not shown it (they can open it from Settings › Help).
enum WelcomeGate {
    static let seenKey = "welcomeSeen"

    /// Call at launch before any default is registered or generated. A stored FTP password (made on the
    /// first launch of every earlier version) means the app was used before.
    static func prepare(_ defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: seenKey) == nil else { return }
        let usedBefore = defaults.object(forKey: SettingsKey.ftpPassword) != nil
        defaults.set(usedBefore, forKey: seenKey)
    }

    static func shouldShow(_ defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: seenKey)
    }

    static func markSeen(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: seenKey)
    }
}
