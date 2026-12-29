import Foundation

// The importer: one flow for memory cards (card reader), cameras over USB (mass storage or PTP), and
// folders picked in the Files picker. Everything in this file is pure so it can be unit-tested.

enum ImportMediaKind: String, Codable, CaseIterable, Sendable {
    case photo
    case raw
    case video

    /// nil for files the importer ignores (sidecars, proxies, other files).
    static func classify(_ filename: String) -> ImportMediaKind? {
        switch CardFileKind.classify(filename) {
        case .photo: return .photo
        case .raw: return .raw
        case .video: return .video
        case .sidecar, .other: return nil
        }
    }

    var label: String {
        switch self {
        case .photo: return "Photos"
        case .raw: return "RAW"
        case .video: return "Videos"
        }
    }

    var systemImage: String {
        switch self {
        case .photo: return "photo"
        case .raw: return "camera.aperture"
        case .video: return "video"
        }
    }
}

/// One file on an import source.
struct ImportItem: Identifiable, Hashable, Sendable {
    /// Unique within its source (the relative path, or the device's own id).
    let id: String
    let filename: String
    /// "/"-separated path starting at DCIM when there is one (same convention as the old card import).
    let relativePath: String
    let kind: ImportMediaKind
    let size: Int64
    /// EXIF capture time as naive camera-clock time stored as UTC (see `CaptureTime`); nil until known.
    var captureDate: Date?
    /// The file's modification date (a real instant).
    var modified: Date?
    /// EXIF camera model, once known.
    var cameraModelName: String?
    var pixelWidth: Int?
    var pixelHeight: Int?

    init(id: String, filename: String, relativePath: String, kind: ImportMediaKind, size: Int64,
         captureDate: Date? = nil, modified: Date? = nil, cameraModelName: String? = nil) {
        self.id = id
        self.filename = filename
        self.relativePath = relativePath
        self.kind = kind
        self.size = size
        self.captureDate = captureDate
        self.modified = modified
        self.cameraModelName = cameraModelName
    }

    /// The same file under another id (an older record's id form).
    func withID(_ id: String) -> ImportItem {
        var copy = ImportItem(id: id, filename: filename, relativePath: relativePath, kind: kind, size: size,
                              captureDate: captureDate, modified: modified, cameraModelName: cameraModelName)
        copy.pixelWidth = pixelWidth
        copy.pixelHeight = pixelHeight
        return copy
    }

    var ext: String { (filename as NSString).pathExtension.lowercased() }
    var stem: String { RawPairing.stem(of: filename) }
    var directory: String { (relativePath as NSString).deletingLastPathComponent.uppercased() }
    var isJPEG: Bool { ext == "jpg" || ext == "jpeg" }

    /// Date used for ordering and grouping, in the naive camera-clock representation.
    var sortDate: Date {
        if let captureDate { return captureDate }
        if let modified { return CaptureTimeReader.cameraClock(fromLocal: modified) }
        return Date(timeIntervalSince1970: 0)
    }

    var identity: ContentIdentity {
        ContentIdentity(filename: filename,
                        size: size,
                        captureDate: captureDate,
                        path: relativePath,
                        modified: modified)
    }

    /// Key used by the old "Import from card or USB" history (path + size + modification second).
    var legacyCardKey: String? {
        guard let modified else { return nil }
        return CardImport.importKey(relativePath: relativePath, size: size, modified: modified)
    }
}

/// EXIF summary shown in the inspector before import.
struct ImportMetadata: Equatable, Sendable {
    var cameraMake: String?
    var cameraModel: String?
    var lensModel: String?
    var exposureTime: Double?
    var fNumber: Double?
    var iso: Int?
    var focalLength: Double?
    var captureDate: Date?
    var hasGPS = false
    var pixelWidth: Int?
    var pixelHeight: Int?
    var duration: Double?

