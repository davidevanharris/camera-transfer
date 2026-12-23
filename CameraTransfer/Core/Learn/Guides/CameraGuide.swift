import Foundation

// Camera Guides: bundled, offline guides for the cameras this app supports (CameraGuide-<id>.json in
// Resources/Guides). Each guide has a quick start, tips, situation setups, looks, a checklist and an honest
// account of how settings can be saved and loaded on that camera. Each source is named in full, and most
// carry the address it was read at (`CameraGuideSource.url`): tapping one hands it to Safari. The app
// itself never goes online.

/// One camera's guide (schema version 1).
struct CameraGuide: Codable, Hashable, Sendable, Identifiable {
    static let schemaVersion = 1

    var schemaVersion: Int
    var id: String
    var camera: String
    var shortName: String
    var family: Family
    /// EXIF model names this guide is for, matched ignoring case, spaces and punctuation.
    var matchModels: [String]
    var updated: String
    var firmware: String
    var intro: String
    var variants: [Variant]
    /// Setting names every situation lists (the step flow shows them in this order first).
    var requiredSettings: [String]
    var sources: [CameraGuideSource]
    var quickStart: [CameraGuideItem]
    var tips: [CameraGuideItem]
    var situations: [CameraGuideSituation]
    var looks: [CameraGuideLook]
    var settingsTransfer: CameraGuideTransfer
    var checklist: [ChecklistGroup]

    enum Family: String, Codable, Sendable {
        case omSystem, ricohGR, dji, sony
    }

    struct Variant: Codable, Hashable, Sendable {
        var name: String
        var note: String
    }

    struct ChecklistGroup: Codable, Hashable, Sendable {
        var title: String
        var items: [String]
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        id = try c.decode(String.self, forKey: .id)
        camera = try c.decode(String.self, forKey: .camera)
        shortName = try c.decode(String.self, forKey: .shortName)
        family = try c.decode(Family.self, forKey: .family)
        matchModels = try c.decode([String].self, forKey: .matchModels)
        updated = try c.decode(String.self, forKey: .updated)
        firmware = try c.decode(String.self, forKey: .firmware)
        intro = try c.decode(String.self, forKey: .intro)
        variants = try c.decodeIfPresent([Variant].self, forKey: .variants) ?? []
        requiredSettings = try c.decode([String].self, forKey: .requiredSettings)
        sources = try c.decode([CameraGuideSource].self, forKey: .sources)
        quickStart = try c.decode([CameraGuideItem].self, forKey: .quickStart)
        tips = try c.decode([CameraGuideItem].self, forKey: .tips)
        situations = try c.decode([CameraGuideSituation].self, forKey: .situations)
        looks = try c.decodeIfPresent([CameraGuideLook].self, forKey: .looks) ?? []
        settingsTransfer = try c.decode(CameraGuideTransfer.self, forKey: .settingsTransfer)
        checklist = try c.decode([ChecklistGroup].self, forKey: .checklist)
    }

    func source(_ id: String) -> CameraGuideSource? { sources.first { $0.id == id } }

    /// The sources an entry cites, in its order (unknown ids left out).
    func sources(for ids: [String]) -> [CameraGuideSource] { ids.compactMap(source) }

    func situation(_ id: String) -> CameraGuideSituation? { situations.first { $0.id == id } }

    /// True when an EXIF model name is this guide's camera: the same letters and digits as one of
    /// `matchModels` ("OM-3" and "OM3"), or that name followed by a word ("OM-5MarkII" for "OM-5"),
    /// never by a digit ("OM-30" is not the OM-3).
    func matches(model: String) -> Bool {
        let key = Self.normalized(model)
        guard !key.isEmpty else { return false }
        return matchModels.contains { candidate in
            let wanted = Self.normalized(candidate)
            guard !wanted.isEmpty, key.hasPrefix(wanted) else { return false }
            guard let next = key.dropFirst(wanted.count).first else { return true }
            return next.isLetter
        }
    }

    /// Upper-cased letters and digits only.
    static func normalized(_ text: String) -> String {
        String(text.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.map(Character.init))
    }
}

