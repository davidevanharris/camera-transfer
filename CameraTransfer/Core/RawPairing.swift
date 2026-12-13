import Foundation
import ImageIO

// RAW catch-up: matching RAW files that arrive later (card reader, folder, camera) with the field JPEGs
// the app already added to Photos, and planning what to do with each RAW. Everything in this file is
// pure (no PhotoKit) so it can be unit-tested.

/// Role of a file for RAW catch-up. Broader than `FileKind`: HEIF files count as a "JPEG" sibling.
enum PairingFileRole: Equatable, Sendable {
    case raw
    case jpeg
    case other
}

/// When the camera took the picture.
struct CaptureTime: Codable, Hashable, Sendable {
    /// The camera's clock reading stored *as if it were UTC*. EXIF DateTimeOriginal has no reliable
    /// time zone, so keeping the naive wall-clock time makes values read on different days, or with the
    /// phone in a different time zone, compare correctly.
    var date: Date
    /// true when it came from a file or camera-listing date instead of EXIF DateTimeOriginal.
    /// Approximate times only have to fall on the same calendar day to match.
    var isApproximate: Bool

    init(date: Date, isApproximate: Bool) {
        self.date = date
        self.isApproximate = isApproximate
    }
}

enum RawPairing {
    /// Includes the RAW types the camera catalog lists for GoPro (GPR), Ricoh/Pentax (PEF),
    /// Hasselblad (3FR, FFF) and Sigma (X3F).
    static let rawExtensions: Set<String> = ["orf", "ori", "dng", "arw", "raf", "cr3", "nef", "rw2",
                                             "gpr", "pef", "3fr", "fff", "x3f"]
    static let jpegExtensions: Set<String> = ["jpg", "jpeg", "hif", "heic"]
    /// Default capture-time tolerance between a RAW and its field JPEG.
    static let defaultTolerance: TimeInterval = 3

    static func role(of filename: String) -> PairingFileRole {
        let ext = (filename as NSString).pathExtension.lowercased()
        if rawExtensions.contains(ext) { return .raw }
        if jpegExtensions.contains(ext) { return .jpeg }
        return .other
    }

