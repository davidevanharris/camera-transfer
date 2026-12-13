import Foundation

/// The newest firmware version this device saw for each camera (from a photo's EXIF or the camera's
/// Wi-Fi details), kept on this device so the firmware row can compare it with the bundled data.
/// Learned offline only.
struct FirmwareSighting: Codable, Equatable, Sendable {
    var make: String?
    var model: String?
    var version: String
    var seen: Date
    /// "a photo" or "the camera over Wi-Fi".
    var via: String
}

final class FirmwareSightingStore: @unchecked Sendable {
    static let shared = FirmwareSightingStore(defaults: .standard)
    static let key = "firmwareSightings"

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Store key: the catalog model id when the camera is known, else the normalized EXIF model.
    static func key(make: String?, model: String?, catalog: CameraCatalog?) -> String? {
        if let catalog, let match = catalog.match(make: make, model: model), let id = match.modelID { return id }
        guard let model, !model.isEmpty else { return nil }
        return "exif:" + CameraCatalog.normalized(model)
    }

    private func load() -> [String: FirmwareSighting] {
        guard let data = defaults.data(forKey: FirmwareSightingStore.key) else { return [:] }
        return (try? JSONDecoder().decode([String: FirmwareSighting].self, from: data)) ?? [:]
    }

    /// Records a camera firmware sighting (lenses are ignored here). A newer sighting replaces an older one.
    func record(_ reported: ReportedFirmware, catalog: CameraCatalog? = CameraCatalog.shared, now: Date = Date()) {
        guard reported.kind == .camera,
              let key = FirmwareSightingStore.key(make: reported.make, model: reported.model, catalog: catalog) else { return }
        let via: String
        switch reported.source {
        case .exif: via = "a photo"
        case .cameraWiFi: via = "the camera over Wi-Fi"
        case .bluetooth: via = "the camera over Bluetooth"
        case .other(let text): via = text
        }
        lock.lock()
        defer { lock.unlock() }
        var all = load()
        if let existing = all[key], existing.version == reported.version.description, now.timeIntervalSince(existing.seen) < 3600 {
            return
        }
        all[key] = FirmwareSighting(make: reported.make, model: reported.model, version: reported.version.description, seen: now, via: via)
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: FirmwareSightingStore.key) }
    }

    func sighting(forCatalogModelID id: String) -> FirmwareSighting? {
        lock.lock()
        defer { lock.unlock() }
        return load()[id]
    }
}

/// What the firmware row shows for one camera: the version seen, the bundled data's latest, and the
/// official page. Pure.
struct FirmwareSummary: Equatable, Sendable {
    /// "Firmware 1.10 · update available: 1.11 (released 2026-10-02)"
    var line: String
    var advice: FirmwareAdvice?
    /// "Firmware data checked on 2026-12-13; newer versions may exist."
    var freshness: String?
    var officialURL: String?
    /// "Ricoh's site"
    var siteName: String?
    var testedNote: String?

    static func make(modelID: String, sighting: FirmwareSighting?, catalog: CameraCatalog, firmware: FirmwareCatalog) -> FirmwareSummary {
        let product = firmware.product(forCatalogModelID: modelID)
        let entry = catalog.model(id: modelID)
        var tested: String?
        if let entry, let appCamera = entry.model.appCamera, let camera = CameraModel(rawValue: appCamera) {
            tested = FirmwareAdvisor.testedFirmwareNote(for: camera, catalog: catalog)
        }
        let freshness = product.flatMap { FirmwareAdvisor.freshnessText($0, firmware: firmware) }
            ?? firmware.generated.map { "Firmware data from \($0); this camera has not been read yet." }
        let url = product.map { $0.userURL ?? $0.notesURL ?? $0.hintNotesURL ?? $0.pageURL }
        let site = product.map(FirmwareAdvisor.siteName)
        let released = product?.releaseDate.map { " (released \($0))" } ?? ""

        if let sighting, let version = FirmwareVersion.parse(sighting.version) {
            let reported = ReportedFirmware(kind: .camera, make: sighting.make ?? entry?.brand.name,
                                            model: sighting.model ?? entry?.model.exifModels.first,
                                            version: version, source: .other(sighting.via))
            let advice = FirmwareAdvisor.advice(for: reported, catalog: catalog, firmware: firmware)
            var line = "Firmware \(sighting.version)"
            switch advice.state {
            case .updateAvailable:
                line += " \u{00B7} update available: \(product?.latestVersion ?? "newer version")\(released)"
            case .upToDate:
                line += " \u{00B7} the latest the app knows of"
            case .newerThanKnown:
                line += " \u{00B7} newer than the app\u{2019}s data (\(product?.latestVersion ?? "?"))"
            case .noData, .unknownProduct:
                line += " \u{00B7} the app can\u{2019}t tell whether it\u{2019}s current"
            }
            return FirmwareSummary(line: line, advice: advice, freshness: freshness, officialURL: url, siteName: site, testedNote: tested)
        }
        let line: String
        if let latest = product?.latestVersion, product?.status == .ok || product?.status == .fetchFailed {
            line = "Latest firmware: \(latest)\(released). Your camera\u{2019}s version isn\u{2019}t known yet."
        } else {
            line = "Your camera\u{2019}s firmware version isn\u{2019}t known yet, and the app has no version for it."
        }
        return FirmwareSummary(line: line, advice: nil, freshness: freshness, officialURL: url, siteName: site, testedNote: tested)
    }
}
