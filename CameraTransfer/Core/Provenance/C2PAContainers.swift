import Foundation

// Finding a C2PA manifest store (a JUMBF superbox, ISO/IEC 19566-5) inside an image file, per the
// C2PA specification's embedding rules:
// - JPEG: APP11 marker segments in JPEG XT box format: "JP" (CI), box instance (En), packet sequence
//   (Z, from 1), then the box. A store larger than one segment continues in further APP11 segments
//   with the same En and rising Z; each continuation repeats the box header (LBox/TBox), which is
//   dropped when reassembling.
// - PNG: a "caBX" chunk holding the store.
// - ISO BMFF (HEIF/HEIC/AVIF, MP4/MOV): a top-level "uuid" box with the C2PA UUID
//   D8FEC3D6-1B0E-483C-9297-5828877EC481, a FullBox header, the purpose "manifest", an 8-byte offset
//   and then the store.
// - TIFF/DNG: tag 52545 (0xCD41) in the first IFD.
// - A ".c2pa" sidecar file is the store itself.

enum C2PAContainerFormat: String, Equatable, Sendable {
    case jpeg
    case png
    case bmff
    case tiff
    case sidecar
    case unknown
}

struct C2PAEmbedding: Equatable, Sendable {
    var format: C2PAContainerFormat
    /// The reassembled JUMBF manifest store.
    var store: [UInt8]
    /// Where the store sits in the file (whole marker segments / chunk / box).
    var fileRanges: [Range<Int>]
}

enum C2PAExtraction: Equatable, Sendable {
    /// The format was recognised and holds no manifest store.
    case none(C2PAContainerFormat)
    case found(C2PAEmbedding)
    /// A manifest store was started but is incomplete or malformed.
    case damaged(C2PAContainerFormat, String)
}

enum C2PAContainerReader {
    static let bmffUUID: [UInt8] = [0xD8, 0xFE, 0xC3, 0xD6, 0x1B, 0x0E, 0x48, 0x3C, 0x92, 0x97, 0x58, 0x28, 0x87, 0x7E, 0xC4, 0x81]
    static let tiffTag = 0xCD41