/// Where a fact or tip comes from, as text people can look up themselves.
struct CameraGuideSource: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        /// The maker's manual, help pages or firmware notes.
        case makerDoc
        case article
        case review
        /// A video whose content (description, chapters, captions or companion article) was read.
        case video
        /// A video known only by its title: listed for further watching, never cited for a tip.
        case videoTitleOnly
        case forum
    }

    var id: String
    var title: String
    var author: String
    var site: String
    var date: String?
    var kind: Kind
    var detail: String?
    /// The address the source was read at, if the research recorded one. Opened in Safari only when the
    /// user taps it, and only if it passes `CameraGuideLink.openableURL`.
    var url: String?

    /// The address to offer as a link, or nil to show the source as plain text.
    var link: URL? { CameraGuideLink.openableURL(url) }

    /// "OM System, OM-3 instruction manual: Pro Capture section", "Channel: Video title (YouTube video)".
    var citation: String {
        var text: String
        switch kind {
        case .video, .videoTitleOnly:
            text = "\(author): \u{201C}\(title)\u{201D} (\(site) video)"
        default:
            text = author == site ? "\(author): \u{201C}\(title)\u{201D}" : "\(author), \u{201C}\(title)\u{201D}, \(site)"
        }
        if let detail, !detail.isEmpty { text += ", \(detail)" }
        if let date, !date.isEmpty { text += " (\(date))" }
        return text
    }

    var kindLabel: String {
        switch kind {
        case .makerDoc: return "Maker"
        case .article: return "Article"
        case .review: return "Review"
        case .video: return "Video"
        case .videoTitleOnly: return "Video (not checked)"
        case .forum: return "Forum"
        }
    }
}

/// A quick-start item or a tip.
struct CameraGuideItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var detail: String
    var menu: String?
    var topic: Topic?
    var genres: [Genre]
    var check: Bool
    var checkNote: String?
    var sources: [String]

    enum Topic: String, Codable, Sendable, CaseIterable {
        case focus, exposure, drive, stabilisation, image, video, handling, battery, storage, computational, transfer, technique

        var title: String {
            switch self {
            case .focus: return "Focus"
            case .exposure: return "Exposure"
            case .drive: return "Bursts and drive"
            case .stabilisation: return "Stabilisation"
            case .image: return "Image and colour"
            case .video: return "Video"
            case .handling: return "Handling"
            case .battery: return "Battery"
            case .storage: return "Cards and storage"
            case .computational: return "Computational modes"
            case .transfer: return "Transfer"
            case .technique: return "Technique"
            }
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        detail = try c.decode(String.self, forKey: .detail)
        menu = try c.decodeIfPresent(String.self, forKey: .menu)
        topic = try c.decodeIfPresent(Topic.self, forKey: .topic)
        genres = try c.decodeIfPresent([Genre].self, forKey: .genres) ?? []
        check = try c.decodeIfPresent(Bool.self, forKey: .check) ?? false
        checkNote = try c.decodeIfPresent(String.self, forKey: .checkNote)
        sources = try c.decode([String].self, forKey: .sources)
    }
}

/// Kinds of photography, for filtering tips and setups.
enum Genre: String, Codable, Sendable, CaseIterable, Identifiable {
    case birds, wildlife, macro, landscape, astro, street, portrait, family, kids, sports, travel, architecture,
         food, blackAndWhite, longExposure, video, lowLight, underwater, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .birds: return "Birds"
        case .wildlife: return "Wildlife"
        case .macro: return "Macro"
        case .landscape: return "Landscape"
        case .astro: return "Night sky"
        case .street: return "Street"
        case .portrait: return "Portrait"
        case .family: return "Family"
        case .kids: return "Kids"
        case .sports: return "Sports and action"
        case .travel: return "Travel"
        case .architecture: return "Architecture"
        case .food: return "Food and product"
        case .blackAndWhite: return "Black and white"
        case .longExposure: return "Long exposure"
        case .video: return "Video"
        case .lowLight: return "Low light"
        case .underwater: return "Underwater"
        case .general: return "General"
        }
    }
}

