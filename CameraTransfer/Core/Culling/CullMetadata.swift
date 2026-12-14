import Foundation
import ImageIO

/// Capture metadata needed before analysis (burst grouping and identity).
struct CullCaptureMetadata: Codable, Hashable, Sendable {
    /// 2: adds `shot` and `makerNoteKeys`; 3: adds `cameraMake`; 4: adds `shot.drive` (drive mode from the
    /// Olympus / OM System maker note). Cached entries of other versions are read again.
    static let currentVersion = 4

    var version: Int? = CullCaptureMetadata.currentVersion
    var date: Date?
    var hasSubsecond: Bool = false
    var cameraModel: String?
    /// EXIF / TIFF Make ("OM Digital Solutions", "SONY").
    var cameraMake: String?
    var shot: CullShotInfo?
    /// Keys ImageIO exposes in the Olympus / OM System maker-note dictionary (for the log only; Apple
    /// documents no individual keys there, so none is used for decisions).
    var makerNoteKeys: [String]?

    var isCurrent: Bool { version == CullCaptureMetadata.currentVersion }
}

/// Documented EXIF / image properties used for focus-stack detection.
struct CullShotInfo: Codable, Hashable, Sendable {
    var exposureTime: Double?
    var fNumber: Double?
    var iso: Int?
    var focalLength: Double?
    /// EXIF SubjectDistance (metres), when the camera writes it.
    var subjectDistance: Double?
    var pixelWidth: Int?
    var pixelHeight: Int?
    /// Drive mode the camera recorded (Olympus / OM System: sequential, Pro Capture, focus bracketing...).
    var drive: CullDriveInfo?

    /// Same exposure settings (only the values both frames have are compared; nil when none can be).
    func sameExposure(as other: CullShotInfo) -> Bool? {
        var compared = false
        func close(_ a: Double?, _ b: Double?, _ tolerance: Double) -> Bool {
            guard let a, let b else { return true }
            compared = true
            return abs(a - b) <= tolerance * max(abs(a), abs(b), 1e-9)
        }
        var same = close(exposureTime, other.exposureTime, 0.01)
        same = close(fNumber, other.fNumber, 0.01) && same
        same = close(focalLength, other.focalLength, 0.01) && same
        if let a = iso, let b = other.iso {
            compared = true
            same = same && a == b
        }
        return compared ? same : nil
    }
}