    static func format(of data: Data) -> C2PAContainerFormat {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> C2PAContainerFormat in format(of: raw) }
    }

    static func format(of raw: UnsafeRawBufferPointer) -> C2PAContainerFormat {
        let count = raw.count
        if count >= 3, raw[0] == 0xFF, raw[1] == 0xD8, raw[2] == 0xFF { return .jpeg }
        if count >= 8, Array(raw[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return .png }
        if count >= 8, raw[0] == 0x49, raw[1] == 0x49, raw[2] == 0x2A, raw[3] == 0x00 { return .tiff }
        if count >= 8, raw[0] == 0x4D, raw[1] == 0x4D, raw[2] == 0x00, raw[3] == 0x2A { return .tiff }
        if count >= 12, fourCC(raw, 4) == "ftyp" { return .bmff }
        if count >= 20, fourCC(raw, 4) == "jumb", fourCC(raw, 12) == "jumd", fourCC(raw, 16) == "c2pa" { return .sidecar }
        return .unknown
    }

    static func extract(from data: Data) -> C2PAExtraction {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> C2PAExtraction in
            switch format(of: raw) {
            case .jpeg: return jpeg(raw)
            case .png: return png(raw)
            case .bmff: return bmff(raw)
            case .tiff: return tiff(raw)
            case .sidecar: return .found(C2PAEmbedding(format: .sidecar, store: Array(raw), fileRanges: [0..<raw.count]))
            case .unknown: return .none(.unknown)
            }
        }
    }

    // MARK: Byte helpers

    static func u16(_ raw: UnsafeRawBufferPointer, _ index: Int, littleEndian: Bool = false) -> Int {
        let a = Int(raw[index]), b = Int(raw[index + 1])
        return littleEndian ? (b << 8 | a) : (a << 8 | b)
    }

    static func u32(_ raw: UnsafeRawBufferPointer, _ index: Int, littleEndian: Bool = false) -> Int {
        var value = 0
        for offset in 0..<4 {
            let byte = Int(raw[index + (littleEndian ? 3 - offset : offset)])
            value = value << 8 | byte
        }
        return value
    }

    static func u64(_ raw: UnsafeRawBufferPointer, _ index: Int) -> UInt64 {
        var value: UInt64 = 0
        for offset in 0..<8 {
            value = value << 8 | UInt64(raw[index + offset])
        }
        return value
    }

    static func fourCC(_ raw: UnsafeRawBufferPointer, _ index: Int) -> String {
        guard index + 4 <= raw.count else { return "" }
        return String(bytes: Array(raw[index..<(index + 4)]), encoding: .isoLatin1) ?? ""
    }

    /// Whether `raw[index...]` starts a JUMBF superbox whose description box has the "c2pa" type.
    static func startsManifestStore(_ raw: UnsafeRawBufferPointer, at index: Int, end: Int) -> (headerLength: Int, declaredLength: Int)? {
        guard index + 8 <= end, fourCC(raw, index + 4) == "jumb" else { return nil }
        var header = 8
        var declared = u32(raw, index)
        if declared == 1 {
            guard index + 16 <= end else { return nil }
            let large = u64(raw, index + 8)
            guard large <= UInt64(Int.max) else { return nil }
            declared = Int(large)
            header = 16
        }
        let description = index + header
        guard description + 12 <= end, fourCC(raw, description + 4) == "jumd", fourCC(raw, description + 8) == "c2pa" else {
            return nil
        }
        return (header, declared)
    }

    // MARK: JPEG

    static func jpeg(_ raw: UnsafeRawBufferPointer) -> C2PAExtraction {
        let count = raw.count
        var index = 2
        var store: [UInt8] = []
        var ranges: [Range<Int>] = []
        var instance: Int?
        var lastSequence = 0
        var headerLength = 8
        var declared = 0
        var problem: String?
        while index + 4 <= count {
            guard raw[index] == 0xFF else {
                if instance != nil { problem = "the JPEG marker structure is broken" }
                break
            }
            let marker = raw[index + 1]
            if marker == 0xFF { index += 1; continue }  // fill byte
            if marker == 0x01 || (0xD0...0xD8).contains(marker) { index += 2; continue }
            if marker == 0xD9 || marker == 0xDA { break }  // end of image / start of scan: no more metadata
            let length = u16(raw, index + 2)
            let segmentEnd = index + 2 + length
            guard length >= 2, segmentEnd <= count else {
                if instance != nil { problem = "the file ends inside a metadata segment" }
                break
            }
            let body = index + 4
            if marker == 0xEB, length - 2 >= 16, raw[body] == 0x4A, raw[body + 1] == 0x50 {  // "JP"
                let en = u16(raw, body + 2)
                let sequence = u32(raw, body + 4)
                if let current = instance {
                    if en == current {
                        if sequence <= lastSequence {
                            problem = "an APP11 packet of the manifest store is repeated or out of order"
                        } else {
                            let skip = 8 + headerLength
                            if body + skip <= segmentEnd {
                                store += Array(raw[(body + skip)..<segmentEnd])
                                ranges.append(index..<segmentEnd)
                                lastSequence = sequence
                            }
                        }
                    }
                } else if let start = startsManifestStore(raw, at: body + 8, end: segmentEnd) {
                    instance = en
                    lastSequence = sequence
                    headerLength = start.headerLength
                    declared = start.declaredLength
                    store = Array(raw[(body + 8)..<segmentEnd])
                    ranges.append(index..<segmentEnd)
                }
            }
            index = segmentEnd
        }
        guard instance != nil else { return .none(.jpeg) }
        if store.count < declared {
            return .damaged(.jpeg, "The manifest store declares \(declared) bytes but the APP11 segments hold \(store.count)\(problem.map { "; \($0)" } ?? "").")
        }
        if declared > 0 && store.count > declared {
            store = Array(store[0..<declared])
        }
        return .found(C2PAEmbedding(format: .jpeg, store: store, fileRanges: ranges))
    }

    // MARK: PNG

    static func png(_ raw: UnsafeRawBufferPointer) -> C2PAExtraction {
        var index = 8
        while index + 12 <= raw.count {
            let length = u32(raw, index)
            let type = fourCC(raw, index + 4)
            let end = index + 12 + length
            guard length >= 0, end <= raw.count else { return .none(.png) }
            if type == "caBX" {
                let store = Array(raw[(index + 8)..<(index + 8 + length)])
                return .found(C2PAEmbedding(format: .png, store: store, fileRanges: [index..<end]))
            }
            if type == "IEND" { break }
            index = end
        }
        return .none(.png)
    }

    // MARK: ISO BMFF

    static func bmff(_ raw: UnsafeRawBufferPointer) -> C2PAExtraction {
        var index = 0
        let count = raw.count
        while index + 8 <= count {
            var size = u32(raw, index)
            let type = fourCC(raw, index + 4)
            var header = 8
            if size == 1 {
                guard index + 16 <= count else { break }
                let large = u64(raw, index + 8)
                guard large <= UInt64(count) else { break }
                size = Int(large)
                header = 16
            } else if size == 0 {
                size = count - index
            }
            guard size >= header, index + size <= count else { break }
            let end = index + size
            if type == "uuid", index + header + 16 <= end, Array(raw[(index + header)..<(index + header + 16)]) == bmffUUID {
                var position = index + header + 16 + 4  // usertype, then FullBox version and flags
                var purpose: [UInt8] = []
                while position < end, raw[position] != 0 {
                    purpose.append(raw[position])
                    position += 1
                }
                position += 1
                if String(bytes: purpose, encoding: .utf8) == "manifest" {
                    position += 8  // offset to the first auxiliary C2PA box, if any
                    guard position <= end else { return .damaged(.bmff, "The C2PA box is too short.") }
                    return .found(C2PAEmbedding(format: .bmff, store: Array(raw[position..<end]), fileRanges: [index..<end]))
                }
            }
            index = end
        }
        return .none(.bmff)
    }

    // MARK: TIFF / DNG

    static func tiff(_ raw: UnsafeRawBufferPointer) -> C2PAExtraction {
        let little = raw[0] == 0x49
        let ifd = u32(raw, 4, littleEndian: little)
        guard ifd + 2 <= raw.count else { return .none(.tiff) }
        let entries = u16(raw, ifd, littleEndian: little)
        for entry in 0..<entries {
            let at = ifd + 2 + entry * 12
            guard at + 12 <= raw.count else { break }
            guard u16(raw, at, littleEndian: little) == tiffTag else { continue }
            let type = u16(raw, at + 2, littleEndian: little)
            let length = u32(raw, at + 4, littleEndian: little)
            guard type == 1 || type == 7 else { return .damaged(.tiff, "The C2PA TIFF tag has an unexpected type.") }
            let offset = length <= 4 ? at + 8 : u32(raw, at + 8, littleEndian: little)
            guard offset + length <= raw.count else { return .damaged(.tiff, "The C2PA TIFF tag points past the end of the file.") }
            return .found(C2PAEmbedding(format: .tiff, store: Array(raw[offset..<(offset + length)]), fileRanges: [offset..<(offset + length)]))
        }
        return .none(.tiff)
    }
}

