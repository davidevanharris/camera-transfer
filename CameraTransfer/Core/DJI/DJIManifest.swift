import Foundation

/// One file in the camera's media list ("CompositePack" record).
struct DJIMediaRecord: Equatable, Sendable {
    /// "DCIM/DJI_001/DJI_20260817070048_0001_D" (no extension).
    let path: String
    /// "JPG", "MP4", ... (upper case), from the record's file-name field or its type code.
    let fileExtension: String
    /// "MISC/THM/DJI_001/DJI_..._D" (no extension), if the record has one.
    let thumbPath: String?
    let handle: UInt32?
    /// u32 size; 0 for files over 4 GiB (nil here then).
    let size: UInt32?
    let fatTime: UInt32?
    /// 0 JPEG, 1 DNG, 2 MOV, 3 MP4, 4 panorama (Osmosis MediaFileType).
    let typeCode: UInt8?
    let durationSeconds: UInt16?

    var folder: String { (path as NSString).deletingLastPathComponent }
    var baseName: String { (path as NSString).lastPathComponent }
    var filename: String { "\(baseName).\(fileExtension)" }
    var mediaPath: String { "\(path).\(fileExtension)" }

    /// The record's u32 size, or nil when it cannot be the file's size: 0 (files over 4 GiB) or a
    /// value at the very top of the range (a marker, or a size that ran over; audit finding 10).
    static func size(fromU32 value: UInt32?) -> UInt32? {
        guard let value, value > 0, value < 0xFFFF_0000 else { return nil }
        return value
    }
}

/// Decoder of the media list ("manifest") the camera sends as 0x00/0x27 chunks.
///
/// Every record carries length-delimited fields (osmo-sync section 5.4, Osmosis section 1):
///
///     1a <total> 00 00 00 01 <ascii>   media path "DCIM/..." without extension   (anchor)
///     1a <total> 00 00 00 02 <ascii>   thumbnail path "MISC/THM/..."
///     0d <len> <ascii>                 file name "<base>.<ext>"
///
/// and a `19 06` tag at T with fixed fields before it: FAT mtime u32 @T-18, size u32 @T-14,
/// handle u32 @T-10, duration u16 @T-6, type u8 @T-2. Two field orders exist: on the Action 5 Pro
/// the tag sits 7 bytes before the media path; on the Action 6 and Nano it comes first, before the
/// file name and the media path, so it is searched for between the previous record and this one.
/// Logic ported from osmo-sync and Osmosis (MIT License); checked against their Action 6 captures.
enum DJIManifest {
    static let mediaExtensions: Set<String> = ["JPG", "JPEG", "DNG", "MP4", "MOV"]
    static let proxyExtensions: Set<String> = ["LRF", "LRV", "XRF", "THM", "SCR"]

    /// The u32 record count at the start of a manifest (0 on some firmware; only cross-checked).
    static func declaredCount(_ bytes: [UInt8]) -> Int? {
        guard let value = DJIBytes.u32(bytes, 0), value <= 1000 else { return nil }
        return Int(value)
    }

    /// End-of-list marker `0c 01 0d` (present on the last page of a store).
    static func hasEndMarker(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 3 else { return false }
        for index in 0...(bytes.count - 3) where bytes[index] == 0x0C && bytes[index + 1] == 0x01 && bytes[index + 2] == 0x0D {
            return true
        }
        return false
    }

    private struct PathField {
        let start: Int
        let end: Int
        let value: String
    }

