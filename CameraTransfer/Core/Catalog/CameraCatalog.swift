import Foundation

// The camera catalog: what the app knows about cameras of every major brand (EXIF names, file types,
// card layout, RAW+JPEG pairing, and which connection routes exist), loaded from the bundled
// CameraCatalog.json. Data only: nothing here talks to a camera or the network. Contributors add
// cameras by editing the JSON (docs/ADDING-A-CAMERA.md); `validationProblems()` is checked by tests.

/// How well a route is known for a camera.
enum CatalogRouteStatus: String, Codable, CaseIterable, Sendable {
    /// The app implements this route today.
    case supportedInApp = "supported-in-app"
    /// The manufacturer publishes documentation (`source` is its address).
    case protocolDocumented = "protocol-documented"
    /// Known from an open-source project (`source` is the project).
    case communityReverseEngineered = "community-reverse-engineered"
    case unknown

    var label: String {
        switch self {
        case .supportedInApp: return "Works in this app"
        case .protocolDocumented: return "Officially documented, not built yet"
        case .communityReverseEngineered: return "Community protocol, not built yet"
        case .unknown: return "Unknown"
        }
    }
}

/// The kinds of connection a camera can offer.
enum CatalogRouteKind: String, Codable, CaseIterable, Sendable {
    case cardReader = "card-reader"
    /// ImageCaptureCore: PTP or USB mass storage.
    case usb
    /// A desktop tethering SDK over USB (not usable from iOS today).
    case usbTether = "usb-tether"
    /// The camera uploads to an FTP server.
    case ftpPush = "ftp-push"
    /// An HTTP / PTP-IP style API on the camera's Wi-Fi.
    case wifiAPI = "wifi-api"
    case bluetooth

    var label: String {
        switch self {
        case .cardReader: return "card reader"
        case .usb: return "USB"
        case .usbTether: return "USB tethering"
        case .ftpPush: return "FTP from the camera"
        case .wifiAPI: return "Wi-Fi"
        case .bluetooth: return "Bluetooth"
        }
    }
}

struct CatalogSource: Codable, Hashable, Sendable {
    var what: String
    var url: String
    /// "yyyy-MM-dd" when the source was read.
    var checked: String
}

struct CatalogRoute: Codable, Hashable, Sendable {
    var route: CatalogRouteKind
    var family: String
    var status: CatalogRouteStatus
    /// Where the fact comes from: a URL, or a path in this repository for `supported-in-app`.
    var source: String?
    /// Model ids this entry applies to; nil = every model of the brand.
    var models: [String]?
    var notes: String?
}

struct CatalogPairing: Codable, Hashable, Sendable {
    /// "same-stem": RAW and JPEG/HEIF of one shot share the file name without extension.
    var rule: String
    var extras: [String]?
    var notes: String?
}

struct CatalogFiles: Codable, Hashable, Sendable {
    /// Lower-case extensions without the dot.
    var raw: [String]
    var photo: [String]
    var video: [String]
    /// Proxies, thumbnails and metadata files written next to the media (never imported).
    var sidecars: [String]
    /// Regular expressions for folder names inside DCIM.
    var dcimFolderPatterns: [String]
    /// Regular expressions for file names without extension.
    var fileNamePatterns: [String]
    var pairing: CatalogPairing
    var bursts: String?
    /// true when the folder and file-name facts were checked against a source.
    var verified: Bool
    var verificationNote: String?
}

struct CatalogTestedFirmware: Codable, Hashable, Sendable {
    var version: String
    var note: String?
}

struct CatalogModel: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// EXIF / TIFF Model strings exactly as the camera writes them.
    var exifModels: [String]
    /// "app" (the app's own cameras), "official" (manufacturer page), "community" (open-source data).
    var verification: String
    var source: String
    /// `CameraModel.rawValue` when the app has a dedicated screen for this camera.
    var appCamera: String?
    var cardTypes: [String]
    /// Fields of this entry that were not checked against a source.
    var unverifiedFields: [String]
    /// The firmware the app was last tested with on this camera, when recorded.
    var testedFirmware: CatalogTestedFirmware?
}

