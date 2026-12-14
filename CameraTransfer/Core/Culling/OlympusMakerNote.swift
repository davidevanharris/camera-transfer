import Foundation

// Drive mode from the Olympus / OM System maker note, read straight from the file's bytes.
//
// ImageIO exposes an Olympus maker-note dictionary but Apple documents none of its keys, so nothing is
// taken from it. This reads the maker note itself (the EXIF MakerNote tag, 0x927C), whose layout is not
// published by the maker; the tag numbers and value meanings used here are the ones ExifTool decodes
// (lib/Image/ExifTool/Olympus.pm, version 2.94):
// - Camera Settings IFD (main tag 0x2020):
//   - 0x0600 DriveMode, int16u[n]: 1. mode, 2. shot number, 3. bracketing bits, 5. shutter mode,
//     6. shooting mode (E-M1 II and later). Mode 5 = bracketing, bit 6 of the bits = focus.
//     Shooting mode 0x41...0x49 = Pro Capture, 0x_2 / 0x_3 / 0x_7...0x_9 = sequential.
//   - 0x0804 StackedImage, int32u[2]: "9 N" = focus-stacked in the camera from N images.
//   - 0x0308 FocusBracketStepSize, int8u.
// Anything that does not parse gives nil: the app then falls back to what it sees in the pictures.

/// How the camera says a frame was taken.
struct CullDriveInfo: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case single
        /// Sequential (continuous) shooting.
        case sequential
        /// Pro Capture: frames buffered from before the shutter was fully pressed.
        case proCapture
        /// Focus bracketing (also the source frames of in-camera focus stacking).
        case focusBracket
        /// Exposure, white-balance, flash, ISO... bracketing.
        case bracket
        case other
    }

    var kind: Kind
    /// The camera's name for the mode: "ProCap SH2", "Sequential H", "Focus bracketing".
    var name: String
    /// Position in the sequence (1, 2, 3...), when the camera counts.
    var shotNumber: Int?
    /// The frame is the in-camera focus-stacked result, made from this many images.
    var stackedFrom: Int?
    /// Focus bracketing step size ("focus differential", 1...10).
    var focusStep: Int?
    /// DriveMode as stored, for the details sheet.
    var raw: [Int]?

    var isFocusBracketSource: Bool { kind == .focusBracket && stackedFrom == nil }
}

enum OlympusMakerNote {
    /// Random access to the file: `length` bytes at `offset`, nil when out of range.
    typealias Reader = (_ offset: Int, _ length: Int) -> [UInt8]?

    /// Makes that write this maker note ("OLYMPUS CORPORATION", "OM Digital Solutions").
    static func isLikelyMake(_ make: String?) -> Bool {
        guard let make = make?.uppercased() else { return false }
        return make.contains("OLYMPUS") || make.contains("OM DIGITAL") || make.contains("OM SYSTEM")
    }

    // MARK: Entry points