    /// A path field `1a <total> 00 00 00 <sub> <ascii total-6>` at `index` whose value starts with `prefix`.
    private static func pathField(_ bytes: [UInt8], at index: Int, sub: UInt8, prefix: String) -> PathField? {
        guard index + 6 <= bytes.count, bytes[index] == 0x1A,
              bytes[index + 2] == 0, bytes[index + 3] == 0, bytes[index + 4] == 0, bytes[index + 5] == sub else {
            return nil
        }
        let length = Int(bytes[index + 1]) - 6
        guard length >= prefix.utf8.count, index + 6 + length <= bytes.count else { return nil }
        let raw = Array(bytes[(index + 6)..<(index + 6 + length)])
        guard raw.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return nil }
        let value = String(decoding: raw, as: UTF8.self)
        guard value.hasPrefix(prefix) else { return nil }
        return PathField(start: index, end: index + 6 + length, value: value)
    }

    static func countMediaPaths(_ bytes: [UInt8]) -> Int {
        var count = 0
        var index = 0
        while index < bytes.count {
            if let field = pathField(bytes, at: index, sub: 1, prefix: "DCIM/") {
                count += 1
                index = field.end
            } else {
                index += 1
            }
        }
        return count
    }

    private static let kindBytes: Set<UInt8> = [0x00, 0x01, 0x03, 0x04]
    private static let guardBytes: Set<UInt8> = [0xFF, 0xFE, 0xF6, 0xC7, 0xE5, 0xE7, 0xF2]

    /// Decodes every record. Records without a usable extension are left out.
    static func decode(_ bytes: [UInt8]) -> [DJIMediaRecord] {
        var paths: [PathField] = []
        var index = 0
        while index < bytes.count {
            if let field = pathField(bytes, at: index, sub: 1, prefix: "DCIM/") {
                paths.append(field)
                index = field.end
            } else {
                index += 1
            }
        }

        var records: [DJIMediaRecord] = []
        var seen: Set<String> = []
        for (position, field) in paths.enumerated() {
            let low = position > 0 ? paths[position - 1].end : 0
            let high = position + 1 < paths.count ? paths[position + 1].start : bytes.count
            let base = (field.value as NSString).lastPathComponent

            // Thumbnail path: a 1a..02 field in the window that ends with this base name.
            var thumb: String?
            var cursor = low
            while cursor < high {
                if let candidate = pathField(bytes, at: cursor, sub: 2, prefix: "MISC/"), candidate.value.hasSuffix(base) {
                    thumb = candidate.value
                    break
                }
                cursor += 1
            }

            // File name field `0d <len> <base>.<ext>`.
            var fileExtension: String?
            cursor = low
            let basePrefix = Array((base + ".").utf8)
            while cursor + 2 < high {
                if bytes[cursor] == 0x0D {
                    let length = Int(bytes[cursor + 1])
                    let start = cursor + 2
                    if length > basePrefix.count, start + length <= bytes.count,
                       Array(bytes[start..<(start + basePrefix.count)]) == basePrefix,
                       let text = DJIBytes.ascii(Array(bytes[start..<(start + length)])) {
                        let ext = String(text.dropFirst(basePrefix.count)).uppercased()
                        if !proxyExtensions.contains(ext) {
                            fileExtension = ext
                            break
                        }
                    }
                }
                cursor += 1
            }

            // The 19 06 tag: 7 bytes before the media path (Action 5 Pro layout), else the first
            // [kind][guard] 19 06 between the previous record and this media path (Action 6 layout).
            var tag: Int?
            if field.start >= 18, bytes[field.start - 7] == 0x19, bytes[field.start - 6] == 0x06 {
                tag = field.start - 7
            } else {
                var scan = max(low, 16)
                while scan + 4 <= field.start {
                    if kindBytes.contains(bytes[scan]), guardBytes.contains(bytes[scan + 1]),
                       bytes[scan + 2] == 0x19, bytes[scan + 3] == 0x06 {
                        tag = scan + 2
                        break
                    }
                    scan += 1
                }
            }

            var handle: UInt32?
            var size: UInt32?
            var fat: UInt32?
            var type: UInt8?
            var duration: UInt16?
            if let tag, tag >= 18 {
                fat = DJIBytes.u32(bytes, tag - 18)
                size = DJIBytes.u32(bytes, tag - 14)
                handle = DJIBytes.u32(bytes, tag - 10)
                duration = DJIBytes.u16(bytes, tag - 6)
                type = bytes[tag - 2]
            }
            if fileExtension == nil, let type {
                switch type {
                case 0x00, 0x04: fileExtension = "JPG"
                case 0x01: fileExtension = "DNG"
                case 0x02: fileExtension = "MOV"
                case 0x03: fileExtension = "MP4"
                default: break
                }
            }
            guard let fileExtension, !seen.contains(field.value) else { continue }
            seen.insert(field.value)
            records.append(DJIMediaRecord(path: field.value, fileExtension: fileExtension, thumbPath: thumb,
                                          handle: handle == 0 ? nil : handle,
                                          size: DJIMediaRecord.size(fromU32: size),
                                          fatTime: fat == 0 ? nil : fat, typeCode: type,
                                          durationSeconds: duration))
        }
        return records
    }

    /// FAT/DOS packed date-time (2-second steps), in the camera's local time (taken as this phone's zone).
    static func date(fromFAT value: UInt32, timeZone: TimeZone = .current) -> Date? {
        let date = value >> 16
        let time = value & 0xFFFF
        var components = DateComponents()
        components.year = 1980 + Int(date >> 9)
        components.month = Int((date >> 5) & 0x0F)
        components.day = Int(date & 0x1F)
        components.hour = Int(time >> 11)
        components.minute = Int((time >> 5) & 0x3F)
        components.second = Int(time & 0x1F) * 2
        guard let month = components.month, (1...12).contains(month),
              let day = components.day, (1...31).contains(day),
              let hour = components.hour, hour < 24, let minute = components.minute, minute < 60,
              let second = components.second, second < 60 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // A day the month does not have (31 February) is a damaged value, not 3 March.
        guard let result = calendar.date(from: components),
              calendar.component(.day, from: result) == day,
              calendar.component(.month, from: result) == month else { return nil }
        return result
    }

    /// The cursor of the next older page of a store, or nil when the store has no older page:
    /// the lowest handle below the current cursor, when the page was full and carried no end marker.
    /// (osmo-sync section 5.6.)
    static func nextCursor(handles: [UInt32], recordCount: Int, endMarker: Bool, current: UInt32,
                           newest: UInt32, pageSize: Int = DJIListCommands.pageSize) -> UInt32? {
        guard !endMarker, recordCount >= pageSize - 1 else { return nil }
        let candidates = handles.filter { $0 > 1 && (current == newest || $0 < current) }
        guard let lowest = candidates.min(), lowest != current else { return nil }
        return lowest
    }

    /// Files the app lists: photos, DNGs and videos only (proxies and sidecars are never listed
    /// by the camera, and are skipped if they appear).
    static func isListable(_ record: DJIMediaRecord) -> Bool {
        mediaExtensions.contains(record.fileExtension)
    }

    static func remotePhoto(_ record: DJIMediaRecord, store: DJIStore, timeZone: TimeZone = .current) -> RemotePhoto {
        RemotePhoto(folder: record.folder, filename: record.filename,
                    size: record.size.map(Int64.init),
                    date: record.fatTime.flatMap { date(fromFAT: $0, timeZone: timeZone) },
                    storage: store.storageName)
    }
}