    /// Parses an ImageIO-style property dictionary (`CGImageSourceCopyPropertiesAtIndex`, or the
    /// dictionary ImageCaptureCore returns for a camera file). String keys keep this pure.
    static func parse(_ properties: [String: Any]) -> ImportMetadata {
        var result = ImportMetadata()
        let exif = properties["{Exif}"] as? [String: Any] ?? [:]
        let tiff = properties["{TIFF}"] as? [String: Any] ?? [:]
        let aux = properties["{ExifAux}"] as? [String: Any] ?? [:]
        result.cameraMake = (tiff["Make"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        result.cameraModel = (tiff["Model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        result.lensModel = (exif["LensModel"] as? String) ?? (aux["LensModel"] as? String)
        result.exposureTime = number(exif["ExposureTime"])
        result.fNumber = number(exif["FNumber"])
        if let list = exif["ISOSpeedRatings"] as? [Any], let first = list.first, let value = number(first) {
            result.iso = whole(value)
        } else if let value = number(exif["ISOSpeedRatings"]) {
            result.iso = whole(value)
        }
        result.focalLength = number(exif["FocalLength"])
        if let text = exif["DateTimeOriginal"] as? String {
            result.captureDate = CaptureTimeReader.parseEXIF(text)
        } else if let text = tiff["DateTime"] as? String {
            result.captureDate = CaptureTimeReader.parseEXIF(text)
        }
        if let gps = properties["{GPS}"] as? [String: Any], !gps.isEmpty {
            result.hasGPS = true
        }
        result.pixelWidth = number(properties["PixelWidth"]).flatMap(whole) ?? number(exif["PixelXDimension"]).flatMap(whole)
        result.pixelHeight = number(properties["PixelHeight"]).flatMap(whole) ?? number(exif["PixelYDimension"]).flatMap(whole)
        return result
    }

    /// A whole number from a metadata value, nil when it is not finite or out of range (a damaged file
    /// can say anything; `Int(_:)` would crash on NaN, infinity or huge values).
    static func whole(_ value: Double) -> Int? {
        guard value.isFinite, value > -1e15, value < 1e15 else { return nil }
        return Int(value)
    }

    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let value as Double: return value
        case let value as Int: return Double(value)
        case let value as NSNumber: return value.doubleValue
        case let value as String: return Double(value)
        default: return nil
        }
    }

    var exposureText: String? {
        guard let exposureTime, exposureTime > 0 else { return nil }
        guard exposureTime.isFinite else { return nil }
        if exposureTime >= 1 { return String(format: "%.1f s", exposureTime) }
        guard let denominator = ImportMetadata.whole((1 / exposureTime).rounded()) else { return nil }
        return "1/\(denominator) s"
    }

    var apertureText: String? { fNumber.map { String(format: "f/%.1f", $0) } }
    var focalText: String? { focalLength.map { String(format: "%.0f mm", $0) } }
    var dimensionsText: String? {
        guard let pixelWidth, let pixelHeight, pixelWidth > 0, pixelHeight > 0 else { return nil }
        return "\(pixelWidth) x \(pixelHeight)"
    }
}

extension CameraModel {
    /// The camera an EXIF make/model belongs to, if it is one of the app's cameras.
    static func fromEXIF(make: String?, model: String?) -> CameraModel? {
        let text = ((make ?? "") + " " + (model ?? "")).uppercased()
        let compact = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "_", with: "")
        guard !compact.isEmpty else { return nil }
        if let olympus = CameraIdentity.recognized(reportedModel: model ?? "") { return olympus }
        if compact.contains("GRIV") { return .ricoh }
        if compact.contains("ILCE-7CR") || compact.contains("ILCE7CR") { return .sony }
        if compact.contains("ACTION6") { return .djiAction6 }
        return nil
    }
}

// MARK: - Content identity

/// What makes two files "the same photo" across sources and sessions: original file name + capture
/// time to the second + byte size. When the capture time is unknown it falls back to path + size +
/// modification time.
struct ContentIdentity: Codable, Hashable, Sendable {
    var filename: String
    var size: Int64
    /// Naive camera-clock seconds since 1970.
    var captureSecond: Int64?
    var path: String?
    var modifiedSecond: Int64?

    init(filename: String, size: Int64, captureDate: Date?, path: String?, modified: Date?) {
        self.filename = filename.uppercased()
        self.size = size
        self.captureSecond = captureDate.map { Int64($0.timeIntervalSince1970.rounded(.down)) }
        self.path = path?.uppercased()
        self.modifiedSecond = modified.map { Int64($0.timeIntervalSince1970.rounded(.down)) }
    }

    /// Index key: identities can only match when this is equal.
    var bucket: String { "\(filename)|\(size)" }

    func matches(_ other: ContentIdentity) -> Bool {
        guard filename == other.filename, size == other.size else { return false }
        if let lhs = captureSecond, let rhs = other.captureSecond {
            // A whole-hour shift (the same file read in another time zone) only for the same path: a
            // camera's file counter that wrapped puts a different photo with the same name and size in
            // another folder, and its time can differ by whole hours by chance (audit finding 2).
            if let lhsPath = path, !lhsPath.isEmpty, lhsPath == other.path {
                return ContentIdentity.timesAgree(lhs, rhs)
            }
            return abs(lhs - rhs) <= 1
        }
        if let lhsPath = path, lhsPath == other.path, let lhs = modifiedSecond, let rhs = other.modifiedSecond {
            // FAT stores modification times with 2-second resolution.
            return abs(lhs - rhs) <= 2
        }
        return false
    }

    /// Capture times agree when they are within `tolerance` seconds, or differ by a whole number of
    /// hours (up to 14) within that tolerance: different sources may interpret the camera's
    /// zone-less clock in different time zones.
    static func timesAgree(_ lhs: Int64, _ rhs: Int64, tolerance: Int64 = 1) -> Bool {
        // Times decoded from a saved index can be anything: a difference past Int64 stops the app.
        let (raw, overflow) = lhs.subtractingReportingOverflow(rhs)
        guard !overflow, raw != .min else { return false }
        let difference = abs(raw)
        if difference <= tolerance { return true }
        guard difference <= 14 * 3600 + tolerance else { return false }
        let remainder = difference % 3600
        return remainder <= tolerance || 3600 - remainder <= tolerance
    }
}

// MARK: - Options

enum ImportWhat: String, Codable, CaseIterable, Identifiable, Sendable {
    case everything, rawOnly, jpegOnly, photosOnly, videosOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .everything: return "Everything"
        case .rawOnly: return "RAW only"
        case .jpegOnly: return "JPEG only"
        case .photosOnly: return "Photos only (no videos)"
        case .videosOnly: return "Videos only"
        }
    }

    func includes(_ item: ImportItem) -> Bool {
        switch self {
        case .everything: return true
        case .rawOnly: return item.kind == .raw
        case .jpegOnly: return item.isJPEG
        case .photosOnly: return item.kind != .video
        case .videosOnly: return item.kind == .video
        }
    }
}