    /// Camera-agnostic stem: last path component, extension removed, trimmed, uppercased.
    /// "/DCIM/100OMSYS/p1010001.orf" -> "P1010001".
    static func stem(of filename: String) -> String {
        let name = (filename as NSString).lastPathComponent
        let base = (name as NSString).deletingPathExtension
        return base.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// Best guess of the camera from a RAW extension (used for the "RAW Originals/<Camera>" folder only).
    static func camera(forRAWFilename filename: String) -> CameraModel? {
        switch (filename as NSString).pathExtension.lowercased() {
        case "orf", "ori": return .olympus
        case "dng": return .ricoh
        case "arw": return .sony
        default: return nil
        }
    }

    /// Lower is preferred when several RAWs share one photo: ORF before ORI (OM System writes both in
    /// some modes; Photos keeps only one RAW per item).
    static func rawPriority(_ filename: String) -> Int {
        (filename as NSString).pathExtension.lowercased() == "ori" ? 1 : 0
    }

    /// Lower is preferred when a RAW has several siblings: JPEG before HEIF.
    static func siblingPriority(_ filename: String) -> Int {
        switch (filename as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return 0
        default: return 1
        }
    }

    /// A UTC Gregorian calendar, matching how `CaptureTime.date` is stored.
    static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// Approximate times (file dates, camera listings) are read in the phone's time zone and may lag
    /// the shot by a few seconds while the camera writes a burst; they match within this tolerance,
    /// also when off by whole hours (another time zone). Never by day only (finding 6).
    static let approximateTolerance: TimeInterval = 120

    /// Do two capture times describe the same shot?
    /// - both precise: within `tolerance` seconds;
    /// - either approximate: within `approximateTolerance`, or that far from a whole-hour offset;
    /// - either unknown: no. A missing time never matches (finding 6).
    static func timesMatch(_ lhs: CaptureTime?, _ rhs: CaptureTime?, tolerance: TimeInterval = defaultTolerance) -> Bool {
        guard let lhs, let rhs else { return false }
        if lhs.isApproximate || rhs.isApproximate {
            return ContentIdentity.timesAgree(Int64(lhs.date.timeIntervalSince1970.rounded()),
                                              Int64(rhs.date.timeIntervalSince1970.rounded()),
                                              tolerance: Int64(max(tolerance, approximateTolerance)))
        }
        return abs(lhs.date.timeIntervalSince(rhs.date)) <= tolerance
    }

    /// Whether a RAW and a tracked photo were taken by the same camera body, as far as known.
    enum CameraMatch: Equatable { case same, different, unknown }

    static func cameraMatch(raw: RawCandidate, link: PhotoLink) -> CameraMatch {
        if let lhs = raw.identifiedCamera, let rhs = link.camera, lhs != rhs { return .different }
        if let lhs = normalizedSerial(raw.serial), let rhs = normalizedSerial(link.cameraSerial), lhs != rhs { return .different }
        if raw.identifiedCamera != nil && link.camera != nil { return .same }
        return .unknown
    }

    static func normalizedSerial(_ text: String?) -> String? {
        let value = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))).uppercased()
        return value.isEmpty ? nil : value
    }

    /// How a RAW relates to a tracked photo of the same file stem.
    enum LinkMatch: Equatable {
        /// Same camera, capture times known and matching.
        case same
        /// Another camera, or another time: another shot.
        case different
        /// Could be the same shot but it cannot be confirmed (a time or the camera is unknown).
        case uncertain(String)
    }

    static func linkMatch(raw: RawCandidate, link: PhotoLink, tolerance: TimeInterval = defaultTolerance) -> LinkMatch {
        let camera = cameraMatch(raw: raw, link: link)
        if camera == .different { return .different }
        guard raw.captureTime != nil, link.captureTime != nil else {
            return .uncertain("\(link.originalFilename) has the same name, but a capture time is unknown, so it can't be confirmed as the same shot; left alone")
        }
        guard timesMatch(raw.captureTime, link.captureTime, tolerance: tolerance) else { return .different }
        guard camera == .same else {
            return .uncertain("\(link.originalFilename) has the same name and time, but the camera can't be confirmed; left alone")
        }
        return .same
    }
}

// MARK: - Capture time reading

enum CaptureTimeReader {
    private static let exifFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    /// Parses an EXIF "yyyy:MM:dd HH:mm:ss" string as a naive camera-clock time (stored as UTC).
    static func parseEXIF(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        guard trimmed.count >= 19 else { return nil }
        return exifFormatter.date(from: String(trimmed.prefix(19)))
    }

    /// Turns a real instant that represents local wall-clock time (file dates, camera listings parsed in
    /// the current time zone) into the naive camera-clock representation used by `CaptureTime`.
    static func cameraClock(fromLocal date: Date, timeZone: TimeZone = .current) -> Date {
        date.addingTimeInterval(TimeInterval(timeZone.secondsFromGMT(for: date)))
    }

    /// EXIF DateTimeOriginal (or TIFF DateTime) read with ImageIO. Works for JPEG, HEIF and the RAW
    /// formats ImageIO knows. Only metadata is read, never the image.
    static func exifDate(of url: URL) -> Date? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any] else {
            return nil
        }
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String, let date = parseEXIF(text) {
                return date
            }
            if let text = exif[kCGImagePropertyExifDateTimeDigitized] as? String, let date = parseEXIF(text) {
                return date
            }
        }
        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           let text = tiff[kCGImagePropertyTIFFDateTime] as? String, let date = parseEXIF(text) {
            return date
        }
        return nil
    }

    /// EXIF date if available (precise), otherwise the file's modification date (approximate).
    static func read(_ url: URL) -> CaptureTime? {
        if let date = exifDate(of: url) {
            return CaptureTime(date: date, isApproximate: false)
        }
        if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
           let modified = values.contentModificationDate {
            return CaptureTime(date: cameraClock(fromLocal: modified), isApproximate: true)
        }
        return nil
    }
}