/// HTTP paths of the camera's file server (`GET http://192.168.2.1/v2?storage=N&path=...`, Range
/// supported). osmo-sync section 6 and Osmosis "PathAddressing" (MIT License).
enum DJIPaths {
    static let defaultBaseURL = "http://192.168.2.1"

    private static let pathAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "/._-")
        return set
    }()

    /// The query part "storage=N&path=DCIM/..." (the path is not escaped; anything unusual is).
    static func query(storage: Int, path: String) -> String {
        let escaped = path.addingPercentEncoding(withAllowedCharacters: pathAllowed) ?? path
        return "storage=\(storage)&path=\(escaped)"
    }

    static func url(base: URL, storage: Int, path: String) -> URL? {
        var text = base.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return URL(string: "\(text)/v2?\(query(storage: storage, path: path))")
    }

    /// Path of a listed file on the camera, from a `RemotePhoto` ("DCIM/DJI_001/DJI_..._D.JPG").
    static func cameraPath(of photo: RemotePhoto) -> String {
        photo.cameraPath
    }

    /// Thumbnail files to try: the screennail `.scr`, then `.thm` (Osmosis ImageLoader).
    static func thumbnailCandidates(thumbPath: String) -> [String] {
        [thumbPath + ".scr", thumbPath + ".thm"]
    }

    /// The unlisted RAW beside a JPEG shot in JPEG+RAW mode (Osmosis section 1a): same path, `.DNG`.
    static func dngPath(forMediaPath path: String) -> String {
        (path as NSString).deletingPathExtension + ".DNG"
    }
}
