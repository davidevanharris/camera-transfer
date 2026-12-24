import Foundation

/// Every setting people can look for, with a one-line explanation, for Settings' search field and its
/// layout (which ones sit under Advanced). Pure (tested). Defaults and storage stay where they were.
struct SettingsEntry: Identifiable, Equatable, Sendable {
    enum Group: String, CaseIterable, Sendable {
        case privacy = "Privacy"
        case appearance = "Appearance"
        case importAndCull = "Import and Cull"
        case cameras = "Cameras"
        case help = "Help"
        case advanced = "Advanced"
    }

    /// Where the setting lives.
    enum Place: Equatable, Sendable {
        /// A switch or picker shown on the Settings page itself (by id).
        case inline
        /// A page inside Settings.
        case page(SettingsPage)
    }

    var id: String
    var title: String
    var explanation: String
    var group: Group
    var place: Place
    /// Extra words people may search for.
    var keywords: [String] = []
}

/// Settings pages a search result can open (mirrors `SettingsRoute` without the UI).
enum SettingsPage: String, Sendable {
    case privacy, photoSafety, photosAccess, rawPairing, culling, sonyReceiver, downloadHistory
    case diagnostics, firmware, supportedCameras, advanced, privacyOffline, autoTransfer, importDefaults, learn
}

enum SettingsCatalog {
    static let wifiToPhotos = "wifiToPhotos"
    static let autoTransfer = "autoTransfer"
    static let unknownBattery = "unknownBattery"
    static let keepCopy = "keepCopy"
    static let welcome = "welcome"
    static let shortcuts = "shortcuts"
    static let appearance = "appearance"
    static let whatsNew = "whatsNew"
    static let importDefaults = "importDefaults"

