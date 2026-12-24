import Foundation

/// Node addresses in DUML frames: `(id << 5) | type`. Values as documented by osmo-sync
/// (docs/PROTOCOL.md section 1) and Osmosis (MEDIA_PROTOCOL.md), both MIT License.
enum DUMLAddress {
    static let app: UInt8 = 0x02
    static let camera: UInt8 = 0x01
    static let gimbal: UInt8 = 0x03
    static let battery: UInt8 = 0x05
    static let wifi: UInt8 = 0x07
    /// DM368, id 1 (registration / presence).
    static let dm368Register: UInt8 = 0x28
    /// DM368, id 2 (device info).
    static let dm368Info: UInt8 = 0x48
    /// Session endpoint, type 0x10 id 7 (session open / keepalive).
    static let sessionF0: UInt8 = 0xF0
    /// Session endpoint, type 0x1C id 0 (wake).
    static let session1C: UInt8 = 0x1C
}

/// DJI's DUML frame (SOF 0x55), used by DJI Mimo over BLE (FFF5/FFF4) and on the camera's UDP
/// datalink. Layout (osmo-sync docs/PROTOCOL.md section 1, MIT License):
///
///     0  0x55
///     1  u16-LE: bits 0-9 total length (13 + payload), bits 10-15 version (1)
///     3  CRC8 over bytes 0-2
///     4  sender, 5 receiver
///     6  u16-LE sequence / message id (echoed by the camera)
///     8  flags = cmd_type << 5 (0x40 request, 0xC0 response, 0x00 push, 0x80 cmd_type 4)
///     9  command set, 10 command id, 11.. payload, then CRC16-LE over everything before it
struct DUMLFrame: Equatable, Sendable {
    static let sof: UInt8 = 0x55
    static let overhead = 13
    static let maxLength = 1023

    static let flagRequest: UInt8 = 0x40
    static let flagResponse: UInt8 = 0xC0
    static let flagPush: UInt8 = 0x00
    static let flagType4: UInt8 = 0x80

    var sender: UInt8 = DUMLAddress.app
    var receiver: UInt8
    var seq: UInt16
    var flags: UInt8
    var cmdSet: UInt8
    var cmdID: UInt8
    var payload: [UInt8] = []

    /// A reply (bit 7 set), as the camera sends in answer to a request.
    var isReply: Bool { flags & 0x80 != 0 }
    /// A request from the camera that must be answered (osmo-sync section 2.4).
    var isRequest: Bool { flags == DUMLFrame.flagRequest }

    var command: String { String(format: "%02X/%02X", cmdSet, cmdID) }

    func encode() -> [UInt8] {
        let length = DUMLFrame.overhead + payload.count
        precondition(length <= DUMLFrame.maxLength, "DUML frame too long")
        var bytes: [UInt8] = [DUMLFrame.sof, UInt8(length & 0xFF), UInt8((length >> 8) & 0x03) | (1 << 2)]
        bytes.append(DJICRC.crc8(bytes))
        bytes.append(sender)
        bytes.append(receiver)
        bytes.append(contentsOf: DJIBytes.le16(seq))
        bytes.append(flags)
        bytes.append(cmdSet)
        bytes.append(cmdID)
        bytes.append(contentsOf: payload)
        bytes.append(contentsOf: DJIBytes.le16(DJICRC.dumlCRC16(bytes[...])))
        return bytes
    }

    /// Length announced by a header at `offset`, if the 4 header bytes are valid (SOF, version 1, CRC8).
    static func headerLength(_ bytes: [UInt8], at offset: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - 4, bytes[offset] == sof else { return nil }
        let raw = Int(bytes[offset + 1]) | Int(bytes[offset + 2]) << 8
        let length = raw & 0x3FF
        let version = raw >> 10
        guard version == 1, length >= overhead else { return nil }
        guard DJICRC.crc8(Array(bytes[offset..<offset + 3])) == bytes[offset + 3] else { return nil }
        return length
    }

