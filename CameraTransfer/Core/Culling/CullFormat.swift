import Foundation

/// What a shot is made of, for the format badge on every thumbnail and image ("RAW+J", "RAW") and for
/// the info area ("RAW (ORF) + JPEG"). Pure, from file names only.
struct CullFormat: Equatable, Sendable {
    /// RAW file types as upper-case extensions ("ORF", "ARW", "DNG"); an OM System ORF + ORI pair lists
    /// both. "RAW" when a Photos asset holds a RAW of unknown type.
    var rawTypes: [String]
    /// The camera's renditions: "JPEG" and / or "HEIF".
    var renditions: [String]

    var hasRAW: Bool { !rawTypes.isEmpty }
    var isRAWPlusRendition: Bool { hasRAW && !renditions.isEmpty }

    /// Badge for thumbnails and images: "RAW+J" for RAW + JPEG, "RAW+H" for RAW + HEIF, "RAW" for a RAW
    /// alone; nil for a plain JPEG or HEIF (that is said in the info area only).
    var badge: String? {
        guard hasRAW else { return nil }
        guard let first = renditions.first else { return "RAW" }
        return first == "HEIF" ? "RAW+H" : "RAW+J"
    }

    // The words Apple Photos uses for a photo's format, in one place (badge on the large photo, the line under it,
    // Details).
    static let jpegLabel = "JPEG"
    static let heifLabel = "HEIF"
    static let rawLabel = "RAW"
    static let jpegPlusRAWLabel = "JPEG + RAW"
    static let heifPlusRAWLabel = "HEIF + RAW"

    /// As Apple Photos labels a photo: exactly one of "JPEG", "HEIF", "RAW", "JPEG + RAW", "HEIF + RAW"; nil when
    /// the files say nothing (another type). A shot with both a JPEG and a HEIF counts as JPEG.
    var photosLabel: String? {
        let rendition: String? = renditions.contains("JPEG") ? Self.jpegLabel : (renditions.contains("HEIF") ? Self.heifLabel : nil)
        if hasRAW {
            switch rendition {
            case Self.jpegLabel?: return Self.jpegPlusRAWLabel
            case Self.heifLabel?: return Self.heifPlusRAWLabel
            default: return Self.rawLabel
            }
        }
        return rendition
    }

    /// The RAW file types for Details ("ORF, ORI"), nil when unknown or there is no RAW.
    var rawTypesLine: String? {
        let known = rawTypes.filter { $0 != "RAW" }
        return known.isEmpty ? nil : known.joined(separator: ", ")
    }

    /// Spoken label: "RAW and JPEG", "RAW only", "JPEG".
    var accessibilityLabel: String {
        if hasRAW {
            return renditions.isEmpty ? "RAW only" : "RAW and " + renditions.joined(separator: " and ")
        }
        return renditions.isEmpty ? "Unknown format" : renditions.joined(separator: " and ")
    }

    /// Info area: "RAW (ORF) + JPEG", "RAW (ARW) only", "JPEG", "RAW + JPEG" (type unknown).
    var detail: String {
        let known = rawTypes.filter { $0 != "RAW" }
        let raw = known.isEmpty ? "RAW" : "RAW (\(known.joined(separator: ", ")))"
        if hasRAW {
            return renditions.isEmpty ? raw + " only" : ([raw] + renditions).joined(separator: " + ")
        }
        return renditions.isEmpty ? "Unknown" : renditions.joined(separator: " + ")
    }

    /// "JPG" / "jpeg" -> "JPEG", "HEIC" / "HIF" -> "HEIF", RAW extensions upper-cased, others nil.
    static func classify(extension ext: String) -> (raw: String?, rendition: String?) {
        let lower = ext.lowercased()
        switch lower {
        case "jpg", "jpeg": return (nil, "JPEG")
        case "heic", "heif", "hif": return (nil, "HEIF")
        case "pef", "srw", "3fr", "iiq", "x3f", "erf", "mrw", "orf", "ori", "dng", "arw", "raf", "cr2", "cr3", "nef", "rw2":
            return (lower.uppercased(), nil)
        default:
            return RawPairing.rawExtensions.contains(lower) ? (lower.uppercased(), nil) : (nil, nil)
        }
    }

