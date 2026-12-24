import Foundation

// Reads the camera's own subject detection from OM SYSTEM / Olympus files: MakerNote › CameraSettings ›
// tag 0x030B ("SubjectDetectInfo"), 11 or more int16u values:
//   [0, 1]  frame the boxes are given in (640 × 480 on every file seen so far)
//   [2...5] subject area  x y w h
//   [6...9] detail area   x y w h (the eye, when the camera found one)
//   [10]    status
// ImageIO does not expose this tag, so the file bytes are parsed here. Pure Foundation, no network.
// Only the bytes needed are read from a file (the JPEG Exif segment, or the TIFF directories and the
// MakerNote of a RAW), every offset is bounds-checked, and a malformed file gives nil, never a crash.
// See docs/CAMERA-SUBJECT-BOX.md for what the values mean and how they were checked.

/// Random access to a file's bytes, with every read bounds-checked.
protocol CameraSubjectBytes {
    /// `count` bytes at `offset`, or nil when any of them is outside the source (or past the read budget).
    func bytes(at offset: Int, count: Int) -> Data?
}

/// Bytes already in memory.
struct CameraSubjectMemoryBytes: CameraSubjectBytes {
    let data: Data

    func bytes(at offset: Int, count: Int) -> Data? {
        guard offset >= 0, count >= 0, offset <= data.count, count <= data.count - offset else { return nil }
        let start = data.startIndex + offset
        return data.subdata(in: start..<(start + count))
    }
}

/// Bytes read from a file on demand. Reads are cached in one growing window from the start of the file
/// (the directories and the MakerNote are near the start in every file seen) plus single reads beyond it,
/// and the total read is capped so a hostile offset can never make it read the whole file.
final class CameraSubjectFileBytes: CameraSubjectBytes {
    private let handle: FileHandle
    private let size: Int
    private var head = Data()
    private var budget: Int

    /// Never more than this many bytes are read from one file in total.
    static let readBudget = 2 * 1024 * 1024
    /// The first read: enough for a JPEG's Exif segment (64 KB at most) and the directories of a RAW.
    static let firstWindow = 128 * 1024
    /// Reads ending before this are served from the window at the start of the file; later ones are read alone.
    static let maxWindow = 512 * 1024

    init?(url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        guard let end = try? handle.seekToEnd(), end > 0, end <= UInt64(Int.max) else {
            try? handle.close()
            return nil
        }
        self.handle = handle
        self.size = Int(end)
        self.budget = Self.readBudget
    }

    deinit { try? handle.close() }

    func bytes(at offset: Int, count: Int) -> Data? {
        guard offset >= 0, count >= 0, offset <= size, count <= size - offset else { return nil }
        let end = offset + count
        if end <= head.count {
            return head.subdata(in: offset..<end)
        }
        // Near the start: grow the window (to at least `firstWindow`), so small reads are not one read each.
        if end <= Self.maxWindow {
            let target = min(size, max(end, Self.firstWindow, head.count * 2))
            guard let more = read(at: head.count, count: target - head.count) else { return nil }
            head.append(more)
            return head.subdata(in: offset..<end)
        }
        return read(at: offset, count: count)
    }

    private func read(at offset: Int, count: Int) -> Data? {
        guard count <= budget else { return nil }
        budget -= count
        do {
            try handle.seek(toOffset: UInt64(offset))
            guard let data = try handle.read(upToCount: count), data.count == count else { return nil }
            return data
        } catch {
            return nil
        }
    }
}

/// A view of a byte source as a TIFF structure: offsets are relative to `base`, and nothing at or past
/// `limit` (absolute) is read.
struct CameraSubjectTIFF {
    let source: CameraSubjectBytes
    let base: Int
    let limit: Int
    let littleEndian: Bool

    /// Most entries one directory may have (real ones have well under 300).
    static let maxEntries = 1024

    struct Entry: Equatable {
        var tag: UInt16
        var type: UInt16
        var count: UInt32
        /// Relative to `base`: the entry's own value field when the value fits in 4 bytes, else the offset it holds.
        var valueOffset: Int
    }

    func bytes(_ offset: Int, _ count: Int) -> Data? {
        guard offset >= 0, count >= 0, base <= Int.max - offset else { return nil }
        let absolute = base + offset
        guard absolute <= limit, count <= limit - absolute else { return nil }
        return source.bytes(at: absolute, count: count)
    }