struct CatalogBrand: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// EXIF / TIFF Make strings.
    var exifMakes: [String]
    var sources: [CatalogSource]
    /// How firmware versions compare: "decimal" ("1.1" == "1.10" < "1.2") or "components" (1.2 < 1.10).
    var versionScheme: String
    var files: CatalogFiles
    var routes: [CatalogRoute]
    var models: [CatalogModel]
}

struct CameraCatalog: Codable, Hashable, Sendable {
    var schemaVersion: Int
    var checked: String
    var note: String?
    var brands: [CatalogBrand]

    static let resourceName = "CameraCatalog"

    static func load(from data: Data) throws -> CameraCatalog {
        try JSONDecoder().decode(CameraCatalog.self, from: data)
    }

    /// The JSON bundled with the app (nil if missing or unreadable).
    static func bundled(in bundle: Bundle = .main) -> CameraCatalog? {
        guard let url = bundle.url(forResource: resourceName, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? load(from: data)
    }

    /// Loaded once from the main bundle.
    static let shared: CameraCatalog? = bundled()

    var allModels: [(brand: CatalogBrand, model: CatalogModel)] {
        brands.flatMap { brand in brand.models.map { (brand, $0) } }
    }

    func brand(id: String) -> CatalogBrand? { brands.first { $0.id == id } }

    func model(id: String) -> (brand: CatalogBrand, model: CatalogModel)? {
        for brand in brands {
            if let model = brand.models.first(where: { $0.id == id }) { return (brand, model) }
        }
        return nil
    }

    /// The catalog entry of one of the app's own cameras.
    func model(for camera: CameraModel) -> (brand: CatalogBrand, model: CatalogModel)? {
        allModels.first { $0.model.appCamera == camera.rawValue }
    }

    // MARK: Validation

    static let validVerifications: Set<String> = ["app", "official", "community"]
    static let validVersionSchemes: Set<String> = ["decimal", "components"]
    static let validPairingRules: Set<String> = ["same-stem"]

    /// Everything wrong with the data, one sentence each; empty when valid.
    func validationProblems() -> [String] {
        var problems: [String] = []
        var brandIDs: Set<String> = []
        var modelIDs: Set<String> = []
        var exifKeys: [String: String] = [:]
        if schemaVersion != 1 { problems.append("schemaVersion \(schemaVersion) is not 1") }
        if !CameraCatalog.isISODate(checked) { problems.append("checked \"\(checked)\" is not yyyy-MM-dd") }
        for brand in brands {
            if !brandIDs.insert(brand.id).inserted { problems.append("duplicate brand id \(brand.id)") }
            if !CameraCatalog.isID(brand.id) { problems.append("brand id \(brand.id) must be lower-case letters, digits and dashes") }
            if brand.exifMakes.isEmpty || brand.exifMakes.contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                problems.append("\(brand.id): exifMakes must be non-empty")
            }
            if brand.sources.isEmpty { problems.append("\(brand.id): no sources") }
            for source in brand.sources {
                if !CameraCatalog.isWebAddress(source.url) { problems.append("\(brand.id): source \(source.url) is not a web address") }
                if !CameraCatalog.isISODate(source.checked) { problems.append("\(brand.id): source date \(source.checked) is not yyyy-MM-dd") }
            }
            if !CameraCatalog.validVersionSchemes.contains(brand.versionScheme) {
                problems.append("\(brand.id): versionScheme \(brand.versionScheme) is not one of \(CameraCatalog.validVersionSchemes.sorted())")
            }
            let files = brand.files
            for (label, list) in [("raw", files.raw), ("photo", files.photo), ("video", files.video), ("sidecars", files.sidecars)] {
                for ext in list where ext != ext.lowercased() || ext.hasPrefix(".") || ext.isEmpty {
                    problems.append("\(brand.id): \(label) extension \"\(ext)\" must be lower-case without a dot")
                }
            }
            let mediaSets = [Set(files.raw), Set(files.photo), Set(files.video), Set(files.sidecars)]
            for i in 0..<mediaSets.count {
                for j in (i + 1)..<mediaSets.count where !mediaSets[i].isDisjoint(with: mediaSets[j]) {
                    problems.append("\(brand.id): extension listed twice: \(mediaSets[i].intersection(mediaSets[j]).sorted())")
                }
            }
            for pattern in files.dcimFolderPatterns + files.fileNamePatterns where (try? NSRegularExpression(pattern: pattern)) == nil {
                problems.append("\(brand.id): invalid pattern \(pattern)")
            }
            if !CameraCatalog.validPairingRules.contains(files.pairing.rule) {
                problems.append("\(brand.id): pairing rule \(files.pairing.rule) unknown")
            }
            let brandModelIDs = Set(brand.models.map(\.id))
            for route in brand.routes {
                if route.status != .unknown && (route.source ?? "").isEmpty {
                    problems.append("\(brand.id): route \(route.route.rawValue) \"\(route.family)\" is \(route.status.rawValue) without a source")
                }
                if let source = route.source, route.status == .protocolDocumented || route.status == .communityReverseEngineered,
                   !CameraCatalog.isWebAddress(source) {
                    problems.append("\(brand.id): route \"\(route.family)\" source must be a web address")
                }
                if route.status == .supportedInApp, let source = route.source, !source.hasPrefix("CameraTransfer/") {
                    problems.append("\(brand.id): supported-in-app route \"\(route.family)\" must cite the app source file")
                }
                for id in route.models ?? [] where !brandModelIDs.contains(id) {
                    problems.append("\(brand.id): route \"\(route.family)\" names unknown model \(id)")
                }
            }
            for model in brand.models {
                if !modelIDs.insert(model.id).inserted { problems.append("duplicate model id \(model.id)") }
                if !CameraCatalog.isID(model.id) { problems.append("model id \(model.id) must be lower-case letters, digits and dashes") }
                if model.name.isEmpty { problems.append("\(model.id): empty name") }
                if model.exifModels.isEmpty && !model.unverifiedFields.contains("exifModels") {
                    problems.append("\(model.id): exifModels is empty (list \"exifModels\" in unverifiedFields if they are not known)")
                }
                for alias in model.exifModels {
                    if alias.trimmingCharacters(in: .whitespaces).isEmpty { problems.append("\(model.id): empty EXIF alias") }
                    let key = CameraCatalog.normalized(alias)
                    if let other = exifKeys[key], other != model.id {
                        problems.append("EXIF model \"\(alias)\" used by both \(other) and \(model.id)")
                    }
                    exifKeys[key] = model.id
                }
                if !CameraCatalog.validVerifications.contains(model.verification) {
                    problems.append("\(model.id): verification \(model.verification) is not one of \(CameraCatalog.validVerifications.sorted())")
                }
                if model.source.isEmpty { problems.append("\(model.id): no source") }
                if let app = model.appCamera, CameraModel(rawValue: app) == nil {
                    problems.append("\(model.id): appCamera \(app) is not a CameraModel")
                }
                if model.verification == "app" && model.appCamera == nil {
                    problems.append("\(model.id): verification \"app\" needs appCamera")
                }
            }
        }
        for camera in CameraModel.allCases where model(for: camera) == nil {
            problems.append("the app's camera \(camera.rawValue) has no catalog entry")
        }
        return problems
    }

    static func isISODate(_ text: String) -> Bool {
        text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    static func isID(_ text: String) -> Bool {
        text.range(of: #"^[a-z0-9]+(-[a-z0-9]+)*$"#, options: .regularExpression) != nil
    }

    /// A web address in the data (never opened by the app itself).
    static func isWebAddress(_ text: String) -> Bool {
        guard let components = URLComponents(string: text), let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = components.host else { return false }
        return host.contains(".")
    }

    /// Upper-cased, NUL and surrounding whitespace removed, inner runs of whitespace collapsed.
    static func normalized(_ text: String?) -> String {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ").uppercased()
    }
}