// MARK: - RAW candidates

/// Where a file for RAW catch-up comes from.
enum RawSourceRef: Hashable, Sendable {
    /// A file on a card / in a folder picked with the system folder picker.
    case file(URL)
    /// A file on a camera reached over Wi-Fi.
    case camera(CameraModel, RemotePhoto)

    var filename: String {
        switch self {
        case .file(let url): return url.lastPathComponent
        case .camera(_, let photo): return photo.filename
        }
    }
}

/// One RAW file found by a scan, plus its sibling JPEG/HEIF from the same folder if there is one.
struct RawCandidate: Identifiable, Hashable, Sendable {
    let id: String
    let source: RawSourceRef
    let sibling: RawSourceRef?
    let filename: String
    let stem: String
    let captureTime: CaptureTime?
    /// Best guess of the camera (also from the file extension), for the "RAW Originals" folder.
    let camera: CameraModel?
    /// The camera that took it, when proven (EXIF of the RAW or its sibling, or the camera it was
    /// listed on). Pairing with a tracked photo requires it (finding 6).
    let identifiedCamera: CameraModel?
    /// EXIF body serial number, when the file has one.
    let serial: String?
    let size: Int64?

    /// `camera` is taken as proven (tests and callers that know the camera).
    init(id: String, source: RawSourceRef, sibling: RawSourceRef?, captureTime: CaptureTime?,
         camera: CameraModel?, size: Int64?) {
        self.init(id: id, source: source, sibling: sibling, captureTime: captureTime, camera: camera,
                  identifiedCamera: camera, serial: nil, size: size)
    }

    init(id: String, source: RawSourceRef, sibling: RawSourceRef?, captureTime: CaptureTime?,
         camera: CameraModel?, identifiedCamera: CameraModel?, serial: String?, size: Int64?) {
        self.id = id
        self.source = source
        self.sibling = sibling
        self.filename = source.filename
        self.stem = RawPairing.stem(of: source.filename)
        self.captureTime = captureTime
        self.camera = camera
        self.identifiedCamera = identifiedCamera
        self.serial = serial
        self.size = size
    }
}

/// The camera body a file says it came from (EXIF make/model and serial number).
struct CameraBody: Equatable, Sendable {
    var camera: CameraModel?
    var serial: String?

    static let unknown = CameraBody(camera: nil, serial: nil)

    /// Pure, for tests: from an ImageIO property dictionary.
    static func parse(_ properties: [String: Any]) -> CameraBody {
        let tiff = properties["{TIFF}"] as? [String: Any] ?? [:]
        let exif = properties["{Exif}"] as? [String: Any] ?? [:]
        let aux = properties["{ExifAux}"] as? [String: Any] ?? [:]
        let camera = CameraModel.fromEXIF(make: tiff["Make"] as? String, model: tiff["Model"] as? String)
        let serial = RawPairing.normalizedSerial((exif["BodySerialNumber"] as? String) ?? (aux["SerialNumber"] as? String))
        return CameraBody(camera: camera, serial: serial)
    }

    /// Reads only metadata, never the image.
    static func read(_ url: URL) -> CameraBody {
        guard let properties = ImportMetadataReader.properties(of: url) else { return .unknown }
        return parse(properties)
    }
}

struct RawScanResult: Sendable {
    var raws: [RawCandidate] = []
    var jpegCount = 0
    var scannedFiles = 0
}