    static let entries: [SettingsEntry] = [
        SettingsEntry(id: "privacy", title: "Privacy & Offline Use",
                      explanation: "What this app can change, and what stays on this device.",
                      group: .privacy, place: .page(.privacyOffline), keywords: ["offline", "internet", "network", "data", "upload"]),
        SettingsEntry(id: "photoSafety", title: "What This App Can Do to Your Photos",
                      explanation: "Every way this app touches Photos, step by step.",
                      group: .privacy, place: .page(.photoSafety), keywords: ["delete", "safety", "permissions"]),
        SettingsEntry(id: "connections", title: "Connections and Permissions",
                      explanation: "Each connection and permission, and what it is used for.",
                      group: .privacy, place: .page(.privacy), keywords: ["bluetooth", "local network", "wi-fi", "camera"]),
        SettingsEntry(id: appearance, title: "Appearance",
                      explanation: "Match the system, or always light or dark. Cull's review stays dark.",
                      group: .appearance, place: .inline, keywords: ["dark mode", "light", "theme", "look", "colour", "color"]),
        SettingsEntry(id: importDefaults, title: "Import Defaults",
                      explanation: "What a new card starts with: what to copy, videos and where it goes.",
                      group: .importAndCull, place: .page(.importDefaults),
                      keywords: ["new card", "default", "raw", "jpeg", "videos", "destination", "folder", "new photos only", "options"]),
        SettingsEntry(id: autoTransfer, title: "Auto-Transfer",
                      explanation: "Adds each new shot's JPEG to Photos while this app is open.",
                      group: .importAndCull, place: .page(.autoTransfer), keywords: ["automatic", "battery", "jpeg", "wifi"]),
        SettingsEntry(id: unknownBattery, title: "Also When the Camera Battery Is Unknown",
                      explanation: "Auto-Transfer from the OM-3 and OM-5, which don't report their battery.",
                      group: .importAndCull, place: .page(.autoTransfer), keywords: ["battery", "om-3", "om-5", "auto-transfer"]),
        SettingsEntry(id: keepCopy, title: "Keep a Copy in This App",
                      explanation: "Auto-Transfer keeps this app's file after the photo is in Photos.",
                      group: .importAndCull, place: .page(.autoTransfer), keywords: ["copy", "storage", "auto-transfer"]),
        SettingsEntry(id: "photosAccess", title: "Photos Access & Saving",
                      explanation: "Add only, or full access for albums and duplicate checks.",
                      group: .importAndCull, place: .page(.photosAccess), keywords: ["album", "permission", "icloud", "library", "full access", "photos access"]),
        SettingsEntry(id: wifiToPhotos, title: "Save Wi-Fi Downloads to Photos",
                      explanation: "Off: Wi-Fi downloads stay in this app until you add them.",
                      group: .importAndCull, place: .page(.photosAccess), keywords: ["wifi", "download", "photos", "library"]),
        SettingsEntry(id: "rawPairing", title: "RAW Pairing",
                      explanation: "Replace field JPEGs in Photos with RAW+JPEG pairs.",
                      group: .importAndCull, place: .page(.rawPairing), keywords: ["raw", "jpeg", "pair", "catch-up"]),
        SettingsEntry(id: "culling", title: "Cull Settings",
                      explanation: "Strictness, bursts, ratings, iCloud originals, the analysis cache and overnight analysis.",
                      group: .importAndCull, place: .page(.culling), keywords: ["favorites", "ratings", "reject", "cache", "analysis", "icloud", "overnight", "night", "charging", "reminder",
                                                                                "cull options", "tuning", "strictness", "lenient", "best picks", "keepers", "burst gap", "burst grouping", "single photos", "singles", "focus stacks", "subject", "eye", "head", "zoom", "motion blur", "wing", "sharpness", "similar shots", "similarity", "forget decisions"]),
        SettingsEntry(id: "supportedCameras", title: "Cameras",
                      explanation: "Which cameras work, and how each one connects.",
                      group: .cameras, place: .page(.supportedCameras), keywords: ["ricoh", "om system", "dji", "sony", "compatibility", "tested"]),
        SettingsEntry(id: "learn", title: "Learn",
                      explanation: "Tips from your own photos, and the camera manuals you add.",
                      group: .cameras, place: .page(.learn),
                      keywords: ["tips", "manual", "pdf", "education", "skills", "profile", "teach", "guide"]),
        SettingsEntry(id: whatsNew, title: "What's New",
                      explanation: "What changed in this version, and what is not yet checked on real hardware.",
                      group: .cameras, place: .inline, keywords: ["release notes", "version", "update", "changes"]),
        SettingsEntry(id: welcome, title: "Show the Welcome Again",
                      explanation: "The three-screen tour: what the app does and what it can change.",
                      group: .help, place: .inline, keywords: ["intro", "tour", "onboarding", "permissions"]),
        SettingsEntry(id: shortcuts, title: "Keyboard Shortcuts",
                      explanation: "Keys for moving between tabs and for culling (iPad keyboard).",
                      group: .help, place: .inline, keywords: ["keyboard", "keys", "command", "ipad"]),
        SettingsEntry(id: "sonyReceiver", title: "Camera Receiver",
                      explanation: "Profile: Sony A7CR. Port, user and password the camera sends to.",
                      group: .advanced, place: .page(.sonyReceiver), keywords: ["ftp", "sony", "a7cr", "password", "port"]),
        SettingsEntry(id: "downloadHistory", title: "Reset Download History",
                      explanation: "Make a camera's files show as new again.",
                      group: .advanced, place: .page(.downloadHistory), keywords: ["forget", "reset", "new", "wi-fi"]),
        SettingsEntry(id: "firmware", title: "Firmware",
                      explanation: "Camera firmware versions this app was tested with.",
                      group: .advanced, place: .page(.firmware), keywords: ["update", "version"]),
        SettingsEntry(id: "diagnostics", title: "Logs and Troubleshooting",
                      explanation: "Logs, camera addresses and connection details.",
                      group: .advanced, place: .page(.diagnostics), keywords: ["log", "debug", "troubleshoot", "support", "diagnostics", "address", "import log", "cull log"])
    ]

    /// Entries matching every word of `query` in their title, explanation, group or keywords; best
    /// matches (title starts with the query, then title contains it) first. Empty query: nothing.
    static func search(_ query: String, in entries: [SettingsEntry] = entries) -> [SettingsEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        func haystack(_ entry: SettingsEntry) -> String {
            ([entry.title, entry.explanation, entry.group.rawValue] + entry.keywords).joined(separator: " ").lowercased()
        }
        func rank(_ entry: SettingsEntry) -> Int {
            let title = entry.title.lowercased()
            if title.hasPrefix(trimmed) { return 0 }
            if title.contains(trimmed) { return 1 }
            if words.allSatisfy({ title.contains($0) }) { return 2 }
            return 3
        }
        let found = entries.enumerated().filter { _, entry in
            let text = haystack(entry)
            return words.allSatisfy { text.contains($0) }
        }
        return found.sorted { lhs, rhs in
            let (l, r) = (rank(lhs.element), rank(rhs.element))
            return l != r ? l < r : lhs.offset < rhs.offset
        }.map(\.element)
    }

    static func entry(_ id: String) -> SettingsEntry? { entries.first { $0.id == id } }

    /// Where a result lives: "Advanced › Camera Receiver".
    static func path(_ entry: SettingsEntry) -> String {
        entry.group == .privacy ? entry.title : "\(entry.group.rawValue) \u{203A} \(entry.title)"
    }

    /// The one-line explanation shown under a setting.
    static func explanation(_ id: String) -> String { entry(id)?.explanation ?? "" }
}
