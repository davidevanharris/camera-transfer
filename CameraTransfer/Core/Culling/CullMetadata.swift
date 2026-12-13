import Foundation
import ImageIO

/// Capture metadata needed before analysis (burst grouping and identity).
struct CullCaptureMetadata: Codable, Hashable, Sendable {
    var date: Date?
    var hasSubsecond: Bool = false
    var cameraModel: String?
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
        return metadata(from: properties)
    }

    static func metadata(from properties: [CFString: Any]) -> CullCaptureMetadata {
        var result = CullCaptureMetadata()
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        if let model = tiff[kCGImagePropertyTIFFModel] as? String {
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            result.cameraModel = trimmed.isEmpty ? nil : trimmed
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