// MARK: - JUMBF

struct JUMBFContentBox: Equatable, Sendable {
    var type: String
    /// Contents (after the box header), in the store buffer.
    var payload: Range<Int>
}

struct JUMBFSuperBox: Equatable, Sendable {
    /// Whole box, in the store buffer.
    var range: Range<Int>
    var headerLength: Int
    var typeUUID: [UInt8]
    var label: String?
    var children: [JUMBFSuperBox]
    var contents: [JUMBFContentBox]

    /// The first four bytes of the type UUID as text ("c2pa", "c2ma", "c2cl", "c2cs", "c2as", "cbor", "json").
    var typeCode: String {
        String(bytes: typeUUID.prefix(4), encoding: .isoLatin1) ?? ""
    }

    /// What C2PA hashes for a hashed URI to a box: the superbox without its own header (the
    /// description box and all content boxes).
    var hashedRange: Range<Int> {
        (range.lowerBound + headerLength)..<range.upperBound
    }

    func child(labelled label: String) -> JUMBFSuperBox? {
        children.first { $0.label == label }
    }
}

enum JUMBFError: Error, Equatable {
    case truncated
    case notJUMBF(String)
    case tooDeep
}

enum JUMBFParser {
    static let maxDepth = 12

    static func parseStore(_ store: [UInt8]) throws -> JUMBFSuperBox {
        let top = try boxes(store, 0..<store.count)
        guard let first = top.first, first.type == "jumb" else { throw JUMBFError.notJUMBF("no JUMBF superbox") }
        let root = try superBox(store, first.range, headerLength: first.header, depth: 0)
        guard root.typeCode == "c2pa" else { throw JUMBFError.notJUMBF("not a C2PA manifest store") }
        return root
    }