/// Recursively scans a folder or memory card (e.g. DCIM/...) for RAW files and their sibling JPEGs.
/// Only file names, sizes and metadata are read; nothing is loaded into memory.
enum RawFolderScanner {
    static func scan(root: URL,
                     readTime: (URL) -> CaptureTime? = CaptureTimeReader.read,
                     readBody: (URL) -> CameraBody = CameraBody.read,
                     isCancelled: () -> Bool = { false },
                     progress: (Int) -> Void = { _ in }) throws -> RawScanResult {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = fileManager.enumerator(at: root,
                                                      includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw CocoaError(.fileReadNoPermission)
        }
        var rawFiles: [(url: URL, size: Int64?)] = []
        // "<folder path>|<STEM>" -> sibling JPEG/HEIF URLs
        var siblings: [String: [URL]] = [:]
        var result = RawScanResult()

        func key(_ url: URL) -> String {
            url.deletingLastPathComponent().standardizedFileURL.path + "|" + RawPairing.stem(of: url.lastPathComponent)
        }

        for case let url as URL in enumerator {
            if isCancelled() { throw CancellationError() }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            result.scannedFiles += 1
            if result.scannedFiles % 200 == 0 { progress(result.scannedFiles) }
            switch RawPairing.role(of: url.lastPathComponent) {
            case .raw:
                rawFiles.append((url: url, size: values.fileSize.map { Int64($0) }))
            case .jpeg:
                result.jpegCount += 1
                siblings[key(url), default: []].append(url)
            case .other:
                break
            }
        }
        progress(result.scannedFiles)

        rawFiles.sort { $0.url.path < $1.url.path }
        for (index, file) in rawFiles.enumerated() {
            if index % 50 == 0 && isCancelled() { throw CancellationError() }
            let sibling = siblings[key(file.url)]?
                .sorted { lhs, rhs in
                    let l = RawPairing.siblingPriority(lhs.lastPathComponent)
                    let r = RawPairing.siblingPriority(rhs.lastPathComponent)
                    return l != r ? l < r : lhs.lastPathComponent < rhs.lastPathComponent
                }
                .first
            // The RAW's own EXIF first; a RAW format ImageIO cannot read yet falls back to its
            // sibling JPEG from the same shot (same folder and name).
            var time = readTime(file.url)
            var body = readBody(file.url)
            if let sibling, time == nil || time?.isApproximate == true, let siblingTime = readTime(sibling), !siblingTime.isApproximate {
                time = siblingTime
            }
            if let sibling, body.camera == nil {
                let siblingBody = readBody(sibling)
                body.camera = siblingBody.camera
                if body.serial == nil { body.serial = siblingBody.serial }
            }
            result.raws.append(RawCandidate(id: file.url.standardizedFileURL.path,
                                            source: .file(file.url),
                                            sibling: sibling.map { RawSourceRef.file($0) },
                                            captureTime: time,
                                            camera: body.camera ?? RawPairing.camera(forRAWFilename: file.url.lastPathComponent),
                                            identifiedCamera: body.camera,
                                            serial: body.serial,
                                            size: file.size))
        }
        return result
    }

    /// Candidates from a camera's file listing (wireless route). Camera listings carry local wall-clock
    /// dates of limited precision, so their times are marked approximate (same-day matching).
    static func candidates(fromCameraListing photos: [RemotePhoto], camera: CameraModel) -> [RawCandidate] {
        func key(_ photo: RemotePhoto) -> String {
            (photo.storage ?? "") + "|" + photo.folder + "|" + RawPairing.stem(of: photo.filename)
        }
        var siblings: [String: [RemotePhoto]] = [:]
        for photo in photos where RawPairing.role(of: photo.filename) == .jpeg {
            siblings[key(photo), default: []].append(photo)
        }
        return photos
            .filter { RawPairing.role(of: $0.filename) == .raw }
            .sorted { $0.id < $1.id }
            .map { photo in
                let sibling = siblings[key(photo)]?
                    .sorted { RawPairing.siblingPriority($0.filename) < RawPairing.siblingPriority($1.filename) }
                    .first
                return RawCandidate(id: "\(camera.rawValue):\(photo.id)",
                                    source: .camera(camera, photo),
                                    sibling: sibling.map { RawSourceRef.camera(camera, $0) },
                                    captureTime: photo.date.map {
                                        CaptureTime(date: CaptureTimeReader.cameraClock(fromLocal: $0), isApproximate: true)
                                    },
                                    camera: camera,
                                    size: photo.size)
            }
    }
}

// MARK: - Planning