    static func driveInfo(url: URL) -> CullDriveInfo? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return driveInfo { offset, length in
            guard offset >= 0, length > 0, length <= 1 << 20 else { return nil }
            do {
                try handle.seek(toOffset: UInt64(offset))
                guard let data = try handle.read(upToCount: length), data.count == length else { return nil }
                return [UInt8](data)
            } catch {
                return nil
            }
        }
    }

    /// From the first bytes of a file (a JPEG's EXIF is in its first 64 KB).
    static func driveInfo(head: Data) -> CullDriveInfo? {
        let bytes = [UInt8](head)
        return driveInfo { offset, length in
            guard offset >= 0, length > 0, offset + length <= bytes.count else { return nil }
            return Array(bytes[offset..<(offset + length)])
        }
    }

    static func driveInfo(read: Reader) -> CullDriveInfo? {
        guard let tiff = tiffStart(read),
              let header = read(tiff, 8),
              let order = ByteOrder(header[0], header[1]) else { return nil }
        let ifd0 = tiff + Int(order.u32(header, 4))
        guard let exifPointer = entries(at: ifd0, order, read)?.first(where: { $0.tag == 0x8769 }),
              let exif = entries(at: tiff + Int(order.u32(exifPointer.value, 0)), order, read),
              let note = exif.first(where: { $0.tag == 0x927C }), note.count >= 16 else { return nil }
        let start = tiff + Int(order.u32(note.value, 0))
        guard let noteHeader = read(start, 16) else { return nil }

        // "OLYMPUS\0" + byte order + version (12 bytes), or "OM SYSTEM\0\0\0" + byte order + version (16).
        // Offsets inside are relative to the start of the maker note.
        let noteOrder: ByteOrder
        let mainIFD: Int
        if noteHeader.starts(with: Array("OLYMPUS\0".utf8)) {
            noteOrder = ByteOrder(noteHeader[8], noteHeader[9]) ?? order
            mainIFD = start + 12
        } else if noteHeader.starts(with: Array("OM SYSTEM\0".utf8)) {
            noteOrder = ByteOrder(noteHeader[12], noteHeader[13]) ?? order
            mainIFD = start + 16
        } else {
            return nil
        }
        guard let settingsPointer = entries(at: mainIFD, noteOrder, read)?.first(where: { $0.tag == 0x2020 }),
              let settings = entries(at: start + Int(noteOrder.u32(settingsPointer.value, 0)), noteOrder, read) else { return nil }

        func numbers(_ tag: UInt16) -> [Int]? {
            guard let entry = settings.first(where: { $0.tag == tag }) else { return nil }
            return values(entry, base: start, noteOrder, read)
        }
        guard let drive = numbers(0x0600), !drive.isEmpty else { return nil }
        return decode(driveMode: drive, stackedImage: numbers(0x0804), focusStep: numbers(0x0308)?.first)
    }

    // MARK: Decoding

    static func decode(driveMode v: [Int], stackedImage: [Int]? = nil, focusStep: Int? = nil) -> CullDriveInfo {
        let mode = v[0]
        let shot = v.count > 1 && v[1] > 0 ? v[1] : nil
        let shooting = v.count > 5 ? v[5] : 0
        let kind: CullDriveInfo.Kind
        let name: String
        if mode == 5, v.count > 2 {
            let bits = v[2]
            let names = ["AE", "WB", "FL", "MF", "ISO", "AE Auto", "Focus"]
            let set = names.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element)
            name = set.isEmpty ? "Bracketing" : set.joined(separator: "+") + " bracketing"
            kind = bits & 0x40 != 0 ? .focusBracket : .bracket
        } else if shooting != 0 {
            let named = shootingMode(shooting)
            kind = named.0
            name = named.1
        } else {
            switch mode {
            case 0: kind = .single; name = "Single shot"
            case 1: kind = .sequential; name = "Sequential"
            case 2: kind = .bracket; name = "AE bracketing"
            case 3: kind = .bracket; name = "WB bracketing"
            case 4: kind = .bracket; name = "AE+WB bracketing"
            default: kind = .other; name = "Drive mode \(mode)"
            }
        }
        var stackedFrom: Int?
        if let stackedImage, stackedImage.count == 2, stackedImage[0] == 9, stackedImage[1] >= 2 {
            stackedFrom = stackedImage[1]
        }
        return CullDriveInfo(kind: kind, name: name, shotNumber: shot, stackedFrom: stackedFrom,
                             focusStep: kind == .focusBracket ? focusStep : nil, raw: v)
    }

    /// The 6th DriveMode number (E-M1 II and later): the high digit is the shutter family
    /// (0 mechanical, 1 anti-shock, 2 electronic, 4 Pro Capture), the low digit the mode.
    static func shootingMode(_ value: Int) -> (CullDriveInfo.Kind, String) {
        switch value {
        case 0x01, 0x11, 0x21: return (.single, "Single shot")
        case 0x02, 0x12, 0x22: return (.sequential, "Sequential L")
        case 0x03, 0x13, 0x23: return (.sequential, "Sequential H")
        case 0x07, 0x17, 0x27: return (.sequential, "Sequential")
        case 0x28: return (.sequential, "Sequential SH1")
        case 0x29: return (.sequential, "Sequential SH2")
        case 0x14, 0x15, 0x16, 0x24, 0x25, 0x26: return (.single, "Self-timer")
        case 0x30: return (.other, "High Res Shot")
        case 0x41: return (.proCapture, "ProCap H")
        case 0x42: return (.proCapture, "ProCap L")
        case 0x43: return (.proCapture, "ProCap")
        case 0x48: return (.proCapture, "ProCap SH1")
        case 0x49: return (.proCapture, "ProCap SH2")
        default: return (.other, String(format: "Drive mode 0x%02X", value))
        }
    }

    // MARK: TIFF structure

    enum ByteOrder {
        case little, big

        init?(_ a: UInt8, _ b: UInt8) {
            if a == 0x49, b == 0x49 { self = .little } else if a == 0x4D, b == 0x4D { self = .big } else { return nil }
        }

        func u16(_ bytes: [UInt8], _ at: Int) -> UInt16 {
            let first = UInt16(bytes[at]), second = UInt16(bytes[at + 1])
            switch self {
            case .little: return first | (second << 8)
            case .big: return (first << 8) | second
            }
        }

        func u32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
            var value: UInt32 = 0
            for index in 0..<4 {
                let byte = UInt32(bytes[at + index])
                switch self {
                case .little: value |= byte << UInt32(8 * index)
                case .big: value = (value << 8) | byte
                }
            }
            return value
        }
    }

    struct Entry {
        let tag: UInt16
        let type: UInt16
        let count: Int
        /// The 4-byte value / offset field.
        let value: [UInt8]
    }

    /// Where the TIFF structure starts: 0 for a TIFF-based RAW (ORF: "IIRO", "IIRS", "MMOR"), after
    /// "Exif\0\0" in a JPEG's APP1 segment.
    static func tiffStart(_ read: Reader) -> Int? {
        guard let magic = read(0, 4) else { return nil }
        if ByteOrder(magic[0], magic[1]) != nil { return 0 }
        guard magic[0] == 0xFF, magic[1] == 0xD8 else { return nil }
        var position = 2
        for _ in 0..<32 {
            guard let segment = read(position, 4), segment[0] == 0xFF else { return nil }
            let marker = segment[1]
            if marker == 0xDA || marker == 0xD9 { return nil }
            let length = Int(segment[2]) << 8 | Int(segment[3])
            guard length >= 2 else { return nil }
            if marker == 0xE1, let id = read(position + 4, 6), id == Array("Exif\0\0".utf8) {
                return position + 10
            }
            position += 2 + length
        }
        return nil
    }

    static func entries(at offset: Int, _ order: ByteOrder, _ read: Reader) -> [Entry]? {
        guard offset > 0, let head = read(offset, 2) else { return nil }
        let count = Int(order.u16(head, 0))
        guard count > 0, count <= 1024, let body = read(offset + 2, count * 12) else { return nil }
        return (0..<count).map { index in
            let at = index * 12
            return Entry(tag: order.u16(body, at), type: order.u16(body, at + 2),
                         count: Int(min(order.u32(body, at + 4), UInt32(Int32.max))),
                         value: Array(body[(at + 8)..<(at + 12)]))
        }
    }

    /// Unsigned values of a BYTE / SHORT / LONG entry (stored in the entry when they fit in 4 bytes,
    /// else at `base` + offset).
    static func values(_ entry: Entry, base: Int, _ order: ByteOrder, _ read: Reader) -> [Int]? {
        let unit: Int
        switch entry.type {
        case 1, 7: unit = 1
        case 3: unit = 2
        case 4: unit = 4
        default: return nil
        }
        guard entry.count > 0, entry.count <= 64 else { return nil }
        let size = unit * entry.count
        let bytes: [UInt8]
        if size <= 4 {
            bytes = entry.value
        } else {
            guard let data = read(base + Int(order.u32(entry.value, 0)), size) else { return nil }
            bytes = data
        }
        return (0..<entry.count).map { index in
            switch unit {
            case 1: return Int(bytes[index])
            case 2: return Int(order.u16(bytes, index * 2))
            default: return Int(order.u32(bytes, index * 4))
            }
        }
    }
}