    static func of(extensions: [String]) -> CullFormat {
        var raws: [String] = []
        var renditions: [String] = []
        for ext in extensions {
            let kind = classify(extension: ext)
            if let raw = kind.raw, !raws.contains(raw) { raws.append(raw) }
            if let rendition = kind.rendition, !renditions.contains(rendition) { renditions.append(rendition) }
        }
        // ORF before ORI (the ORF is the one that goes to Photos).
        raws.sort { RawPairing.rawPriority("x." + $0) < RawPairing.rawPriority("x." + $1) }
        return CullFormat(rawTypes: raws, renditions: renditions)
    }

    static func of(_ item: CullItem) -> CullFormat {
        if !item.files.isEmpty {
            return of(extensions: item.files.map { ($0.filename as NSString).pathExtension })
        }
        var format = of(extensions: item.photosExtensions)
        // A Photos shot known to hold RAW + JPEG whose resource names were not available.
        if item.photosHasRAWAndJPEG {
            if format.rawTypes.isEmpty { format.rawTypes = ["RAW"] }
            if format.renditions.isEmpty { format.renditions = ["JPEG"] }
        }
        return format
    }
}

/// Camera names for the camera filter, from EXIF make and model.
enum CullCameraNaming {
    /// "OM Digital Solutions" + "OM-3" -> "OM-3"; "SONY" + "ILCE-7CR" -> "Sony ILCE-7CR";
    /// "RICOH IMAGING COMPANY, LTD." + "RICOH GR IV" -> "RICOH GR IV". The model alone when it already
    /// names the brand (or there is no make); nil without a model.
    static func displayName(make: String?, model: String?) -> String? {
        let cleanModel = clean(model)
        guard !cleanModel.isEmpty else { return nil }
        let cleanMake = clean(make)
        guard let brand = cleanMake.split(whereSeparator: { $0 == " " || $0 == "," }).first.map(String.init),
              !brand.isEmpty else { return cleanModel }
        let modelUpper = cleanModel.uppercased()
        if modelUpper.contains(brand.uppercased()) { return cleanModel }
        // OM Digital Solutions / Olympus models are known by their own names ("OM-3", "E-M1MarkIII").
        let makeUpper = cleanMake.uppercased()
        if makeUpper.hasPrefix("OM DIGITAL") || makeUpper.hasPrefix("OLYMPUS") {
            return modelUpper.hasPrefix("OM") ? cleanModel : "Olympus " + cleanModel
        }
        let pretty = brand.count <= 3 ? brand.uppercased() : brand.prefix(1).uppercased() + brand.dropFirst().lowercased()
        return pretty + " " + cleanModel
    }

    /// Photos assets: what the app can tell without reading the file. A camera this app imported from
    /// (its own records); otherwise a guess from the RAW type, labelled as such; nil when unknown.
    static func photosCamera(linked: CameraModel?, extensions: [String]) -> String? {
        if let linked { return linked.displayName }
        let raws = extensions.compactMap { CullFormat.classify(extension: $0).raw }
        guard let raw = raws.first else { return nil }
        switch raw {
        case "ORF", "ORI": return "OM System / Olympus (by RAW type)"
        case "ARW": return "Sony (by RAW type)"
        case "RAF": return "Fujifilm (by RAW type)"
        case "CR2", "CR3": return "Canon (by RAW type)"
        case "NEF": return "Nikon (by RAW type)"
        case "RW2": return "Panasonic (by RAW type)"
        case "PEF": return "Pentax (by RAW type)"
        default: return nil
        }
    }

    private static func clean(_ text: String?) -> String {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
    }
}
