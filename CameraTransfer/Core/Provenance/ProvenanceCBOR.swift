import Foundation

// Minimal CBOR (RFC 8949) decoder and encoder for reading C2PA claims, assertions and COSE signatures.
// Pure Swift, no dependencies. The decoder is defensive: lengths are checked against the remaining
// bytes before anything is allocated, and nesting is limited, so hostile files cannot exhaust memory.

/// One key/value pair of a CBOR map, in file order.
struct CBORPair: Equatable, Sendable {
    var key: CBORValue
    var value: CBORValue
}

indirect enum CBORValue: Equatable, Sendable {
    case unsigned(UInt64)
    /// A negative integer: the value is -1 - n.
    case negative(UInt64)
    case bytes(Data)
    case text(String)
    case array([CBORValue])
    case map([CBORPair])
    case tagged(UInt64, CBORValue)
    case bool(Bool)
    case null
    case undefined
    case float(Double)
    case simple(UInt8)

    /// The value with any tags removed.
    var untagged: CBORValue {
        if case .tagged(_, let inner) = self { return inner.untagged }
        return self
    }

    var text: String? {
        if case .text(let value) = untagged { return value }
        return nil
    }

    var bytes: Data? {
        if case .bytes(let value) = untagged { return value }
        return nil
    }

    var array: [CBORValue]? {
        if case .array(let value) = untagged { return value }
        return nil
    }

    var pairs: [CBORPair]? {
        if case .map(let value) = untagged { return value }
        return nil
    }

    var int: Int64? {
        switch untagged {
        case .unsigned(let value):
            return value <= UInt64(Int64.max) ? Int64(value) : nil
        case .negative(let value):
            return value < UInt64(Int64.max) ? -1 - Int64(value) : nil
        default:
            return nil
        }
    }

    var bool: Bool? {
        if case .bool(let value) = untagged { return value }
        return nil
    }

    var isNull: Bool {
        if case .null = untagged { return true }
        return false
    }

    /// Map lookup by text key.
    subscript(key: String) -> CBORValue? {
        pairs?.first { $0.key.text == key }?.value
    }

    /// Map lookup by integer key (COSE header labels).
    subscript(intKey key: Int64) -> CBORValue? {
        pairs?.first { $0.key.int == key }?.value
    }
}

enum CBORError: Error, Equatable {
    case truncated
    case invalid(String)
    case tooDeep
    case trailingBytes
}

struct CBORDecoder {
    static let maxDepth = 48

    private let bytes: [UInt8]
    private(set) var offset = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// Decodes exactly one item; with `allowTrailing` false, leftover bytes are an error.
    static func decode(_ data: Data, allowTrailing: Bool = false) throws -> CBORValue {
        try decode([UInt8](data), allowTrailing: allowTrailing)
    }

    static func decode(_ bytes: [UInt8], allowTrailing: Bool = false) throws -> CBORValue {
        var decoder = CBORDecoder(bytes: bytes)
        let value = try decoder.decodeItem(depth: 0)
        if !allowTrailing && decoder.offset != bytes.count {
            throw CBORError.trailingBytes
        }
        return value
    }

    var remaining: Int { bytes.count - offset }

    private mutating func readByte() throws -> UInt8 {
        guard offset < bytes.count else { throw CBORError.truncated }
        let byte = bytes[offset]
        offset += 1
        return byte
    }

    private mutating func readBytes(_ count: Int) throws -> [UInt8] {
        guard count >= 0, count <= remaining else { throw CBORError.truncated }
        let slice = Array(bytes[offset..<(offset + count)])
        offset += count
        return slice
    }

    private mutating func readUInt(_ size: Int) throws -> UInt64 {
        var value: UInt64 = 0
        for byte in try readBytes(size) {
            value = (value << 8) | UInt64(byte)
        }
        return value
    }

    /// The argument of an initial byte (additional information 0...27). 31 (indefinite) returns nil.
    private mutating func argument(_ info: UInt8) throws -> UInt64? {
        switch info {
        case 0...23: return UInt64(info)
        case 24: return try readUInt(1)
        case 25: return try readUInt(2)
        case 26: return try readUInt(4)
        case 27: return try readUInt(8)
        case 31: return nil
        default: throw CBORError.invalid("reserved additional information \(info)")
        }
    }

    private func checkedCount(_ value: UInt64, minimumBytesEach: Int) throws -> Int {
        guard value <= UInt64(Int.max / max(minimumBytesEach, 1)) else { throw CBORError.truncated }
        let count = Int(value)
        guard count * minimumBytesEach <= remaining else { throw CBORError.truncated }
        return count
    }

    private mutating func isBreak() -> Bool {
        if offset < bytes.count && bytes[offset] == 0xFF {
            offset += 1
            return true
        }
        return false
    }