/// How RAWs that match a tracked field JPEG are handled.
enum RawPairingMode: String, Sendable {
    /// Replace the field JPEG with a new RAW+JPEG item in Photos (needs read-write access).
    case pairInPhotos
    /// Copy matched RAWs into the app's "RAW Originals" folder; Photos is not changed.
    case storeInApp
}

/// What PhotoKit says about a tracked asset (looked up just before planning, with Limited access).
/// A link absent from the status map counts as `.notFound`.
enum TrackedAssetStatus: Equatable, Sendable {
    case available
    /// The user edited it in Photos (`hasAdjustments`): never replace it.
    case edited
    /// The app cannot fetch it. That proves nothing: the user may have deleted it, or it is outside a
    /// Limited selection, or access changed (finding 7). The RAW is kept in the app, never dropped.
    case notFound
    /// Photos itself reported the deletion (its change history). Only this counts as "the user
    /// deleted it".
    case deleted
}

struct RawPairingOptions: Sendable, Equatable {
    var mode: RawPairingMode
    /// "Also import RAWs that have no field JPEG".
    var importUnmatched: Bool = true
    var tolerance: TimeInterval = RawPairing.defaultTolerance
    /// iOS 27+: "Don't replace a photo if its caption, keywords or rating can't be carried over".
    var requireMetadata: Bool = true
    /// iOS 27+: "Use RAW as the original" for new RAW+JPEG items.
    var useRAWAsOriginal: Bool = false
}

enum RawPlanAction: Equatable, Sendable {
    /// Create a RAW+JPEG item, copy favorite/hidden/location/date, then delete the field JPEG.
    case swap(PhotoLink)
    /// The field JPEG was edited: keep it, store the RAW in the app.
    case skipEdited(PhotoLink)
    /// No field JPEG was ever tracked: add the RAW (with its sibling JPEG if any) as a new item.
    case importNew
    /// Already handled by an earlier run.
    case alreadyPaired(PhotoLink)
    /// Several tracked photos (or RAW files) fit; nothing is done.
    case unmatchedAmbiguous(String)
    /// Copy the RAW into the app's "RAW Originals" folder.
    case storeInApp(PhotoLink?, String)
    /// No field JPEG and "Also import RAWs that have no field JPEG" is off.
    case notImported
    /// The user deleted the field JPEG from Photos: the shot is unwanted, its RAW is not imported or
    /// stored. Overrides "Also import RAWs that have no field JPEG".
    case skipDeletedByUser(PhotoLink)

    var kind: RawPlanKind {
        switch self {
        case .swap: return .swap
        case .skipEdited: return .skipEdited
        case .importNew: return .importNew
        case .alreadyPaired: return .alreadyPaired
        case .unmatchedAmbiguous: return .ambiguous
        case .storeInApp: return .storeInApp
        case .notImported: return .notImported
        case .skipDeletedByUser: return .deletedByUser
        }
    }

    var link: PhotoLink? {
        switch self {
        case .swap(let link), .skipEdited(let link), .alreadyPaired(let link), .skipDeletedByUser(let link): return link
        case .storeInApp(let link, _): return link
        case .importNew, .notImported, .unmatchedAmbiguous: return nil
        }
    }
}

enum RawPlanKind: String, CaseIterable, Identifiable, Sendable {
    case swap, skipEdited, deletedByUser, importNew, alreadyPaired, ambiguous, storeInApp, notImported

    var id: String { rawValue }

    var title: String {
        switch self {
        case .swap: return "To pair in Photos"
        case .skipEdited: return "Skipped: field JPEG was edited"
        case .deletedByUser: return "Skipped: you deleted the JPEG"
        case .importNew: return "New (no field JPEG)"
        case .alreadyPaired: return "Already paired or stored"
        case .ambiguous: return "Ambiguous (left alone)"
        case .storeInApp: return "To store in the app"
        case .notImported: return "Not imported (no field JPEG)"
        }
    }
}

struct RawPlanEntry: Identifiable, Equatable, Sendable {
    let raw: RawCandidate
    let action: RawPlanAction
    var id: String { raw.id }