enum RawJPEGHandling: String, Codable, CaseIterable, Identifiable, Sendable {
    case pairAsOne, separate
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pairAsOne: return "One Photos item per RAW+JPEG pair"
        case .separate: return "RAW and JPEG as separate items"
        }
    }
}

enum ImportDestinationKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case photos, appFolder, share
    var id: String { rawValue }
    var label: String {
        switch self {
        case .photos: return "Photos library"
        case .appFolder: return "This app's folder (Files)"
        case .share: return "Share originals…"
        }
    }
}

/// Persisted import options.
struct ImportOptions: Codable, Equatable, Sendable {
    var what: ImportWhat = .everything
    var rawJPEG: RawJPEGHandling = .pairAsOne
    var destination: ImportDestinationKind = .photos
    var alsoKeepCopy = false
    /// Leave out RAWs whose JPEG is already in Photos as a field JPEG (RAW catch-up pairs those).
    var skipRAWsWithFieldJPEG = true
    /// Delete from the card after a verified import. Off again for each new source unless remembered.
    var deleteAfterImport = false
    var rememberDelete = false
    /// Videos downloaded from a camera over Wi-Fi (DJI Osmo Action 6) are added to Photos (with
    /// "After download, also add to Photos") only when this is on and "Import" includes videos.
    /// Off by default, like the card-import "Add videos to Photos" option it replaces.
    var addWiFiVideosToPhotos = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case what, rawJPEG, destination, alsoKeepCopy, skipRAWsWithFieldJPEG, deleteAfterImport, rememberDelete
        case addWiFiVideosToPhotos
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ImportOptions()
        what = ((try? c.decodeIfPresent(ImportWhat.self, forKey: .what)) ?? nil) ?? d.what
        rawJPEG = ((try? c.decodeIfPresent(RawJPEGHandling.self, forKey: .rawJPEG)) ?? nil) ?? d.rawJPEG
        destination = ((try? c.decodeIfPresent(ImportDestinationKind.self, forKey: .destination)) ?? nil) ?? d.destination
        alsoKeepCopy = ((try? c.decodeIfPresent(Bool.self, forKey: .alsoKeepCopy)) ?? nil) ?? d.alsoKeepCopy
        skipRAWsWithFieldJPEG = ((try? c.decodeIfPresent(Bool.self, forKey: .skipRAWsWithFieldJPEG)) ?? nil) ?? d.skipRAWsWithFieldJPEG
        deleteAfterImport = ((try? c.decodeIfPresent(Bool.self, forKey: .deleteAfterImport)) ?? nil) ?? d.deleteAfterImport
        rememberDelete = ((try? c.decodeIfPresent(Bool.self, forKey: .rememberDelete)) ?? nil) ?? d.rememberDelete
        addWiFiVideosToPhotos = ((try? c.decodeIfPresent(Bool.self, forKey: .addWiFiVideosToPhotos)) ?? nil) ?? d.addWiFiVideosToPhotos
    }

    static let defaultsKey = "importer.options"
    /// The removed card-import options of the DJI (its "Add videos to Photos" carries over once).
    static let legacyDJICardImportKey = "cardImportOptions.djiAction6"

    static func load(_ defaults: UserDefaults = .standard) -> ImportOptions {
        guard let data = defaults.data(forKey: defaultsKey),
              let options = try? JSONDecoder().decode(ImportOptions.self, from: data) else {
            var fresh = ImportOptions()
            fresh.addWiFiVideosToPhotos = legacyDJIAddVideos(defaults)
            return fresh
        }
        return options
    }

    private static func legacyDJIAddVideos(_ defaults: UserDefaults) -> Bool {
        guard let data = defaults.data(forKey: legacyDJICardImportKey),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["addVideos"] as? Bool ?? false
    }

    /// Whether a camera's Wi-Fi download path adds videos to Photos (see `addWiFiVideosToPhotos`).
    var addsWiFiVideosToPhotos: Bool {
        guard addWiFiVideosToPhotos else { return false }
        switch what {
        case .everything, .videosOnly: return true
        case .rawOnly, .jpegOnly, .photosOnly: return false
        }
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: ImportOptions.defaultsKey)
        }
    }

    /// Options for a newly connected source: "delete after import" goes back off unless remembered.
    func forNewSource() -> ImportOptions {
        var copy = self
        if !rememberDelete { copy.deleteAfterImport = false }
        return copy
    }

    /// Delete only makes sense for verified imports into Photos or the app folder, never for Share.
    var allowsDelete: Bool { destination != .share }
}