    /// Decodes a complete frame at `offset` (both CRCs checked).
    static func decode(_ bytes: [UInt8], at offset: Int = 0) -> DUMLFrame? {
        guard let length = headerLength(bytes, at: offset), offset + length <= bytes.count else { return nil }
        let end = offset + length
        let crc = UInt16(bytes[end - 2]) | UInt16(bytes[end - 1]) << 8
        guard DJICRC.dumlCRC16(bytes[offset..<end - 2]) == crc else { return nil }
        return DUMLFrame(sender: bytes[offset + 4],
                         receiver: bytes[offset + 5],
                         seq: UInt16(bytes[offset + 6]) | UInt16(bytes[offset + 7]) << 8,
                         flags: bytes[offset + 8],
                         cmdSet: bytes[offset + 9],
                         cmdID: bytes[offset + 10],
                         payload: Array(bytes[offset + 11..<end - 2]))
    }

    /// Every CRC-valid frame in `raw` (a UDP datagram, or a reassembled stream), in order. A frame
    /// found is skipped whole, so bytes inside its payload are never read as another frame.
    static func scan(_ raw: [UInt8]) -> [DUMLFrame] {
        var frames: [DUMLFrame] = []
        var index = 0
        while index + overhead <= raw.count {
            if raw[index] == sof, let length = headerLength(raw, at: index), index + length <= raw.count,
               let frame = decode(raw, at: index) {
                frames.append(frame)
                index += length
            } else {
                index += 1
            }
        }
        return frames
    }

    /// A reply to `request` (sender/receiver swapped, same message id, flags 0xC0) with `payload`.
    static func reply(to request: DUMLFrame, payload: [UInt8]) -> DUMLFrame {
        DUMLFrame(sender: request.receiver, receiver: request.sender, seq: request.seq,
                  flags: flagResponse, cmdSet: request.cmdSet, cmdID: request.cmdID, payload: payload)
    }
}

/// DJI string field: `[length u8][UTF-8]`.
enum DJIPackString {
    static func encode(_ text: String) -> [UInt8] {
        let bytes = Array(text.utf8.prefix(255))
        return [UInt8(bytes.count)] + bytes
    }

    /// Reads one PackString at `offset`; returns the text and the offset after it.
    static func decode(_ bytes: [UInt8], at offset: Int) -> (String, Int)? {
        guard offset >= 0, offset < bytes.count else { return nil }
        let length = Int(bytes[offset])
        guard offset + 1 + length <= bytes.count else { return nil }
        let text = String(decoding: bytes[(offset + 1)..<(offset + 1 + length)], as: UTF8.self)
        return (text, offset + 1 + length)
    }
}

/// DJI R SDK frame (SOF 0xAA), DJI's documented remote-control protocol (Osmo-GPS-Controller-Demo,
/// docs/protocol.md). Layout:
///
///     0  0xAA
///     1  u16-LE: bits 0-9 total length (18 + payload), bits 10-15 version (0)
///     3  cmd_type: bits 0-4 response type, bit 5 frame type (1 = response)
///     4  encryption (0), 5-7 reserved
///     8  u16-LE sequence (a response carries the request's)
///     10 u16-LE CRC16 over bytes 0-9
///     12 command set, 13 command id, 14.. payload, then u32-LE CRC32 over everything before it
struct RSDKFrame: Equatable, Sendable {
    static let sof: UInt8 = 0xAA
    static let overhead = 18
    static let maxLength = 1023

    static let noResponse: UInt8 = 0x00
    static let responseOptional: UInt8 = 0x01
    static let waitResult: UInt8 = 0x02
    static let ackNoResponse: UInt8 = 0x20

    var cmdType: UInt8
    var seq: UInt16
    var cmdSet: UInt8
    var cmdID: UInt8
    var payload: [UInt8] = []

    var isResponse: Bool { cmdType & 0x20 != 0 }
    var command: String { String(format: "%02X/%02X", cmdSet, cmdID) }

