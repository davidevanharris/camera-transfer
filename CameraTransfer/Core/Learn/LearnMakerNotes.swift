import Foundation

// Learn: a few settings read from a photo's maker notes (the maker's own block inside EXIF), for OM System
// and Sony only. Only fields whose layout is documented and stable are read; anything unexpected gives nil,
// never a guess. Works on the first bytes of a JPEG or a TIFF-based RAW (ORF, ARW): metadata only, never
// pixels. Every read is bounds-checked, so a damaged file gives nil instead of a crash.
//
// Layout and values follow the ExifTool tag tables (Olympus CameraSettings 0x2020: FocusMode 0x0301,
// AISubjectTrackingMode 0x0309, DriveMode 0x0600, ImageStabilization 0x0604, StackedImage 0x0804; Sony:
// FocusMode 0x201B, AFAreaModeSetting 0x201C, ImageStabilization 0xB026, ReleaseMode 0xB049).

enum LearnMakerNotes {
    /// Bytes looked at, at most.
    static let maxBytes = 512 * 1024
    /// Entries in one IFD above this mean the bytes are not an IFD.
    static let maxEntries = 512

    /// The maker-note settings in `data` (the start of a file), or nil when there are none to read.
    static func read(_ data: Data, family: LearnCameraFamily) -> LearnMakerSettings? {
        guard family == .omSystem || family == .sony else { return nil }
        let bytes = Bytes(data.prefix(maxBytes))
        guard let tiff = tiffStart(bytes), let reader = TIFF(bytes: bytes, start: tiff),
              let note = makerNote(reader) else { return nil }
        let settings: LearnMakerSettings?
        switch family {
        case .omSystem: settings = olympus(bytes, note: note)
        case .sony: settings = sony(bytes, note: note, tiff: reader)
        default: settings = nil
        }
        guard let settings, !settings.isEmpty else { return nil }
        return settings
    }

    // MARK: Bytes

    /// Bounds-checked reads over a byte buffer.
    struct Bytes {
        let raw: [UInt8]
        init(_ data: Data) { raw = [UInt8](data) }
        init(_ raw: [UInt8]) { self.raw = raw }
        var count: Int { raw.count }

        func u8(_ at: Int) -> UInt8? { at >= 0 && at < raw.count ? raw[at] : nil }

        func u16(_ at: Int, little: Bool) -> UInt16? {
            guard at >= 0, at + 2 <= raw.count else { return nil }
            let a = UInt16(raw[at]), b = UInt16(raw[at + 1])
            return little ? a | b << 8 : a << 8 | b
        }

        func u32(_ at: Int, little: Bool) -> UInt32? {
            guard let lo = u16(at, little: little), let hi = u16(at + 2, little: little) else { return nil }
            return little ? UInt32(lo) | UInt32(hi) << 16 : UInt32(lo) << 16 | UInt32(hi)
        }

        func starts(with prefix: [UInt8], at: Int) -> Bool {
            guard at >= 0, at + prefix.count <= raw.count else { return false }
            return Array(raw[at..<at + prefix.count]) == prefix
        }
    }

    /// Where the TIFF header starts: in a JPEG, inside the APP1 "Exif" segment; in a TIFF-based file, at 0.
    static func tiffStart(_ bytes: Bytes) -> Int? {
        if bytes.u8(0) == 0xFF, bytes.u8(1) == 0xD8 {
            var at = 2
            // Segments up to the image data; each has a two-byte big-endian length.
            for _ in 0..<64 {
                guard bytes.u8(at) == 0xFF, let marker = bytes.u8(at + 1) else { return nil }
                if marker == 0xDA || marker == 0xD9 { return nil }
                guard let length = bytes.u16(at + 2, little: false), length >= 2 else { return nil }
                if marker == 0xE1, bytes.starts(with: Array("Exif".utf8) + [0, 0], at: at + 4) {
                    let start = at + 10
                    return start < bytes.count ? start : nil
                }
                at += 2 + Int(length)
            }
            return nil
        }
        if bytes.starts(with: [0x49, 0x49], at: 0) || bytes.starts(with: [0x4D, 0x4D], at: 0) { return 0 }
        return nil
    }

    // MARK: TIFF structure

    struct Entry {
        var tag: UInt16
        var type: UInt16
        var count: UInt32
        /// Where the value starts in the buffer.
        var valueAt: Int
    }

    struct TIFF {
        let bytes: Bytes
        let start: Int
        let little: Bool

        init?(bytes: Bytes, start: Int) {
            self.bytes = bytes
            self.start = start
            if bytes.starts(with: [0x49, 0x49], at: start) { little = true }
            else if bytes.starts(with: [0x4D, 0x4D], at: start) { little = false }
            else { return nil }
            // 42 for TIFF; ORF uses "RO" (0x4F52) or "RS" (0x5352).
            guard let magic = bytes.u16(start + 2, little: little), [42, 0x4F52, 0x5352].contains(magic) else { return nil }
        }

