import Foundation

/// Little-endian helpers and hex formatting for the DJI protocol code. Pure, no I/O.
enum DJIBytes {
    static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        var value: UInt32 = 0
        for index in 0..<4 {
            value |= UInt32(bytes[offset + index]) << (8 * UInt32(index))
        }
        return value
    }

    static func i32(_ bytes: [UInt8], _ offset: Int) -> Int32? {
        u32(bytes, offset).map { Int32(bitPattern: $0) }
    }

    static func le16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8(value >> 8)]
    }

    static func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    /// "AA 1B 00 01 ..." with at most `limit` bytes shown and the total length when cut.
    static func hex(_ bytes: [UInt8], limit: Int = 96) -> String {
        let shown = bytes.prefix(max(0, limit)).map { String(format: "%02X", $0) }.joined(separator: " ")
        return bytes.count > limit ? shown + " ... (\(bytes.count) bytes)" : shown
    }

    static func hex(_ data: Data, limit: Int = 96) -> String {
        hex([UInt8](data), limit: limit)
    }

    /// Parses "aa 1b 00" / "AA1B00" (whitespace ignored). Nil for odd length or non-hex characters.
    static func bytes(hex text: String) -> [UInt8]? {
        let clean = text.filter { !$0.isWhitespace }
        guard clean.count % 2 == 0 else { return nil }
        var result: [UInt8] = []
        result.reserveCapacity(clean.count / 2)
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let byte = UInt8(clean[index..<next], radix: 16) else { return nil }
            result.append(byte)
            index = next
        }
        return result
    }

    /// Printable ASCII of `bytes` (stops at the first NUL), or nil if anything else is in it.
    static func ascii(_ bytes: [UInt8]) -> String? {
        let trimmed = Array(bytes.prefix { $0 != 0 })
        guard trimmed.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return nil }
        return String(decoding: trimmed, as: UTF8.self)
    }

    /// Masks all but the last two characters ("********ab"). Used so that a Wi-Fi password never
    /// appears in full in a debug log.
    static func mask(_ secret: String) -> String {
        guard secret.count > 2 else { return String(repeating: "*", count: secret.count) }
        return String(repeating: "*", count: secret.count - 2) + String(secret.suffix(2))
    }
}

/// CRCs used by DJI's two BLE protocols. All four are reflected (LSB first) with no final XOR.
///
/// - DUML (frames starting 0x55): CRC8 over the 3-byte header (init 0x77, reflected poly 0x8C) and
///   CRC16 over the whole frame but its last two bytes (init 0x3692, reflected poly 0x8408).
///   Parameters as documented by osmo-sync (docs/PROTOCOL.md section 1.1, MIT License).
/// - DJI R SDK (frames starting 0xAA): CRC16 over bytes 0-9 (init 0x3AA3, reflected poly 0xA001) and
///   CRC32 over everything before it (init 0x3AA3, reflected poly 0xEDB88320). Parameters from
///   DJI's R SDK protocol description and its demo; this code is the app's own.
enum DJICRC {
    static func crc8(_ bytes: [UInt8]) -> UInt8 {
        UInt8(truncatingIfNeeded: reflected(bytes[...], initial: 0x77, polynomial: 0x8C))
    }

    static func dumlCRC16(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        UInt16(truncatingIfNeeded: reflected(bytes, initial: 0x3692, polynomial: 0x8408))
    }

    static func rsdkCRC16(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        UInt16(truncatingIfNeeded: reflected(bytes, initial: 0x3AA3, polynomial: 0xA001))
    }

    static func rsdkCRC32(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        reflected(bytes, initial: 0x3AA3, polynomial: 0xEDB88320)
    }

    private static func reflected(_ bytes: ArraySlice<UInt8>, initial: UInt32, polynomial: UInt32) -> UInt32 {
        var crc = initial
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                if crc & 1 != 0 {
                    crc = (crc >> 1) ^ polynomial
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }
}