    func encode() -> [UInt8] {
        let length = RSDKFrame.overhead + payload.count
        precondition(length <= RSDKFrame.maxLength, "R SDK frame too long")
        var bytes: [UInt8] = [RSDKFrame.sof, UInt8(length & 0xFF), UInt8((length >> 8) & 0x03)]
        bytes.append(cmdType)
        bytes.append(0)                     // no encryption
        bytes.append(contentsOf: [0, 0, 0]) // reserved
        bytes.append(contentsOf: DJIBytes.le16(seq))
        bytes.append(contentsOf: DJIBytes.le16(DJICRC.rsdkCRC16(bytes[...])))
        bytes.append(cmdSet)
        bytes.append(cmdID)
        bytes.append(contentsOf: payload)
        bytes.append(contentsOf: DJIBytes.le32(DJICRC.rsdkCRC32(bytes[...])))
        return bytes
    }

    /// Length announced by a header at `offset`, if its 12 header bytes are valid (version 0, CRC16).
    static func headerLength(_ bytes: [UInt8], at offset: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - 12, bytes[offset] == sof else { return nil }
        let raw = Int(bytes[offset + 1]) | Int(bytes[offset + 2]) << 8
        let length = raw & 0x3FF
        guard raw >> 10 == 0, length >= overhead else { return nil }
        let crc = UInt16(bytes[offset + 10]) | UInt16(bytes[offset + 11]) << 8
        guard DJICRC.rsdkCRC16(bytes[offset..<offset + 10]) == crc else { return nil }
        return length
    }

    static func decode(_ bytes: [UInt8], at offset: Int = 0) -> RSDKFrame? {
        guard let length = headerLength(bytes, at: offset), offset + length <= bytes.count else { return nil }
        let end = offset + length
        guard let crc = DJIBytes.u32(bytes, end - 4), DJICRC.rsdkCRC32(bytes[offset..<end - 4]) == crc else { return nil }
        return RSDKFrame(cmdType: bytes[offset + 3],
                         seq: UInt16(bytes[offset + 8]) | UInt16(bytes[offset + 9]) << 8,
                         cmdSet: bytes[offset + 12],
                         cmdID: bytes[offset + 13],
                         payload: Array(bytes[offset + 14..<end - 4]))
    }
}

/// A frame received over BLE: the camera speaks R SDK (0xAA) and DUML (0x55) on the same characteristic.
enum DJIIncomingFrame: Equatable, Sendable {
    case rsdk(RSDKFrame)
    case duml(DUMLFrame)
}

/// Reassembles frames from BLE notifications. A frame may span several notifications and several
/// frames may share one; anything that is not a CRC-valid frame start is skipped byte by byte.
struct DJIFrameStream {
    private(set) var buffer: [UInt8] = []
    /// Bytes skipped as garbage since the last reset (logged by the caller).
    private(set) var skippedBytes = 0
    var maxBuffer = 4096

    mutating func reset() {
        buffer = []
        skippedBytes = 0
    }

    mutating func append(_ bytes: [UInt8]) -> [DJIIncomingFrame] {
        buffer.append(contentsOf: bytes)
        var frames: [DJIIncomingFrame] = []
        var start = 0
        scanning: while start < buffer.count {
            let byte = buffer[start]
            if byte == RSDKFrame.sof {
                if buffer.count - start < 12 { break scanning }    // header not complete yet
                if let length = RSDKFrame.headerLength(buffer, at: start) {
                    if buffer.count - start < length { break scanning }
                    if let frame = RSDKFrame.decode(buffer, at: start) {
                        frames.append(.rsdk(frame))
                        start += length
                        continue
                    }
                }
            } else if byte == DUMLFrame.sof {
                if buffer.count - start < 4 { break scanning }
                if let length = DUMLFrame.headerLength(buffer, at: start) {
                    if buffer.count - start < length { break scanning }
                    if let frame = DUMLFrame.decode(buffer, at: start) {
                        frames.append(.duml(frame))
                        start += length
                        continue
                    }
                }
            }
            start += 1
            skippedBytes += 1
        }
        if start > 0 {
            buffer.removeFirst(min(start, buffer.count))
        }
        if buffer.count > maxBuffer {
            // A header that never completes: drop it rather than grow forever.
            skippedBytes += buffer.count
            buffer = []
        }
        return frames
    }
}
