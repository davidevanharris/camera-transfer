import Foundation

// Firmware suggestions without any networking. A GitHub Actions workflow (tools/firmware,
// .github/workflows/firmware-check.yml) reads the manufacturers' official firmware pages and writes
// FirmwareVersions.json, which ships inside the next app build. The app compares that data with the
// firmware a camera or lens reports (EXIF of imported files, or the camera's own local Wi-Fi API) and
// shows a suggestion. The app never opens the manufacturer's page itself: the address is shown as
// text, and only a tap by the user hands it to Safari.

// MARK: - Bundled data

enum FirmwareCheckStatus: String, Codable, Sendable {
    /// Parsed from the official page on the `checked` date.
    case ok
    /// The page could not be downloaded on the last attempt (earlier values are kept, if any).
    case fetchFailed = "fetch-failed"
    /// The page changed and could not be read reliably; no version is guessed.
    case parseFailed = "parse-failed"
    /// The page is not machine-readable; a person checks `pageURL`.
    case manual
    /// Not checked yet.
    case notChecked = "not-checked"
}

struct FirmwareProduct: Codable, Hashable, Sendable, Identifiable {
    var id: String
    /// "camera" or "lens".
    var kind: String
    var brand: String
    var name: String
    /// The camera's id in CameraCatalog.json (cameras only).
    var catalogModelId: String?
    /// EXIF LensModel strings (lenses only).
    var exifLensModels: [String]?
    /// The official page that was read.
    var pageURL: String
    /// The official page to show the user (often the same; sometimes an English page).
    var userURL: String?
    var status: FirmwareCheckStatus
    /// "yyyy-MM-dd" of the last successful read.
    var checked: String?
    /// "yyyy-MM-dd" of the last attempt.
    var attempted: String?
    var latestVersion: String?
    /// "yyyy-MM-dd" as published by the manufacturer.
    var releaseDate: String?
    var notesURL: String?
    var downloadURL: String?
    var message: String?
    /// Manual entries: the newest release notes the page links to, and their date (not a version).
    var hintNotesURL: String?
    var hintNotesDate: String?
}

struct FirmwareCatalog: Codable, Hashable, Sendable {
    var schemaVersion: Int
    /// "yyyy-MM-dd" of the last workflow run that wrote the file; nil before the first run.
    var generated: String?
    var products: [FirmwareProduct]

    static let resourceName = "FirmwareVersions"

    static func load(from data: Data) throws -> FirmwareCatalog {
        try JSONDecoder().decode(FirmwareCatalog.self, from: data)
    }

    static func bundled(in bundle: Bundle = .main) -> FirmwareCatalog? {
        guard let url = bundle.url(forResource: resourceName, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? load(from: data)
    }

    static let shared: FirmwareCatalog? = bundled()

    func product(forCatalogModelID id: String) -> FirmwareProduct? {
        products.first { $0.kind == "camera" && $0.catalogModelId == id }
    }

    func product(forLensModel lensModel: String) -> FirmwareProduct? {
        let key = CameraCatalog.normalized(lensModel)
        guard !key.isEmpty else { return nil }
        return products.first { product in
            product.kind == "lens" && (product.exifLensModels ?? []).contains { CameraCatalog.normalized($0) == key }
        }
    }

    /// Problems with the data, for tests.
    func validationProblems(catalog: CameraCatalog?) -> [String] {
        var problems: [String] = []
        var ids: Set<String> = []
        for product in products {
            if !ids.insert(product.id).inserted { problems.append("duplicate firmware product \(product.id)") }
            if product.kind != "camera" && product.kind != "lens" { problems.append("\(product.id): kind \(product.kind)") }
            if !CameraCatalog.isWebAddress(product.pageURL) { problems.append("\(product.id): pageURL is not a web address") }
            if product.kind == "camera" {
                guard let id = product.catalogModelId else {
                    problems.append("\(product.id): camera without catalogModelId")
                    continue
                }
                if let catalog, catalog.model(id: id) == nil { problems.append("\(product.id): unknown catalog model \(id)") }
            }
            if product.status == .ok {
                if product.latestVersion.flatMap(FirmwareVersion.parse) == nil { problems.append("\(product.id): ok without a readable version") }
                if product.checked == nil { problems.append("\(product.id): ok without a checked date") }
            }
            if product.status == .parseFailed || product.status == .manual || product.status == .notChecked,
               product.latestVersion != nil && product.checked == nil {
                problems.append("\(product.id): a version without a successful check")
            }
            for date in [product.checked, product.attempted, product.releaseDate].compactMap({ $0 }) where !CameraCatalog.isISODate(date) {
                problems.append("\(product.id): date \(date) is not yyyy-MM-dd")
            }
        }
        return problems
    }
}

// MARK: - What a device reports

/// A firmware version the app learned without the internet.
struct ReportedFirmware: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable { case camera, lens }

