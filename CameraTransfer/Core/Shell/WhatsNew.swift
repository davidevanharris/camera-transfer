import Foundation

/// One release in docs/WHATS-NEW.json (bundled as WHATS-NEW.json): what changed and what is still
/// unverified on real hardware.
struct WhatsNewEntry: Codable, Equatable, Identifiable, Sendable {
    var version: String
    var title: String
    var changes: [String]
    var unverified: [String]
    var id: String { version }
}

enum WhatsNew {
    struct File: Codable { var entries: [WhatsNewEntry] }

    static let lastSeenKey = "whatsNewLastSeenBuild"

    static func decode(_ data: Data) -> [WhatsNewEntry] {
        (try? JSONDecoder().decode(File.self, from: data))?.entries ?? []
    }

    static func bundled(_ bundle: Bundle = .main) -> [WhatsNewEntry] {
        guard let url = bundle.url(forResource: "WHATS-NEW", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return decode(data)
    }

    /// "1.0 (12)" of the running app.
    static func currentBuild(_ bundle: Bundle = .main) -> String {
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    /// The card to show at launch: after an update only (a new install sees the welcome instead), and
    /// once per build. Records the build either way.
    static func entryToShow(entries: [WhatsNewEntry], build: String, version: String, isNewInstall: Bool,
                            defaults: UserDefaults = .standard) -> WhatsNewEntry? {
        let last = defaults.string(forKey: lastSeenKey)
        defaults.set(build, forKey: lastSeenKey)
        guard !isNewInstall, last != build else { return nil }
        return entries.first { $0.version == version } ?? entries.first
    }
}
