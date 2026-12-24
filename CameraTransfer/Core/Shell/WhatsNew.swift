import Foundation

/// One release in docs/WHATS-NEW.json (bundled as WHATS-NEW.json): what changed. `unverified` is for
/// the team's notes only and is never shown in the app.
struct WhatsNewEntry: Codable, Equatable, Identifiable, Sendable {
    var version: String
    var title: String
    var changes: [String]
    var unverified: [String]
    /// Every change of this version, grouped ("Culling", "Import", ...). `changes` stays the short list
    /// the card shows first; older files without groups decode with nil.
    var sections: [WhatsNewSection]? = nil
    var id: String { version }

    /// How many lines the grouped list has.
    var sectionLineCount: Int { (sections ?? []).reduce(0) { $0 + $1.changes.count } }
}

/// One group of changes in a version ("Culling"), shown under All Changes.
struct WhatsNewSection: Codable, Equatable, Identifiable, Sendable {
    var title: String
    var changes: [String]
    var id: String { title }
}

enum WhatsNew {
    struct File: Codable { var entries: [WhatsNewEntry] }

    /// Earlier versions recorded the build ("1.0 (12)") here; read once so an update does not show the
    /// card again for a version already seen.
    static let lastSeenKey = "whatsNewLastSeenBuild"
    static let lastSeenVersionKey = "whatsNewLastSeenVersion"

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

    /// The card to show at launch: after an update to a new version only (a new install sees the welcome
    /// instead; a new build of the same version, such as each TestFlight build, shows nothing), and only
    /// when there is an entry for exactly this version. Records the version either way.
    static func entryToShow(entries: [WhatsNewEntry], build: String, version: String, isNewInstall: Bool,
                            defaults: UserDefaults = .standard) -> WhatsNewEntry? {
        let last = defaults.string(forKey: lastSeenVersionKey) ?? defaults.string(forKey: lastSeenKey).map(versionOfBuild)
        defaults.set(version, forKey: lastSeenVersionKey)
        guard !isNewInstall, last != version else { return nil }
        return entries.first { $0.version == version }
    }

    /// "1.0" from "1.0 (12)".
    static func versionOfBuild(_ build: String) -> String {
        build.components(separatedBy: " (").first ?? build
    }
}