    func u16(_ offset: Int) -> UInt16? {
        bytes(offset, 2).map { Self.u16(Array($0), 0, littleEndian) }
    }

    func u32(_ offset: Int) -> UInt32? {
        bytes(offset, 4).map { Self.u32(Array($0), 0, littleEndian) }
    }

    /// Callers guarantee `b` has the bytes.
    static func u16(_ b: [UInt8], _ i: Int, _ little: Bool) -> UInt16 {
        let b0 = UInt16(b[i]), b1 = UInt16(b[i + 1])
        return little ? (b0 | b1 << 8) : (b0 << 8 | b1)
    }

    static func u32(_ b: [UInt8], _ i: Int, _ little: Bool) -> UInt32 {
        let b0 = UInt32(b[i]), b1 = UInt32(b[i + 1]), b2 = UInt32(b[i + 2]), b3 = UInt32(b[i + 3])
        return little ? (b0 | b1 << 8 | b2 << 16 | b3 << 24) : (b0 << 24 | b1 << 16 | b2 << 8 | b3)
    }

    static func typeSize(_ type: UInt16) -> Int? {
        switch type {
        case 1, 2, 6, 7: return 1
        case 3, 8: return 2
        case 4, 9, 11, 13: return 4
        case 5, 10, 12: return 8
        default: return nil
        }
    }

    /// The entries of the directory at `offset`, keyed by tag (first one wins). Nil when the directory is unreadable.
    func directory(at offset: Int) -> [UInt16: Entry]? {
        guard let n = u16(offset), Int(n) <= Self.maxEntries, let data = bytes(offset + 2, Int(n) * 12) else { return nil }
        let raw = Array(data)
        var entries: [UInt16: Entry] = [:]
        for i in 0..<Int(n) {
            let q = 12 * i
            let tag = Self.u16(raw, q, littleEndian), type = Self.u16(raw, q + 2, littleEndian)
            let count = Self.u32(raw, q + 4, littleEndian)
            guard let size = Self.typeSize(type) else { continue }
            let total = UInt64(size) * UInt64(count)
            let valueOffset = total <= 4 ? offset + 2 + q + 8 : Int(Self.u32(raw, q + 8, littleEndian))
            if entries[tag] == nil { entries[tag] = Entry(tag: tag, type: type, count: count, valueOffset: valueOffset) }
        }
        return entries
    }

    /// Unsigned integer values of a SHORT / LONG / IFD entry (at most `max` of them).
    func integers(_ entry: Entry, max: Int = 64) -> [Int]? {
        let count = Int(min(entry.count, UInt32(max)))
        switch entry.type {
        case 3:
            var out: [Int] = []
            out.reserveCapacity(count)
            for i in 0..<count {
                guard let v = u16(entry.valueOffset + 2 * i) else { return nil }
                out.append(Int(v))
            }
            return out
        case 4, 13:
            var out: [Int] = []
            out.reserveCapacity(count)
            for i in 0..<count {
                guard let v = u32(entry.valueOffset + 4 * i) else { return nil }
                out.append(Int(v))
            }
            return out
        default:
            return nil
        }
    }
}

/// The raw values found in a file, before any interpretation (also used by the local check script).
struct CameraSubjectRaw: Equatable, Sendable {
    /// The SubjectDetectInfo values (11 or more).
    var values: [Int]
    /// EXIF orientation (1...8; 1 when absent or out of range).
    var orientation: Int
    /// Stored pixel size from the Exif directory (JPEG) or IFD0 (RAW), when present.
    var storedWidth: Int?
    var storedHeight: Int?
    /// CameraSettings 0x0309 (AI subject tracking mode), first value, when present.
    var trackingMode: Int?
}

enum CameraSubjectBoxReader {
    enum Tag {
        static let orientation: UInt16 = 0x0112
        static let imageWidth: UInt16 = 0x0100
        static let imageHeight: UInt16 = 0x0101
        static let exifIFD: UInt16 = 0x8769
        static let pixelXDimension: UInt16 = 0xA002
        static let pixelYDimension: UInt16 = 0xA003
        static let makerNote: UInt16 = 0x927C
        static let cameraSettings: UInt16 = 0x2020
        static let trackingMode: UInt16 = 0x0309
        static let subjectDetectInfo: UInt16 = 0x030B
    }