    var detail: String {
        switch action {
        case .swap(let link): return "Replaces \(link.originalFilename) in Photos"
        case .skipEdited(let link): return "\(link.originalFilename) was edited in Photos; the RAW goes to RAW Originals"
        case .importNew:
            return raw.sibling.map { "Added with \($0.filename) as a new RAW+JPEG item" } ?? "Added on its own as a new item"
        case .alreadyPaired(let link):
            switch link.state {
            case .keptForMetadata: return "Kept: caption, keywords or rating could not be carried over; RAW in RAW Originals"
            case .rawStoredSeparately, .skippedEdited: return "Already stored in RAW Originals"
            default: return "Already paired in Photos"
            }
        case .unmatchedAmbiguous(let reason): return reason
        case .storeInApp(_, let reason): return reason
        case .notImported: return "No field JPEG; importing unmatched RAWs is off"
        case .skipDeletedByUser(let link): return "You deleted \(link.originalFilename) from Photos, so this RAW is left out"
        }
    }
}

struct RawPairingPlan: Equatable, Sendable {
    var entries: [RawPlanEntry]
    var options: RawPairingOptions

    func entries(of kind: RawPlanKind) -> [RawPlanEntry] {
        entries.filter { $0.action.kind == kind }
    }

    func count(of kind: RawPlanKind) -> Int {
        entries.reduce(0) { $0 + ($1.action.kind == kind ? 1 : 0) }
    }

    /// Entries that change something (Photos or the app's files).
    var actionableCount: Int {
        entries.filter {
            switch $0.action.kind {
            case .swap, .skipEdited, .importNew, .storeInApp: return true
            case .alreadyPaired, .ambiguous, .notImported, .deletedByUser: return false
            }
        }.count
    }
}

enum RawPairingPlanner {
    /// Builds one plan entry per RAW. Pure: the caller supplies the tracked links and what PhotoKit says
    /// about each tracked asset (keyed by local identifier; absent means `.notFound`).
    static func plan(raws: [RawCandidate],
                     links: [PhotoLink],
                     status: [String: TrackedAssetStatus],
                     options: RawPairingOptions) -> RawPairingPlan {
        // Records whose photo is gone are not matched again (the RAW was imported as a new item then).
        let linksByStem = Dictionary(grouping: links.filter { $0.state != .missing }, by: \.stem)
        var actions = [RawPlanAction?](repeating: nil, count: raws.count)
        // link.id -> indices of RAWs matching it
        var claims: [String: [Int]] = [:]
        var linkByID: [String: PhotoLink] = [:]
        var unmatched: [Int] = []

        for (index, raw) in raws.enumerated() {
            // A tracked photo is the same shot only with the same camera and a known, matching
            // capture time (finding 6). Same name with a missing time or an unconfirmed camera is
            // left alone: never replaced, never added a second time.
            var candidates: [PhotoLink] = []
            var uncertain: String?
            for link in linksByStem[raw.stem] ?? [] {
                switch RawPairing.linkMatch(raw: raw, link: link, tolerance: options.tolerance) {
                case .same: candidates.append(link)
                case .different: break
                case .uncertain(let reason): uncertain = uncertain ?? reason
                }
            }
            if candidates.isEmpty, let uncertain {
                actions[index] = .unmatchedAmbiguous(uncertain)
                continue
            }
            switch candidates.count {
            case 0:
                unmatched.append(index)
            case 1:
                let link = candidates[0]
                linkByID[link.id] = link
                claims[link.id, default: []].append(index)
            default:
                actions[index] = .unmatchedAmbiguous("\(candidates.count) photos added by the app are called \(raw.stem) and were taken at about the same time")
            }
        }

        // Several RAWs for one tracked photo: the preferred one gets the action.
        for (linkID, indices) in claims {
            guard let link = linkByID[linkID] else { continue }
            let ordered = indices.sorted { preferred(raws[$0], over: raws[$1]) }
            for (position, index) in ordered.enumerated() {
                if position == 0 {
                    actions[index] = action(for: link, options: options, status: status)
                } else if RawPairing.rawPriority(raws[index].filename) > 0 {
                    actions[index] = .storeInApp(link, "Photos keeps one RAW per item; this \((raws[index].filename as NSString).pathExtension.uppercased()) goes to RAW Originals")
                } else {
                    actions[index] = .unmatchedAmbiguous("Another RAW file (\(raws[ordered[0]].filename)) already matches \(link.originalFilename)")
                }
            }
        }

        // RAWs without a field JPEG: group same-shot duplicates so each shot is imported once.
        var groups: [[Int]] = []
        for index in unmatched {
            if let groupIndex = groups.firstIndex(where: { group in
                let first = raws[group[0]]
                let other = raws[index]
                guard first.stem == other.stem else { return false }
                if first.captureTime == nil && other.captureTime == nil {
                    // Copies of one file (same size, same camera when known) in two folders.
                    return first.size != nil && first.size == other.size && first.identifiedCamera == other.identifiedCamera
                }
                return RawPairing.timesMatch(first.captureTime, other.captureTime, tolerance: options.tolerance)
                    && first.identifiedCamera == other.identifiedCamera
            }) {
                groups[groupIndex].append(index)
            } else {
                groups.append([index])
            }
        }
        for group in groups {
            let ordered = group.sorted { preferred(raws[$0], over: raws[$1]) }
            for (position, index) in ordered.enumerated() {
                if position == 0 {
                    actions[index] = options.importUnmatched ? .importNew : .notImported
                } else if RawPairing.rawPriority(raws[index].filename) > 0 {
                    actions[index] = options.importUnmatched
                        ? .storeInApp(nil, "Photos keeps one RAW per item; this \((raws[index].filename as NSString).pathExtension.uppercased()) goes to RAW Originals")
                        : .notImported
                } else {
                    actions[index] = .unmatchedAmbiguous("Same shot as \(raws[ordered[0]].filename); only one is used")
                }
            }
        }

        let entries = raws.enumerated().map { index, raw in
            RawPlanEntry(raw: raw, action: actions[index] ?? .unmatchedAmbiguous("Not matched"))
        }
        return RawPairingPlan(entries: entries, options: options)
    }