/// Reads EXIF capture time with sub-second precision and the camera model. Metadata only, no pixels.
enum CullMetadataReader {
    static func read(_ url: URL) -> CullCaptureMetadata {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any] else {
            return CullCaptureMetadata()
        }
        var result = metadata(from: properties)
        if OlympusMakerNote.isLikelyMake(result.cameraMake) {
            result.shot?.drive = OlympusMakerNote.driveInfo(url: url)
        }
        return result
    }

    /// Exposure, size and drive mode from the first bytes of a file (Photos resources are read this way,
    /// without loading the whole original). nil when the bytes hold no readable metadata.
    static func shot(fromHead head: Data) -> CullShotInfo? {
        var shot: CullShotInfo?
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let source = CGImageSourceCreateIncremental(options)
        CGImageSourceUpdateData(source, head as CFData, false)
        if CGImageSourceGetCount(source) > 0,
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any] {
            shot = metadata(from: properties).shot
        }
        if let drive = OlympusMakerNote.driveInfo(head: head) {
            if shot == nil { shot = CullShotInfo() }
            shot?.drive = drive
        }
        return shot
    }

    static func metadata(from properties: [CFString: Any]) -> CullCaptureMetadata {
        var result = CullCaptureMetadata()
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        var shot = CullShotInfo()
        shot.exposureTime = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
        shot.fNumber = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
        shot.focalLength = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
        shot.iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue
        shot.subjectDistance = (exif[kCGImagePropertyExifSubjectDistance] as? NSNumber)?.doubleValue
        shot.pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        shot.pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        result.shot = shot
        if let maker = properties[kCGImagePropertyMakerOlympusDictionary] as? [AnyHashable: Any], !maker.isEmpty {
            result.makerNoteKeys = maker.keys.map { "\($0)" }.sorted()
        }
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        if let model = tiff[kCGImagePropertyTIFFModel] as? String {
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            result.cameraModel = trimmed.isEmpty ? nil : trimmed
        }
        if let make = tiff[kCGImagePropertyTIFFMake] as? String {
            let trimmed = make.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            result.cameraMake = trimmed.isEmpty ? nil : trimmed
        }
        let candidates: [(String?, String?, String?)] = [
            (exif[kCGImagePropertyExifDateTimeOriginal] as? String,
             exif[kCGImagePropertyExifSubsecTimeOriginal] as? String,
             exif[kCGImagePropertyExifOffsetTimeOriginal] as? String),
            (exif[kCGImagePropertyExifDateTimeDigitized] as? String,
             exif[kCGImagePropertyExifSubsecTimeDigitized] as? String,
             exif[kCGImagePropertyExifOffsetTimeDigitized] as? String),
            (tiff[kCGImagePropertyTIFFDateTime] as? String,
             exif[kCGImagePropertyExifSubsecTime] as? String,
             exif[kCGImagePropertyExifOffsetTime] as? String)
        ]
        for (text, subsec, offset) in candidates {
            guard let text, let parsed = captureDate(dateTime: text, subsec: subsec, offset: offset) else { continue }
            result.date = parsed.date
            result.hasSubsecond = parsed.hasSubsecond
            break
        }
        return result
    }

    /// EXIF "yyyy:MM:dd HH:mm:ss" + SubSecTime ("123" = .123 s) + OffsetTime ("+02:00").
    /// Without an offset the camera clock is kept as if it were UTC (as `CaptureTimeReader` does);
    /// with one, the real UTC instant is used.
    static func captureDate(dateTime: String, subsec: String?, offset: String?) -> (date: Date, hasSubsecond: Bool)? {
        guard var date = CaptureTimeReader.parseEXIF(dateTime) else { return nil }
        var hasSubsecond = false
        if let subsec {
            let digits = subsec.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            if !digits.isEmpty, digits.allSatisfy(\.isNumber), let fraction = Double("0." + digits) {
                date = date.addingTimeInterval(fraction)
                hasSubsecond = true
            }
        }
        if let offset, let seconds = offsetSeconds(offset) {
            date = date.addingTimeInterval(-seconds)
        }
        return (date, hasSubsecond)
    }

    /// "+02:00" / "-05:30" -> seconds east of UTC.
    static func offsetSeconds(_ text: String) -> TimeInterval? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        guard trimmed.count == 6, let sign = trimmed.first, sign == "+" || sign == "-" else { return nil }
        let parts = trimmed.dropFirst().split(separator: ":")
        guard parts.count == 2, let hours = Int(parts[0]), let minutes = Int(parts[1]), hours <= 14, minutes < 60 else { return nil }
        let value = TimeInterval(hours * 3600 + minutes * 60)
        return sign == "-" ? -value : value
    }

    /// Frame counter: the last run of digits in the file name, last 4 digits ("P1010042.JPG" -> 42,
    /// "DSC09999.ARW" -> 9999, "DJI_20250101123456_0007_D.JPG" -> 7). nil without digits.
    static func frameNumber(fromFilename filename: String) -> Int? {
        let stem = ((filename as NSString).lastPathComponent as NSString).deletingPathExtension
        var digits: [Character] = []
        var inRun = false
        for character in stem.reversed() {
            if character.isASCII && character.isNumber {
                digits.append(character)
                inRun = true
            } else if inRun {
                break
            }
        }
        guard !digits.isEmpty else { return nil }
        let run = String(digits.reversed())
        return Int(String(run.suffix(4)))
    }
}

/// Capture metadata per file (path + size + modification time), so re-opening a card does not read
/// every file's EXIF again. Application Support/Culling/metadata.json.
final class CullMetadataCache: @unchecked Sendable {
    static let shared = CullMetadataCache()

    let fileURL: URL
    private let lock = NSLock()
    private var entries: [String: CullCaptureMetadata]?
    private var dirty = false

    init(directory: URL? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("metadata.json")
    }

    static func key(path: String, size: Int64, modified: Date) -> String {
        "\(path)|\(size)|\(Int64(modified.timeIntervalSince1970.rounded(.down)))"
    }

    func metadata(forKey key: String) -> CullCaptureMetadata? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()[key]
    }

    func store(_ metadata: CullCaptureMetadata, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = loadLocked()
        all[key] = metadata
        entries = all
        dirty = true
    }

    func flush() {
        lock.lock()
        defer { lock.unlock() }
        guard dirty, let entries else { return }
        dirty = false
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: fileURL, options: .atomic)
        } catch {
            // A cache: losing it only means reading EXIF again.
        }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries = [:]
        dirty = false
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadLocked() -> [String: CullCaptureMetadata] {
        if let entries { return entries }
        var loaded: [String: CullCaptureMetadata] = [:]
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: CullCaptureMetadata].self, from: data) {
            loaded = decoded
        }
        entries = loaded
        return loaded
    }
}

/// Where culling keeps its files (Application Support/Culling).
enum CullStorage {
    static var directory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Culling", isDirectory: true)
    }
}