    /// Largest MakerNote accepted (OM SYSTEM ones are about 30 KB).
    static let maxMakerNote = 1024 * 1024
    /// JPEG segments looked at before giving up on finding the Exif one.
    static let maxSegments = 64

    static func read(url: URL) -> CameraSubjectBox? {
        guard let source = CameraSubjectFileBytes(url: url), let raw = raw(source) else { return nil }
        return CameraSubjectBox(raw: raw)
    }

    static func read(data: Data) -> CameraSubjectBox? {
        guard let raw = raw(CameraSubjectMemoryBytes(data: data)) else { return nil }
        return CameraSubjectBox(raw: raw)
    }

    static func raw(url: URL) -> CameraSubjectRaw? {
        guard let source = CameraSubjectFileBytes(url: url) else { return nil }
        return raw(source)
    }

    static func raw(data: Data) -> CameraSubjectRaw? {
        raw(CameraSubjectMemoryBytes(data: data))
    }

    static func raw(_ source: CameraSubjectBytes) -> CameraSubjectRaw? {
        guard let head = source.bytes(at: 0, count: 4) else { return nil }
        let b = Array(head)
        if b[0] == 0xFF, b[1] == 0xD8 {
            guard let (start, end) = jpegExifRange(source) else { return nil }
            return tiff(source, start: start, limit: end)
        }
        if (b[0] == 0x49 && b[1] == 0x49) || (b[0] == 0x4D && b[1] == 0x4D) {
            return tiff(source, start: 0, limit: Int.max)
        }
        return nil
    }

    /// The TIFF data of a JPEG's Exif APP1 segment: absolute start (after "Exif\0\0") and end.
    static func jpegExifRange(_ source: CameraSubjectBytes) -> (Int, Int)? {
        var p = 2
        for _ in 0..<maxSegments {
            guard let marker = source.bytes(at: p, count: 4) else { return nil }
            let m = Array(marker)
            guard m[0] == 0xFF else { return nil }
            let kind = m[1]
            // Fill bytes and markers without a length.
            if kind == 0xFF { p += 1; continue }
            if kind == 0xD8 || kind == 0x01 || (0xD0...0xD7).contains(kind) { p += 2; continue }
            // Start of scan or end of image: no Exif before the picture data.
            if kind == 0xDA || kind == 0xD9 { return nil }
            let length = Int(m[2]) << 8 | Int(m[3])
            guard length >= 2 else { return nil }
            if kind == 0xE1, length >= 8, let id = source.bytes(at: p + 4, count: 6),
               Array(id) == [0x45, 0x78, 0x69, 0x66, 0x00, 0x00] {
                return (p + 10, p + 2 + length)
            }
            p += 2 + length
        }
        return nil
    }

    static func tiff(_ source: CameraSubjectBytes, start: Int, limit: Int) -> CameraSubjectRaw? {
        guard let found = cameraSettings(source, start: start, limit: limit) else { return nil }
        let settings = found.settings, maker = found.maker
        guard let info = settings[Tag.subjectDetectInfo], info.type == 3, info.count >= 11,
              let values = maker.integers(info, max: 32), values.count >= 11 else { return nil }
        let tracking = settings[Tag.trackingMode].flatMap { maker.integers($0, max: 1)?.first }
        return CameraSubjectRaw(values: values, orientation: found.orientation, storedWidth: found.storedWidth,
                                storedHeight: found.storedHeight, trackingMode: tracking)
    }

    /// The MakerNote's CameraSettings directory (tag 0x2020) and the few IFD0 / Exif values read on the way.
    struct CameraSettings {
        /// The MakerNote as a TIFF structure (offsets relative to its first byte).
        let maker: CameraSubjectTIFF
        let settings: [UInt16: CameraSubjectTIFF.Entry]
        let orientation: Int
        let storedWidth: Int?
        let storedHeight: Int?
    }

