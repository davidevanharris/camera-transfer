import Foundation

/// Builds minimal synthetic files that carry a SubjectDetectInfo tag: a JPEG (SOI, Exif APP1, end) or a
/// RAW-like TIFF, with the MakerNote in either header style and either byte order. Every value is invented;
/// used by the tests and the `camera-subject-box` sample screen. No real photo is involved.
struct CameraSubjectBoxFixture {
    enum Container { case jpeg, orf }
    enum Header { case omSystem, olympus }

    var container: Container = .jpeg
    var littleEndian = true
    var makerLittleEndian = true
    var header: Header = .omSystem
    var orientation: Int? = 1
    var storedWidth = 5184
    var storedHeight = 3888
    /// Frame, area, detail, status (11 values) or any other list for malformed cases.
    var values: [Int] = [640, 480, 245, 168, 218, 86, 328, 208, 12, 10, 257]
    var trackingMode: Int? = 0x0401
    /// Type of the CameraSettings pointer: 13 (IFD) or 4 (LONG).
    var settingsPointerType: UInt16 = 13
    /// Segments put before the Exif one (JPEG only), e.g. an APP0.
    var leadingSegments: [Data] = []
    /// CameraSettings 0x0600 DriveMode (int16u) and 0x0804 StackedImage (int32u), when set (`OMCaptureRecordReader`).
    var driveMode: [Int]?
    var stackedImage: [Int]?

    // MARK: Writing

    private struct Field {
        var tag: UInt16
        var type: UInt16
        var count: UInt32
        var payload: [UInt8]
    }

    private static func u16(_ v: UInt16, _ little: Bool) -> [UInt8] {
        little ? [UInt8(v & 0xFF), UInt8(v >> 8)] : [UInt8(v >> 8), UInt8(v & 0xFF)]
    }

    private static func u32(_ v: UInt32, _ little: Bool) -> [UInt8] {
        little ? [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)]
            : [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
    }

    private static func shorts(_ tag: UInt16, _ values: [Int], _ little: Bool) -> Field {
        Field(tag: tag, type: 3, count: UInt32(values.count),
              payload: values.flatMap { u16(UInt16(truncatingIfNeeded: $0), little) })
    }

    private static func longs(_ tag: UInt16, _ values: [Int], _ little: Bool) -> Field {
        Field(tag: tag, type: 4, count: UInt32(values.count),
              payload: values.flatMap { u32(UInt32(truncatingIfNeeded: $0), little) })
    }

    private static func long(_ tag: UInt16, _ value: Int, _ little: Bool, type: UInt16 = 4) -> Field {
        Field(tag: tag, type: type, count: 1, payload: u32(UInt32(truncatingIfNeeded: value), little))
    }

    /// A directory at `offset` (relative to the structure's base) with its out-of-line values right after it.
    private static func directory(_ fields: [Field], at offset: Int, little: Bool) -> [UInt8] {
        let sorted = fields.sorted { $0.tag < $1.tag }
        var out = u16(UInt16(sorted.count), little)
        var extra: [UInt8] = []
        let extraStart = offset + 2 + 12 * sorted.count + 4
        for f in sorted {
            out += u16(f.tag, little) + u16(f.type, little) + u32(f.count, little)
            if f.payload.count <= 4 {
                out += f.payload + [UInt8](repeating: 0, count: 4 - f.payload.count)
            } else {
                out += u32(UInt32(extraStart + extra.count), little)
                extra += f.payload
                if extra.count % 2 == 1 { extra.append(0) }
            }
        }
        out += u32(0, little)  // no next directory
        return out + extra
    }

    /// The MakerNote: header, main directory with the CameraSettings pointer, CameraSettings, values.
    func makerNote() -> [UInt8] {
        let little = makerLittleEndian
        let order: [UInt8] = little ? [0x49, 0x49] : [0x4D, 0x4D]
        var head: [UInt8]
        switch header {
        case .omSystem: head = Array("OM SYSTEM".utf8) + [0, 0, 0] + order + Self.u16(4, little)
        case .olympus: head = Array("OLYMPUS".utf8) + [0] + order + Self.u16(3, little)
        }
        let mainOffset = head.count
        // Main directory: one entry, 18 bytes; CameraSettings right after it.
        let settingsOffset = mainOffset + 2 + 12 + 4
        let main = Self.directory([Self.long(0x2020, settingsOffset, little, type: settingsPointerType)],
                                  at: mainOffset, little: little)
        var settingsFields = [Self.shorts(0x030B, values, little)]
        if let trackingMode { settingsFields.append(Self.shorts(0x0309, [trackingMode], little)) }
        if let driveMode { settingsFields.append(Self.shorts(0x0600, driveMode, little)) }
        if let stackedImage { settingsFields.append(Self.longs(0x0804, stackedImage, little)) }
        let settings = Self.directory(settingsFields, at: settingsOffset, little: little)
        return head + main + settings
    }

    /// The TIFF structure (Exif payload of a JPEG, or the whole RAW-like file).
    func tiff() -> [UInt8] {
        let little = littleEndian
        let magic: UInt16 = container == .orf ? 0x4F52 : 42
        var out: [UInt8] = (little ? [0x49, 0x49] : [0x4D, 0x4D]) + Self.u16(magic, little) + Self.u32(8, little)
        var ifd0Fields: [Field] = []
        if let orientation { ifd0Fields.append(Self.shorts(0x0112, [orientation], little)) }
        if container == .orf {
            ifd0Fields.append(Self.long(0x0100, storedWidth, little))
            ifd0Fields.append(Self.long(0x0101, storedHeight, little))
        }
        // IFD0 size: entries + exif pointer, no out-of-line data (all values fit in 4 bytes).
        let ifd0Count = ifd0Fields.count + 1
        let exifOffset = 8 + 2 + 12 * ifd0Count + 4
        ifd0Fields.append(Self.long(0x8769, exifOffset, little))
        out += Self.directory(ifd0Fields, at: 8, little: little)
        let note = makerNote()
        var exifFields: [Field] = []
        if container == .jpeg {
            exifFields.append(Self.long(0xA002, storedWidth, little))
            exifFields.append(Self.long(0xA003, storedHeight, little))
        }
        exifFields.append(Field(tag: 0x927C, type: 7, count: UInt32(note.count), payload: note))
        out += Self.directory(exifFields, at: exifOffset, little: little)
        return out
    }

    /// The whole file.
    func data() -> Data {
        let body = tiff()
        switch container {
        case .orf:
            return Data(body)
        case .jpeg:
            var out: [UInt8] = [0xFF, 0xD8]
            for segment in leadingSegments { out += Array(segment) }
            let length = 2 + 6 + body.count
            out += [0xFF, 0xE1, UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF)] + Array("Exif".utf8) + [0, 0] + body
            out += [0xFF, 0xDA, 0x00, 0x02, 0xFF, 0xD9]
            return Data(out)
        }
    }

    /// An APP0 segment of `payload` bytes, for `leadingSegments`.
    static func app0(payload: Int = 14) -> Data {
        let length = payload + 2
        return Data([0xFF, 0xE0, UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF)] + [UInt8](repeating: 0x41, count: payload))
    }
}
