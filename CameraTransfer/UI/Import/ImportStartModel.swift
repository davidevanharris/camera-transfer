import Foundation

// The start sheet (Import spec v2, 2.2 to 2.4) and the options it remembers per card (2.3).

// MARK: - Remembered options

/// The choices last used with a card: import options and album. Kept per card identity, else per
/// camera model, else the app's defaults. Deleting originals from the card is never remembered.
struct RememberedImportChoices: Codable, Equatable {
    var options: ImportOptions
    var newOnly: Bool
    var albumEnabled: Bool
    var albumID: String?
    var albumTitle: String?

    /// What is stored: never "delete from the card".
    func forStorage() -> RememberedImportChoices {
        var copy = self
        copy.options.deleteAfterImport = false
        copy.options.rememberDelete = false
        return copy
    }
}

final class ImportChoicesStore {
    static let shared = ImportChoicesStore()
    static let key = "importer.choicesByCard"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func all() -> [String: RememberedImportChoices] {
        guard let data = defaults.data(forKey: Self.key),
              let map = try? JSONDecoder().decode([String: RememberedImportChoices].self, from: data) else { return [:] }
        return map
    }

    /// Choices for a card (`card:` key), else its camera model (`model:` key).
    func choices(cardKey: String?, cameraModel: String?) -> RememberedImportChoices? {
        let map = all()
        if let cardKey, let found = map["card:" + cardKey] { return found }
        if let cameraModel, !cameraModel.isEmpty, let found = map["model:" + cameraModel] { return found }
        return nil
    }

    func remember(_ choices: RememberedImportChoices, cardKey: String?, cameraModel: String?) {
        var map = all()
        let stored = choices.forStorage()
        if let cardKey { map["card:" + cardKey] = stored }
        if let cameraModel, !cameraModel.isEmpty { map["model:" + cameraModel] = stored }
        if let data = try? JSONEncoder().encode(map) { defaults.set(data, forKey: Self.key) }
    }
}

// MARK: - The options rows

enum ImportRawChoice: String, CaseIterable, Identifiable {
    case together, separate, jpegOnly, rawOnly
    var id: String { rawValue }

    var label: String {
        switch self {
        case .together: return "Together"
        case .separate: return "As Separate Photos"
        case .jpegOnly: return "JPEG Only"
        case .rawOnly: return "RAW Only"
        }
    }

    /// In the collapsed summary.
    var summary: String {
        switch self {
        case .together: return "RAW + JPEG together"
        case .separate: return "RAW + JPEG as separate photos"
        case .jpegOnly: return "JPEG Only"
        case .rawOnly: return "RAW Only"
        }
    }

    init(_ options: ImportOptions) {
        switch options.what {
        case .jpegOnly: self = .jpegOnly
        case .rawOnly: self = .rawOnly
        default: self = options.rawJPEG == .pairAsOne ? .together : .separate
        }
    }
}

enum ImportOptionsWording {
    /// Whether videos are included under these options.
    static func includesVideos(_ options: ImportOptions) -> Bool {
        switch options.what {
        case .everything, .videosOnly: return true
        case .rawOnly, .jpegOnly, .photosOnly: return false
        }
    }

    /// Sets the RAW + JPEG choice, keeping the videos choice where it applies.
    static func apply(_ raw: ImportRawChoice, to options: inout ImportOptions) {
        let videos = includesVideos(options)
        switch raw {
        case .together:
            options.rawJPEG = .pairAsOne
            options.what = videos ? .everything : .photosOnly
        case .separate:
            options.rawJPEG = .separate
            options.what = videos ? .everything : .photosOnly
        case .jpegOnly:
            options.what = .jpegOnly
        case .rawOnly:
            options.what = .rawOnly
        }
    }

    /// Why Include Videos cannot be turned on (it is off and dimmed), or nil when it can.
    static func videosFootnote(_ options: ImportOptions) -> String? {
        switch ImportRawChoice(options) {
        case .jpegOnly: return "JPEG Only imports no videos. Choose Together or As Separate Photos to include them."
        case .rawOnly: return "RAW Only imports no videos. Choose Together or As Separate Photos to include them."
        case .together, .separate: return nil
        }
    }

    /// Include Videos applies to Together and As Separate Photos (JPEG Only and RAW Only are photos).
    static func setVideos(_ on: Bool, in options: inout ImportOptions) {
        switch ImportRawChoice(options) {
        case .together, .separate: options.what = on ? .everything : .photosOnly
        case .jpegOnly, .rawOnly: break
        }
    }