/// One setting of a situation setup.
struct CameraGuideSetting: Codable, Hashable, Sendable {
    var name: String
    var value: String
    var menu: String?
    var check: Bool
    var checkNote: String?

    init(name: String, value: String, menu: String? = nil, check: Bool = false, checkNote: String? = nil) {
        self.name = name
        self.value = value
        self.menu = menu
        self.check = check
        self.checkNote = checkNote
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        value = try c.decode(String.self, forKey: .value)
        menu = try c.decodeIfPresent(String.self, forKey: .menu)
        check = try c.decodeIfPresent(Bool.self, forKey: .check) ?? false
        checkNote = try c.decodeIfPresent(String.self, forKey: .checkNote)
    }
}

/// A full setup for one kind of shooting ("Birds in flight"), with the slot to save it to.
struct CameraGuideSituation: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var genre: Genre
    var summary: String
    var settings: [CameraGuideSetting]
    var why: String
    var watchFor: [String]
    /// The custom mode, user mode or memory slot to save it to ("C2", "U1"), or empty.
    var slot: String
    /// Learn rule ids this setup answers (a tip with one of these links here).
    var learnRules: [String]
    var sources: [String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        genre = try c.decode(Genre.self, forKey: .genre)
        summary = try c.decode(String.self, forKey: .summary)
        settings = try c.decode([CameraGuideSetting].self, forKey: .settings)
        why = try c.decode(String.self, forKey: .why)
        watchFor = try c.decode([String].self, forKey: .watchFor)
        slot = try c.decodeIfPresent(String.self, forKey: .slot) ?? ""
        learnRules = try c.decodeIfPresent([String].self, forKey: .learnRules) ?? []
        sources = try c.decode([String].self, forKey: .sources)
    }

    var hasChecks: Bool { settings.contains(where: \.check) }
}

/// A colour or monochrome recipe with exact values.
struct CameraGuideLook: Codable, Hashable, Sendable, Identifiable {
    struct Parameter: Codable, Hashable, Sendable {
        var name: String
        var value: String
    }

    var id: String
    var name: String
    var base: String
    var description: String
    var parameters: [Parameter]
    var slot: String
    var check: Bool
    var checkNote: String?
    var sources: [String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        base = try c.decode(String.self, forKey: .base)
        description = try c.decode(String.self, forKey: .description)
        parameters = try c.decode([Parameter].self, forKey: .parameters)
        slot = try c.decodeIfPresent(String.self, forKey: .slot) ?? ""
        check = try c.decodeIfPresent(Bool.self, forKey: .check) ?? false
        checkNote = try c.decodeIfPresent(String.self, forKey: .checkNote)
        sources = try c.decode([String].self, forKey: .sources)
    }
}

/// How settings can be saved, loaded or moved on this camera, and why this app does not write them.
struct CameraGuideTransfer: Codable, Hashable, Sendable {
    struct Option: Codable, Hashable, Sendable, Identifiable {
        enum Kind: String, Codable, Sendable {
            case onCamera, card, desktopApp, phoneApp, notAvailable

            var title: String {
                switch self {
                case .onCamera: return "On the camera"
                case .card: return "Memory card"
                case .desktopApp: return "Maker's computer app"
                case .phoneApp: return "Maker's phone app"
                case .notAvailable: return "Not available"
                }
            }

            var symbol: String {
                switch self {
                case .onCamera: return "camera.dial"
                case .card: return "sdcard"
                case .desktopApp: return "desktopcomputer"
                case .phoneApp: return "iphone"
                case .notAvailable: return "xmark.circle"
                }
            }
        }

        enum Confidence: String, Codable, Sendable {
            case maker, wide, unsure

            var label: String {
                switch self {
                case .maker: return "Documented by the maker"
                case .wide: return "Widely reported"
                case .unsure: return "Not confirmed: check on your camera"
                }
            }
        }

        var id: String
        var title: String
        var kind: Kind
        var confidence: Confidence
        var steps: [String]
        var limits: String
        var sources: [String]
    }

    var summary: String
    /// Always false in this version: no camera has a documented way for this app to write settings.
    var appCanWrite: Bool
    var whyNot: String
    var options: [Option]
}