        var firstIFD: Int? { bytes.u32(start + 4, little: little).map { start + Int($0) } }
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

    /// The entries of the IFD at `at`. Value offsets are relative to `base`.
    static func entries(_ bytes: Bytes, at: Int, little: Bool, base: Int) -> [Entry]? {
        guard let count = bytes.u16(at, little: little), count > 0, Int(count) <= maxEntries,
              at + 2 + Int(count) * 12 <= bytes.count else { return nil }
        var result: [Entry] = []
        result.reserveCapacity(Int(count))
        for index in 0..<Int(count) {
            let entry = at + 2 + index * 12
            guard let tag = bytes.u16(entry, little: little), let type = bytes.u16(entry + 2, little: little),
                  let valueCount = bytes.u32(entry + 4, little: little), let size = typeSize(type) else { continue }
            let total = Int(valueCount).multipliedReportingOverflow(by: size)
            guard !total.overflow, total.partialValue >= 0 else { continue }
            let valueAt: Int
            if total.partialValue <= 4 {
                valueAt = entry + 8
            } else {
                guard let offset = bytes.u32(entry + 8, little: little) else { continue }
                valueAt = base + Int(offset)
            }
            guard valueAt >= 0, valueAt + total.partialValue <= bytes.count else { continue }
            result.append(Entry(tag: tag, type: type, count: valueCount, valueAt: valueAt))
        }
        return result
    }

    /// Unsigned integer values of an entry (BYTE, SHORT, LONG or IFD), at most `limit`.
    static func integers(_ bytes: Bytes, _ entry: Entry, little: Bool, limit: Int = 8) -> [UInt32] {
        guard let size = typeSize(entry.type), [1, 3, 4, 13].contains(entry.type) else { return [] }
        var values: [UInt32] = []
        for index in 0..<min(Int(entry.count), limit) {
            let at = entry.valueAt + index * size
            let value: UInt32?
            switch size {
            case 1: value = bytes.u8(at).map(UInt32.init)
            case 2: value = bytes.u16(at, little: little).map(UInt32.init)
            default: value = bytes.u32(at, little: little)
            }
            guard let value else { break }
            values.append(value)
        }
        return values
    }

    /// The maker note's position and length, from IFD0 → Exif IFD → MakerNote (0x927C).
    static func makerNote(_ tiff: TIFF) -> (start: Int, length: Int)? {
        guard let ifd0 = tiff.firstIFD,
              let entries0 = entries(tiff.bytes, at: ifd0, little: tiff.little, base: tiff.start),
              let exifPointer = entries0.first(where: { $0.tag == 0x8769 }),
              let exifOffset = integers(tiff.bytes, exifPointer, little: tiff.little, limit: 1).first,
              let exif = entries(tiff.bytes, at: tiff.start + Int(exifOffset), little: tiff.little, base: tiff.start),
              let note = exif.first(where: { $0.tag == 0x927C }) else { return nil }
        let length = Int(note.count)
        guard length >= 14, note.valueAt + length <= tiff.bytes.count else { return nil }
        return (note.valueAt, length)
    }

    // MARK: OM System and Olympus

    static func olympus(_ bytes: Bytes, note: (start: Int, length: Int)) -> LearnMakerSettings? {
        // "OLYMPUS\0" + byte order + version: IFD at +12. "OM SYSTEM\0\0\0" + byte order + version: IFD at
        // +16. Offsets in both are relative to the maker note's start.
        let headerLength: Int
        if bytes.starts(with: Array("OLYMPUS".utf8) + [0], at: note.start) {
            headerLength = 12
        } else if bytes.starts(with: Array("OM SYSTEM".utf8) + [0], at: note.start) {
            headerLength = 16
        } else {
            return nil
        }
        let orderAt = note.start + headerLength - 4
        let little: Bool
        if bytes.starts(with: [0x49, 0x49], at: orderAt) { little = true }
        else if bytes.starts(with: [0x4D, 0x4D], at: orderAt) { little = false }
        else { return nil }
        let base = note.start
        guard let main = entries(bytes, at: note.start + headerLength, little: little, base: base),
              let pointer = main.first(where: { $0.tag == 0x2020 && ($0.type == 4 || $0.type == 13) && $0.count == 1 }),
              let offset = integers(bytes, pointer, little: little, limit: 1).first,
              let camera = entries(bytes, at: base + Int(offset), little: little, base: base) else { return nil }
        var settings = LearnMakerSettings()
        func values(_ tag: UInt16, limit: Int = 8) -> [UInt32]? {
            guard let entry = camera.first(where: { $0.tag == tag }) else { return nil }
            let found = integers(bytes, entry, little: little, limit: limit)
            return found.isEmpty ? nil : found
        }
        if let focus = values(0x0301, limit: 2) { settings.afMode = olympusFocus(focus) }
        if let detect = values(0x0309, limit: 1)?.first { (settings.detection, settings.detectionFound) = olympusDetection(detect) }
        if let drive = values(0x0600, limit: 6) { settings.drive = olympusDrive(drive) }
        if let stabilisation = values(0x0604, limit: 1)?.first, stabilisation <= 4 { settings.stabilisation = stabilisation != 0 }
        if let stacked = values(0x0804, limit: 2), stacked.count == 2 {
            settings.stackedRead = true
            settings.stacked = olympusStacked(stacked[0])
        }
        return settings
    }