    private static func preferred(_ lhs: RawCandidate, over rhs: RawCandidate) -> Bool {
        let l = RawPairing.rawPriority(lhs.filename)
        let r = RawPairing.rawPriority(rhs.filename)
        if l != r { return l < r }
        // A RAW that has a sibling JPEG is more useful.
        if (lhs.sibling != nil) != (rhs.sibling != nil) { return lhs.sibling != nil }
        return lhs.id < rhs.id
    }

    private static func action(for link: PhotoLink,
                               options: RawPairingOptions,
                               status: [String: TrackedAssetStatus]) -> RawPlanAction {
        if link.state == .paired {
            return .alreadyPaired(link)
        }
        if link.state == .deletedByUser {
            return .skipDeletedByUser(link)
        }
        switch options.mode {
        case .storeInApp:
            if link.state == .rawStoredSeparately || link.state == .skippedEdited || link.state == .keptForMetadata {
                return .alreadyPaired(link)
            }
            return .storeInApp(link, "RAW pairing is off, so Photos is not changed; the RAW goes to RAW Originals")
        case .pairInPhotos:
            switch status[link.localIdentifier] ?? .notFound {
            case .available where link.state == .keptForMetadata && options.requireMetadata:
                // Tried before; its caption, keywords or rating could not be carried over.
                return .alreadyPaired(link)
            case .available:
                return .swap(link)
            case .edited:
                return .skipEdited(link)
            case .deleted:
                // Photos reported the deletion: the shot is unwanted.
                return .skipDeletedByUser(link)
            case .notFound:
                // Invisible is not deleted (Limited selection edited, access changed, added
                // add-only): never decided for good. The RAW is kept safe in the app.
                if link.state == .rawStoredSeparately {
                    return .alreadyPaired(link)
                }
                return .storeInApp(link, "The app can\u{2019}t see \(link.originalFilename) in Photos (deleted, or not shared with the app); the RAW is kept in RAW Originals, not added to Photos")
            }
        }
    }
}