    /// "New Photos Only · RAW + JPEG together · Videos included · Originals stay on card · Photos".
    static func summary(_ options: ImportOptions, newOnly: Bool, rejectedToo: Bool = false) -> String {
        var parts = [newOnly ? "New Photos Only" : "All Photos"]
        if rejectedToo { parts.append("Rejected Earlier Included") }
        parts += [ImportRawChoice(options).summary,
                     includesVideos(options) ? "Videos included" : "No videos",
                     options.deleteAfterImport ? "Originals deleted after verifying" : "Originals stay on card"]
        switch options.destination {
        case .photos: break
        case .appFolder: parts.append("To This App\u{2019}s Folder")
        case .share: parts.append("To the Share Sheet")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    enum Provenance: Equatable {
        /// A card never seen.
        case `default`
        /// Every value equals the choices last used with this card.
        case lastUsed
        /// Edited since.
        case changed

        var label: String {
            switch self {
            case .default: return "Default"
            case .lastUsed: return "Last Used"
            case .changed: return "Changed"
            }
        }
    }

    static func provenance(current: RememberedImportChoices, remembered: RememberedImportChoices?) -> Provenance {
        guard let remembered else { return .default }
        return current.forStorage() == remembered.forStorage() ? .lastUsed : .changed
    }

    /// A carried-over choice that leaves files out, said under the list (spec 2.3). Counts are files
    /// on the card the choice leaves out.
    static func carriedOverWarning(_ options: ImportOptions, remembered: Bool, rawFiles: Int, jpegFiles: Int, videos: Int) -> String? {
        guard remembered else { return nil }
        switch ImportRawChoice(options) {
        case .jpegOnly where rawFiles > 0:
            return "JPEG Only was used last time. The \(rawFiles.formatted()) RAW \(rawFiles == 1 ? "file" : "files") on this card will not be imported."
        case .rawOnly where jpegFiles > 0:
            return "RAW Only was used last time. The \(jpegFiles.formatted()) JPEG \(jpegFiles == 1 ? "file" : "files") on this card will not be imported."
        default:
            break
        }
        if !includesVideos(options), videos > 0 {
            return "Videos were left out last time. The \(ImportCountWording.videos(videos)) on this card will not be imported."
        }
        return nil
    }
}

// MARK: - Facts and the button

struct ImportStartFacts: Equatable {
    var photos: Int
    var videos: Int
    var bytesNeeded: Int64
    var available: Int64?
    /// Photos that fit when space is short (in import order), nil when everything fits or space is unknown.
    var photosThatFit: Int?

    /// Spec 2.2: "Import 732 Photos", "Import 732 Photos and 12 Videos", "Import 61 Photos That Fit".
    var buttonLabel: String? {
        if photos + videos == 0 { return nil }
        if let fit = photosThatFit {
            guard fit > 0 else { return nil }
            return fit == 1 ? "Import 1 Photo That Fits" : "Import \(fit.formatted()) Photos That Fit"
        }
        return ImportCountWording.importButton(photos: photos, videos: videos)
    }

    var spaceIsShort: Bool { photosThatFit != nil }

    /// Units that fit in `available` (sizes in import order), with the working space counted once.
    static func make(unitSizes: [(size: Int64, isVideo: Bool)], needed: Int64, available: Int64?) -> ImportStartFacts {
        let photos = unitSizes.filter { !$0.isVideo }.count
        let videos = unitSizes.count - photos
        guard let available, available < needed else {
            return ImportStartFacts(photos: photos, videos: videos, bytesNeeded: needed, available: available, photosThatFit: nil)
        }
        let overhead = max(0, needed - unitSizes.reduce(0) { $0 + $1.size })
        var room = available - overhead
        var fit = 0
        for unit in unitSizes {
            guard unit.size <= room else { break }
            room -= unit.size
            fit += 1
        }
        return ImportStartFacts(photos: photos, videos: videos, bytesNeeded: needed, available: available, photosThatFit: fit)
    }
}

// MARK: - The sheet's bottom bar

/// What the start sheet's bottom bar offers. Never empty: when not even one photo fits, Select Photos…
/// becomes the main button and the bar says how much is needed and how much is free, so the sheet is
/// never a dead end with no button at all.
struct ImportStartSlotPlan: Equatable {
    enum Primary: Equatable {
        case importAll
        case importWhatFits(Int)
        case selectPhotos
    }

    var primary: Primary
    var primaryTitle: String
    /// "Select Photos…" as the second, plain button (false when it is the main one).
    var showsSecondarySelect: Bool
    /// Shown in the bar above the buttons when space is short.
    var spaceLine: String?

    /// Nil only when there is nothing to import.
    static func make(_ facts: ImportStartFacts, device: String,
                     bytes: (Int64) -> String = ImportFormat.bytes) -> ImportStartSlotPlan? {
        guard facts.photos + facts.videos > 0 else { return nil }
        guard let fit = facts.photosThatFit else {
            return ImportStartSlotPlan(primary: .importAll,
                                       primaryTitle: ImportCountWording.importButton(photos: facts.photos, videos: facts.videos),
                                       showsSecondarySelect: true, spaceLine: nil)
        }
        let needs = bytes(facts.bytesNeeded)
        let free = facts.available.map(bytes) ?? "unknown"
        if fit > 0 {
            return ImportStartSlotPlan(primary: .importWhatFits(fit),
                                       primaryTitle: facts.buttonLabel ?? "Import",
                                       showsSecondarySelect: true,
                                       spaceLine: "Not everything fits: this import needs \(needs) and this \(device) has \(free) free.")
        }
        return ImportStartSlotPlan(primary: .selectPhotos, primaryTitle: "Select Photos\u{2026}",
                                   showsSecondarySelect: false,
                                   spaceLine: "Not enough space: this import needs \(needs) and this \(device) has \(free) free. "
                                       + "Free up space on this \(device), or select fewer photos.")
    }
}

// MARK: - Rejected in Cull earlier

enum ImportRejectedWording {
    /// Under "Import Rejected Too".
    static func footnote(files: Int) -> String {
        let count = files == 1 ? "1 file was" : "\(files.formatted()) files were"
        return "\(count) rejected in Cull earlier. They are left out of the import and stay on the card. Turn this on to import them anyway."
    }
}