    /// FocusMode: a mode, then (on newer bodies) a bit mask: bit 0 S-AF, bit 2 C-AF, bit 4 MF.
    static func olympusFocus(_ values: [UInt32]) -> LearnAFMode? {
        if values.count >= 2, values[1] != 0 {
            let bits = values[1]
            if bits & (1 << 2) != 0 { return .continuous }
            if bits & 1 != 0 { return .single }
            if bits & (1 << 4) != 0 { return .manual }
            return nil
        }
        switch values.first {
        case 0?: return .single
        case 2?: return .continuous
        case 10?: return .manual
        default: return nil
        }
    }

    /// AISubjectTrackingMode: the high byte is the subject (1 motorsports, 2 airplanes, 3 trains, 4 birds,
    /// 5 dogs and cats, 6 human), the low byte whether one was found.
    static func olympusDetection(_ value: UInt32) -> (LearnDetection?, Bool?) {
        if value == 0 { return (.off, nil) }
        let found = value & 0xFF != 0
        switch value >> 8 {
        case 1, 2, 3: return (.vehicles, found)
        case 4: return (.birds, found)
        case 5: return (.animals, found)
        case 6: return (.people, found)
        default: return (nil, nil)
        }
    }

    /// DriveMode: 1. mode, 2. shot number, 3. mode bits, 5. shutter, 6. shooting mode (newer bodies).
    static func olympusDrive(_ values: [UInt32]) -> LearnDrive? {
        guard let mode = values.first else { return nil }
        if mode == 5, values.count >= 3 {
            return values[2] & (1 << 6) != 0 ? .focusBracketing : .bracketing
        }
        if values.count >= 6, values[5] != 0 {
            switch values[5] {
            case 0x01, 0x11, 0x21: return .single
            case 0x02, 0x03, 0x07, 0x12, 0x13, 0x17, 0x22, 0x23, 0x27, 0x28, 0x29: return .sequential
            case 0x14, 0x15, 0x16, 0x24, 0x25, 0x26: return .selfTimer
            case 0x30: return .highRes
            case 0x41, 0x42, 0x43, 0x48, 0x49: return .proCapture
            default: return nil
            }
        }
        switch mode {
        case 0: return .single
        case 1: return .sequential
        case 2, 3, 4: return .bracketing
        default: return nil
        }
    }

    /// StackedImage, first value.
    static func olympusStacked(_ kind: UInt32) -> LearnStacked? {
        switch kind {
        case 1: return .liveComposite
        case 3: return .liveND
        case 4: return .liveTime
        case 5, 6: return .hdr
        case 8: return .highResTripod
        case 9: return .focusStacked
        case 11: return .highResHandheld
        case 13: return .liveGND
        default: return nil
        }
    }

    // MARK: Sony

    static func sony(_ bytes: Bytes, note: (start: Int, length: Int), tiff: TIFF) -> LearnMakerSettings? {
        // "SONY DSC \0\0\0" or "SONY CAM \0\0\0": IFD at +12, offsets relative to the TIFF header, the
        // file's byte order.
        guard bytes.starts(with: Array("SONY DSC ".utf8) + [0], at: note.start)
                || bytes.starts(with: Array("SONY CAM ".utf8) + [0], at: note.start),
              let main = entries(bytes, at: note.start + 12, little: tiff.little, base: tiff.start) else { return nil }
        func value(_ tag: UInt16) -> UInt32? {
            guard let entry = main.first(where: { $0.tag == tag }), entry.count >= 1 else { return nil }
            return integers(bytes, entry, little: tiff.little, limit: 1).first
        }
        var settings = LearnMakerSettings()
        switch value(0x201B) {
        case 0?: settings.afMode = .manual
        case 2?, 6?: settings.afMode = .single
        case 3?, 7?: settings.afMode = .continuous
        case 4?: settings.afMode = .automatic
        default: break
        }
        switch value(0x201C) {
        case 0?: settings.afAreaWide = true
        case 1?, 3?, 4?, 9?, 11?, 12?, 13?: settings.afAreaWide = false
        default: break
        }
        switch value(0xB026) {
        case 0?: settings.stabilisation = false
        case 1?: settings.stabilisation = true
        default: break
        }
        switch value(0xB049) {
        case 0?: settings.drive = .single
        case 2?: settings.drive = .sequential
        case 5?, 6?, 8?: settings.drive = .bracketing
        default: break
        }
        return settings
    }
}