    struct RawBox {
        var type: String
        var range: Range<Int>
        var header: Int
    }

    static func boxes(_ bytes: [UInt8], _ range: Range<Int>) throws -> [RawBox] {
        var result: [RawBox] = []
        var index = range.lowerBound
        while index < range.upperBound {
            guard index + 8 <= range.upperBound else { throw JUMBFError.truncated }
            var length = Int(bytes[index]) << 24 | Int(bytes[index + 1]) << 16 | Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            let type = String(bytes: bytes[(index + 4)..<(index + 8)], encoding: .isoLatin1) ?? ""
            var header = 8
            if length == 1 {
                guard index + 16 <= range.upperBound else { throw JUMBFError.truncated }
                var large: UInt64 = 0
                for byte in bytes[(index + 8)..<(index + 16)] { large = large << 8 | UInt64(byte) }
                guard large <= UInt64(range.upperBound - index) else { throw JUMBFError.truncated }
                length = Int(large)
                header = 16
            } else if length == 0 {
                length = range.upperBound - index
            }
            guard length >= header, index + length <= range.upperBound else { throw JUMBFError.truncated }
            result.append(RawBox(type: type, range: index..<(index + length), header: header))
            index += length
        }
        return result
    }

    static func superBox(_ bytes: [UInt8], _ range: Range<Int>, headerLength: Int, depth: Int) throws -> JUMBFSuperBox {
        guard depth <= maxDepth else { throw JUMBFError.tooDeep }
        let inner = try boxes(bytes, (range.lowerBound + headerLength)..<range.upperBound)
        guard let description = inner.first, description.type == "jumd" else { throw JUMBFError.notJUMBF("superbox without description box") }
        let start = description.range.lowerBound + description.header
        let end = description.range.upperBound
        guard start + 17 <= end else { throw JUMBFError.truncated }
        let uuid = Array(bytes[start..<(start + 16)])
        let toggles = bytes[start + 16]
        var label: String?
        if toggles & 0x02 != 0 {
            var position = start + 17
            var text: [UInt8] = []
            while position < end, bytes[position] != 0 {
                text.append(bytes[position])
                position += 1
            }
            label = String(bytes: text, encoding: .utf8)
        }
        var children: [JUMBFSuperBox] = []
        var contents: [JUMBFContentBox] = []
        for box in inner.dropFirst() {
            if box.type == "jumb" {
                children.append(try superBox(bytes, box.range, headerLength: box.header, depth: depth + 1))
            } else {
                contents.append(JUMBFContentBox(type: box.type, payload: (box.range.lowerBound + box.header)..<box.range.upperBound))
            }
        }
        return JUMBFSuperBox(range: range, headerLength: headerLength, typeUUID: uuid, label: label, children: children, contents: contents)
    }
}