    mutating func decodeItem(depth: Int) throws -> CBORValue {
        guard depth <= CBORDecoder.maxDepth else { throw CBORError.tooDeep }
        let initial = try readByte()
        let major = initial >> 5
        let info = initial & 0x1F
        switch major {
        case 0:
            guard let value = try argument(info) else { throw CBORError.invalid("indefinite integer") }
            return .unsigned(value)
        case 1:
            guard let value = try argument(info) else { throw CBORError.invalid("indefinite integer") }
            return .negative(value)
        case 2, 3:
            var collected: [UInt8] = []
            if let length = try argument(info) {
                collected = try readBytes(try checkedCount(length, minimumBytesEach: 1))
            } else {
                // Indefinite length: definite chunks of the same major type until a break.
                while !isBreak() {
                    let chunkHead = try readByte()
                    guard chunkHead >> 5 == major, let length = try argument(chunkHead & 0x1F) else {
                        throw CBORError.invalid("bad chunk in indefinite string")
                    }
                    collected += try readBytes(try checkedCount(length, minimumBytesEach: 1))
                }
            }
            if major == 2 { return .bytes(Data(collected)) }
            guard let string = String(bytes: collected, encoding: .utf8) else { throw CBORError.invalid("text is not UTF-8") }
            return .text(string)
        case 4:
            var items: [CBORValue] = []
            if let length = try argument(info) {
                let count = try checkedCount(length, minimumBytesEach: 1)
                items.reserveCapacity(count)
                for _ in 0..<count { items.append(try decodeItem(depth: depth + 1)) }
            } else {
                while !isBreak() { items.append(try decodeItem(depth: depth + 1)) }
            }
            return .array(items)
        case 5:
            var pairs: [CBORPair] = []
            if let length = try argument(info) {
                let count = try checkedCount(length, minimumBytesEach: 2)
                pairs.reserveCapacity(count)
                for _ in 0..<count {
                    let key = try decodeItem(depth: depth + 1)
                    let value = try decodeItem(depth: depth + 1)
                    pairs.append(CBORPair(key: key, value: value))
                }
            } else {
                while !isBreak() {
                    let key = try decodeItem(depth: depth + 1)
                    let value = try decodeItem(depth: depth + 1)
                    pairs.append(CBORPair(key: key, value: value))
                }
            }
            return .map(pairs)
        case 6:
            guard let tag = try argument(info) else { throw CBORError.invalid("indefinite tag") }
            return .tagged(tag, try decodeItem(depth: depth + 1))
        default:
            switch info {
            case 20: return .bool(false)
            case 21: return .bool(true)
            case 22: return .null
            case 23: return .undefined
            case 24: return .simple(try readByte())
            case 25: return .float(CBORDecoder.halfToDouble(UInt16(try readUInt(2))))
            case 26: return .float(Double(Float(bitPattern: UInt32(try readUInt(4)))))
            case 27: return .float(Double(bitPattern: try readUInt(8)))
            case 31: throw CBORError.invalid("unexpected break")
            default:
                if info < 20 { return .simple(info) }
                throw CBORError.invalid("reserved simple value")
            }
        }
    }

    static func halfToDouble(_ half: UInt16) -> Double {
        let sign: Double = (half & 0x8000) != 0 ? -1 : 1
        let exponent = Int((half >> 10) & 0x1F)
        let fraction = Double(half & 0x3FF)
        if exponent == 0 {
            return sign * fraction * pow(2, -24)
        }
        if exponent == 31 {
            return fraction == 0 ? sign * Double.infinity : Double.nan
        }
        return sign * (1 + fraction / 1024) * pow(2, Double(exponent - 15))
    }
}

/// Deterministic encoder (shortest lengths, map pairs in the given order). Used to build the COSE
/// Sig_structure and, in tests, synthetic manifests.
enum CBOREncoder {
    static func encode(_ value: CBORValue) -> Data {
        var out: [UInt8] = []
        append(value, to: &out)
        return Data(out)
    }

    private static func head(_ major: UInt8, _ value: UInt64, to out: inout [UInt8]) {
        let base = major << 5
        switch value {
        case 0...23:
            out.append(base | UInt8(value))
        case 24...0xFF:
            out.append(base | 24)
            out.append(UInt8(value))
        case 0x100...0xFFFF:
            out.append(base | 25)
            out += [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
        case 0x10000...0xFFFF_FFFF:
            out.append(base | 26)
            out += (0..<4).reversed().map { UInt8(value >> (UInt64($0) * 8) & 0xFF) }
        default:
            out.append(base | 27)
            out += (0..<8).reversed().map { UInt8(value >> (UInt64($0) * 8) & 0xFF) }
        }
    }

    private static func append(_ value: CBORValue, to out: inout [UInt8]) {
        switch value {
        case .unsigned(let number):
            head(0, number, to: &out)
        case .negative(let number):
            head(1, number, to: &out)
        case .bytes(let data):
            head(2, UInt64(data.count), to: &out)
            out += [UInt8](data)
        case .text(let string):
            let utf8 = [UInt8](string.utf8)
            head(3, UInt64(utf8.count), to: &out)
            out += utf8
        case .array(let items):
            head(4, UInt64(items.count), to: &out)
            for item in items { append(item, to: &out) }
        case .map(let pairs):
            head(5, UInt64(pairs.count), to: &out)
            for pair in pairs {
                append(pair.key, to: &out)
                append(pair.value, to: &out)
            }
        case .tagged(let tag, let inner):
            head(6, tag, to: &out)
            append(inner, to: &out)
        case .bool(let flag):
            out.append(flag ? 0xF5 : 0xF4)
        case .null:
            out.append(0xF6)
        case .undefined:
            out.append(0xF7)
        case .simple(let simple):
            if simple < 24 {
                out.append(0xE0 | simple)
            } else {
                out += [0xF8, simple]
            }
        case .float(let double):
            out.append(0xFB)
            let bits = double.bitPattern
            out += (0..<8).reversed().map { UInt8(bits >> (UInt64($0) * 8) & 0xFF) }
        }
    }
}

extension CBORValue {
    /// Convenience for building integers (COSE labels and algorithm identifiers are negative).
    static func integer(_ value: Int64) -> CBORValue {
        value >= 0 ? .unsigned(UInt64(value)) : .negative(UInt64(-1 - value))
    }
}