    /// CameraSettings of a JPEG or TIFF-based RAW, or nil (not OM SYSTEM / Olympus, unreadable, malformed).
    static func cameraSettings(_ source: CameraSubjectBytes) -> CameraSettings? {
        guard let head = source.bytes(at: 0, count: 4) else { return nil }
        let b = Array(head)
        if b[0] == 0xFF, b[1] == 0xD8 {
            guard let (start, end) = jpegExifRange(source) else { return nil }
            return cameraSettings(source, start: start, limit: end)
        }
        if (b[0] == 0x49 && b[1] == 0x49) || (b[0] == 0x4D && b[1] == 0x4D) {
            return cameraSettings(source, start: 0, limit: Int.max)
        }
        return nil
    }

    static func cameraSettings(_ source: CameraSubjectBytes, start: Int, limit: Int) -> CameraSettings? {
        guard let order = source.bytes(at: start, count: 2) else { return nil }
        let little: Bool
        switch Array(order) {
        case [0x49, 0x49]: little = true
        case [0x4D, 0x4D]: little = false
        default: return nil
        }
        let root = CameraSubjectTIFF(source: source, base: start, limit: limit, littleEndian: little)
        // 42 is TIFF; Olympus RAW uses 0x4F52 ("RO") or 0x5352 ("RS") in the same place.
        guard let magic = root.u16(2), [42, 0x4F52, 0x5352].contains(magic),
              let ifd0Offset = root.u32(4), let ifd0 = root.directory(at: Int(ifd0Offset)) else { return nil }
        var orientation = ifd0[Tag.orientation].flatMap { root.integers($0, max: 1)?.first } ?? 1
        if !(1...8).contains(orientation) { orientation = 1 }
        guard let exifEntry = ifd0[Tag.exifIFD], let exifOffset = root.integers(exifEntry, max: 1)?.first,
              let exif = root.directory(at: exifOffset),
              let makerEntry = exif[Tag.makerNote], makerEntry.type == 7 || makerEntry.type == 1,
              makerEntry.count >= 16, Int(makerEntry.count) <= maxMakerNote else { return nil }
        var width = exif[Tag.pixelXDimension].flatMap { root.integers($0, max: 1)?.first }
        var height = exif[Tag.pixelYDimension].flatMap { root.integers($0, max: 1)?.first }
        if width == nil || height == nil {
            width = ifd0[Tag.imageWidth].flatMap { root.integers($0, max: 1)?.first }
            height = ifd0[Tag.imageHeight].flatMap { root.integers($0, max: 1)?.first }
        }
        // The MakerNote's own offsets are relative to its first byte (both header styles below).
        let makerStart = makerEntry.valueOffset
        guard let header = root.bytes(makerStart, 16), start <= Int.max - makerStart else { return nil }
        let h = Array(header)
        let ifdOffset: Int
        let orderBytes: [UInt8]
        if h.starts(with: Array("OM SYSTEM".utf8) + [0, 0, 0]) {
            ifdOffset = 16
            orderBytes = Array(h[12..<14])
        } else if h.starts(with: Array("OLYMPUS".utf8) + [0]) {
            ifdOffset = 12
            orderBytes = Array(h[8..<10])
        } else {
            return nil  // older Olympus ("OLYMP\0") and every other make: offsets are not MakerNote-relative
        }
        let makerLittle: Bool
        switch orderBytes {
        case [0x49, 0x49]: makerLittle = true
        case [0x4D, 0x4D]: makerLittle = false
        default: return nil
        }
        let makerLimit = start + makerStart + Int(makerEntry.count)
        guard makerLimit <= limit else { return nil }
        let maker = CameraSubjectTIFF(source: source, base: start + makerStart, limit: makerLimit, littleEndian: makerLittle)
        guard let main = maker.directory(at: ifdOffset), let settingsEntry = main[Tag.cameraSettings] else { return nil }
        // CameraSettings is a sub-IFD: an IFD / LONG pointer, or (older files) the directory stored as UNDEFINED bytes.
        let settingsOffset: Int
        switch settingsEntry.type {
        case 4, 13:
            guard let o = maker.integers(settingsEntry, max: 1)?.first else { return nil }
            settingsOffset = o
        case 7:
            settingsOffset = settingsEntry.valueOffset
        default:
            return nil
        }
        guard let settings = maker.directory(at: settingsOffset) else { return nil }
        return CameraSettings(maker: maker, settings: settings, orientation: orientation, storedWidth: width, storedHeight: height)
    }
}