    enum Source: Hashable, Sendable {
        /// EXIF Software (or ExifAux Firmware) of an imported file.
        case exif
        /// The camera's own API on its local Wi-Fi (Ricoh /v1/props).
        case cameraWiFi
        /// A Bluetooth version query (DJI R SDK).
        case bluetooth
        /// Supplied by the caller (e.g. a maker-note value read elsewhere).
        case other(String)
    }

    var kind: Kind
    var make: String?
    /// Camera EXIF Model, or the lens EXIF LensModel.
    var model: String?
    var version: FirmwareVersion
    var source: Source

    /// Software names that are not camera firmware (editors rewrite EXIF Software).
    static let editorMarkers = ["ADOBE", "LIGHTROOM", "PHOTOSHOP", "CAPTURE ONE", "DARKTABLE", "GIMP", "AFFINITY",
                                "PHOTOS", "IOS", "MACOS", "WINDOWS", "SNAPSEED", "DXO", "LUMINAR", "PIXELMATOR",
                                "PHOTO SUPER APP", "RAWTHERAPEE", "ON1", "DIGIKAM", "EXIFTOOL", "PICASA", "SILKYPIX",
                                "OM WORKSPACE", "IMAGING EDGE", "DIGITAL PHOTO PROFESSIONAL", "NX STUDIO", "QUIK", "MIMO"]

    /// The camera firmware from an ImageIO-style property dictionary (`CGImageSourceCopyPropertiesAtIndex`
    /// with string keys, as `ImportMetadata.parse` takes it). Uses TIFF Software, then ExifAux Firmware.
    /// nil when there is no make or model, or Software names an editor.
    static func fromEXIF(_ properties: [String: Any]) -> ReportedFirmware? {
        let tiff = properties["{TIFF}"] as? [String: Any] ?? [:]
        let aux = properties["{ExifAux}"] as? [String: Any] ?? [:]
        let make = clean(tiff["Make"] as? String)
        let model = clean(tiff["Model"] as? String)
        guard make != nil || model != nil else { return nil }
        for candidate in [clean(tiff["Software"] as? String), clean(aux["Firmware"] as? String)].compactMap({ $0 }) {
            let upper = candidate.uppercased()
            if editorMarkers.contains(where: { upper.contains($0) }) { continue }
            if let version = FirmwareVersion.parse(candidate) {
                return ReportedFirmware(kind: .camera, make: make, model: model, version: version, source: .exif)
            }
        }
        return nil
    }

    /// From what a camera's Wi-Fi API returned (`CameraClient.deviceInfo()`; today only the Ricoh
    /// client fills `firmware`).
    static func fromDeviceInfo(_ info: CameraDeviceInfo, make: String? = nil) -> ReportedFirmware? {
        guard let text = info.firmware, let version = FirmwareVersion.parse(text) else { return nil }
        return ReportedFirmware(kind: .camera, make: make, model: info.model, version: version, source: .cameraWiFi)
    }

    private static func clean(_ text: String?) -> String? {
        let value = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return value.isEmpty ? nil : value
    }
}

/// Anything that can tell the app which firmware is in use (a connected camera, an imported file).
/// The UI calls this later; implementations must not use the internet.
protocol FirmwareReporting: Sendable {
    func reportedFirmware() async -> [ReportedFirmware]
}

/// A `FirmwareReporting` for a connected `CameraClient` (asks the camera on its local network).
struct CameraClientFirmwareReporter: FirmwareReporting {
    let client: CameraClient
    let make: String?

    func reportedFirmware() async -> [ReportedFirmware] {
        guard let info = try? await client.deviceInfo(), let reported = ReportedFirmware.fromDeviceInfo(info, make: make) else { return [] }
        return [reported]
    }
}

// MARK: - Advice

struct FirmwareAdvice: Hashable, Sendable {
    enum State: String, Hashable, Sendable {
        case updateAvailable
        case upToDate
        /// The device reports a newer version than the bundled data knows.
        case newerThanKnown
        /// The data has no version (manual page, failed check, not checked yet).
        case noData
        /// The device is not in the catalog or the firmware list.
        case unknownProduct
    }

    var state: State
    /// One or two sentences for the UI.
    var message: String
    /// "Firmware data checked on 2026-12-13; newer versions may exist."
    var freshness: String?
    /// Official page as text. The UI shows it and opens it in Safari only when the user taps it.
    var officialURL: String?
    var productID: String?
}

enum FirmwareAdvisor {
    /// Compares one reported version with the bundled data.
    static func advice(for reported: ReportedFirmware, catalog: CameraCatalog, firmware: FirmwareCatalog) -> FirmwareAdvice {
        var product: FirmwareProduct?
        var name = reported.model ?? "this camera"
        var scheme = FirmwareVersion.Scheme.components
        switch reported.kind {
        case .camera:
            if let match = catalog.match(make: reported.make, model: reported.model), let brand = catalog.brand(id: match.brandID) {
                scheme = FirmwareVersion.Scheme(rawValue: brand.versionScheme) ?? .components
                if let modelID = match.modelID, let model = brand.models.first(where: { $0.id == modelID }) {
                    name = model.name
                    product = firmware.product(forCatalogModelID: modelID)
                }
            }
        case .lens:
            product = reported.model.flatMap(firmware.product(forLensModel:))
            if let product {
                name = product.name
                if let brand = catalog.brands.first(where: { CameraCatalog.normalized($0.name).contains(CameraCatalog.normalized(product.brand)) }) {
                    scheme = FirmwareVersion.Scheme(rawValue: brand.versionScheme) ?? .components
                }
            }
        }
        let have = reported.version.description
        guard let product else {
            return FirmwareAdvice(state: .unknownProduct,
                                  message: "Firmware \(have) on your \(name). The app has no firmware data for it yet.",
                                  freshness: nil, officialURL: nil, productID: nil)
        }
        let site = siteName(product)
        let url = product.userURL ?? product.notesURL ?? product.hintNotesURL ?? product.pageURL
        let freshness = freshnessText(product, firmware: firmware)
        guard product.status == .ok || product.status == .fetchFailed,
              let latestText = product.latestVersion, let latest = FirmwareVersion.parse(latestText) else {
            var reason: String
            switch product.status {
            case .manual:
                reason = "\(product.brand)'s firmware page has to be checked by hand"
                if let date = product.hintNotesDate { reason += " (newest release notes dated \(date))" }
            case .parseFailed: reason = "\(product.brand)'s firmware page could not be read on the last check"
            case .fetchFailed: reason = "\(product.brand)'s firmware page could not be reached on the last check"
            case .notChecked, .ok: reason = "the firmware data has not been checked yet"
            }
            return FirmwareAdvice(state: .noData,
                                  message: "You have firmware \(have) on your \(name). The app cannot tell whether it is current: \(reason). See \(site): \(url)",
                                  freshness: freshness, officialURL: url, productID: product.id)
        }
        let order = FirmwareVersion.compare(reported.version, latest, scheme: scheme)
        if order < 0 {
            var message = "Firmware \(latestText) is available for your \(name) (you have \(have))."
            if let date = product.releaseDate { message += " Released \(date)." }
            message += " Update from \(site): \(url)"
            return FirmwareAdvice(state: .updateAvailable, message: message, freshness: freshness, officialURL: url, productID: product.id)
        }
        if order == 0 {
            return FirmwareAdvice(state: .upToDate, message: "Your \(name) has firmware \(have), the latest the app knows of.",
                                  freshness: freshness, officialURL: url, productID: product.id)
        }
        return FirmwareAdvice(state: .newerThanKnown,
                              message: "Your \(name) has firmware \(have), newer than the \(latestText) in the app's data.",
                              freshness: freshness, officialURL: url, productID: product.id)
    }

    /// "Firmware data checked on 2026-12-13; newer versions may exist."
    static func freshnessText(_ product: FirmwareProduct, firmware: FirmwareCatalog) -> String? {
        if let checked = product.checked {
            var text = "Firmware data checked on \(checked); newer versions may exist."
            if product.status == .fetchFailed, let attempted = product.attempted {
                text += " The check on \(attempted) could not reach the page."
            }
            return text
        }
        if let generated = firmware.generated { return "Firmware data from \(generated); this product has not been read yet." }
        return nil
    }

    /// "Ricoh's site".
    static func siteName(_ product: FirmwareProduct) -> String {
        let brand = product.brand.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? product.brand
        return brand.hasSuffix("s") ? "\(brand)' site" : "\(brand)'s site"
    }

    /// "This app was last tested with firmware 1.11 on the GR IV." for the app's own cameras.
    static func testedFirmwareNote(for camera: CameraModel, catalog: CameraCatalog) -> String {
        guard let entry = catalog.model(for: camera) else { return "No firmware test is recorded for this camera." }
        if let tested = entry.model.testedFirmware {
            return "This app was last tested with firmware \(tested.version) on the \(entry.model.name)."
        }
        return "No firmware test is recorded for the \(entry.model.name) yet."
    }
}
