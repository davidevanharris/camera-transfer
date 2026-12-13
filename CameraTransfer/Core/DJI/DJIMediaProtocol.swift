import Foundation

/// The DJI Mimo media path, reverse-engineered by the community: DUML frames over BLE for pairing,
/// wake and Wi-Fi credentials, then a UDP "datalink" to the camera for playback mode and the media
/// list. Sources: osmo-sync docs/PROTOCOL.md (MIT License, verified on an Osmo Action 5 Pro) and
/// Osmosis MEDIA_PROTOCOL.md (MIT License, lists the Osmo Action 6 as verified on hardware).
/// EXPERIMENTAL: a DJI firmware update can change any of this. Pure: no CoreBluetooth or Network.
enum DJIMediaBLE {
    /// Pairing token sent with SetPairingPIN; any value pairs (Osmosis section 22).
    static let pairingToken = "osmo"
    /// The well-known identifier other third-party clients send (Osmosis / dji-remote default).
    static let sharedIdentifier = "284ae5b8d76b3375a04a6417ad71bea3"

    // Message ids (the camera echoes them; fixed values as in osmo-sync).
    static let seqSession: UInt16 = 0x802B
    static let seqPair: UInt16 = 0x8092
    static let seqWake: UInt16 = 0x8053
    static let seqSSID: UInt16 = 0x8007
    static let seqPassword: UInt16 = 0x800E

    /// 0x00/0x2B [04 00] to 0xF0: opens the session (sent first, before pairing).
    static func sessionOpen() -> DUMLFrame {
        DUMLFrame(receiver: DUMLAddress.sessionF0, seq: seqSession, flags: DUMLFrame.flagRequest,
                  cmdSet: 0x00, cmdID: 0x2B, payload: [0x04, 0x00])
    }

    /// 0x00/0x2B [01 01] to 0xF0: keepalive, about once a second.
    static func keepalive() -> DUMLFrame {
        DUMLFrame(receiver: DUMLAddress.sessionF0, seq: seqSession, flags: DUMLFrame.flagRequest,
                  cmdSet: 0x00, cmdID: 0x2B, payload: [0x01, 0x01])
    }

    /// 0x07/0x45 SetPairingPIN: PackString(identifier) + PackString("osmo").
    static func setPairingPIN(identifier: String, seq: UInt16 = seqPair) -> DUMLFrame {
        DUMLFrame(receiver: DUMLAddress.wifi, seq: seq, flags: DUMLFrame.flagRequest, cmdSet: 0x07, cmdID: 0x45,
                  payload: DJIPackString.encode(identifier) + DJIPackString.encode(pairingToken))
    }

    /// 0x53/0x10 [00 00 00 00] to 0x1C: wakes the camera (some bodies answer e0 and wake anyway).
    static func wake() -> DUMLFrame {
        DUMLFrame(receiver: DUMLAddress.session1C, seq: seqWake, flags: DUMLFrame.flagRequest,
                  cmdSet: 0x53, cmdID: 0x10, payload: [0, 0, 0, 0])
    }

    /// 0x07/0x07 GetWifiSsid.
    static func getSSID() -> DUMLFrame {
        DUMLFrame(receiver: DUMLAddress.wifi, seq: seqSSID, flags: DUMLFrame.flagRequest, cmdSet: 0x07, cmdID: 0x07)
    }

    /// 0x07/0x0E GetWifiPassword.
    static func getPassword() -> DUMLFrame {
        DUMLFrame(receiver: DUMLAddress.wifi, seq: seqPassword, flags: DUMLFrame.flagRequest, cmdSet: 0x07, cmdID: 0x0E)
    }

    /// The app's device-info blob ("APP"), the answer to the camera's 0x00/0x81 request (62 bytes).
    static let appDeviceInfo: [UInt8] = {
        var bytes = [UInt8](repeating: 0, count: 62)
        bytes[1] = 0x41; bytes[2] = 0x50; bytes[3] = 0x50   // "APP"
        bytes[41] = 0x02
        bytes[50] = 0x02
        bytes[51] = 0x08
        return bytes
    }()

    /// The answer to a request the camera sends us (without answers it drops the link after ~6 s):
    /// the payload echoed, or the app device info for 0x00/0x81.
    static func answer(to request: DUMLFrame) -> DUMLFrame {
        let payload = (request.cmdSet == 0x00 && request.cmdID == 0x81) ? appDeviceInfo : request.payload
        return DUMLFrame.reply(to: request, payload: payload)
    }

    enum PairingReply: Equatable {
        case alreadyPaired
        case approvalRequired
        case other([UInt8])
    }

    /// 0x07/0x45 reply: `00 01` already paired, `00 02` confirm on the camera.
    static func parsePairingReply(_ payload: [UInt8]) -> PairingReply {
        guard payload.count >= 2 else { return .other(payload) }
        switch payload[1] {
        case 0x01: return .alreadyPaired
        case 0x02: return .approvalRequired
        default: return .other(payload)
        }
    }

    /// 0x07/0x07 and 0x07/0x0E replies: `[status][PackString]`.
    static func parseStatusString(_ payload: [UInt8]) -> String? {
        guard payload.count >= 2, let (text, _) = DJIPackString.decode(payload, at: 1), !text.isEmpty else { return nil }
        return text
    }
}

/// 0x0D/0x02 battery push (34 bytes, from the battery, about once a second on BLE and the datalink).
struct DJIBatteryPush: Equatable, Sendable {
    let percent: Int
    let millivolts: Int?
    let milliamps: Int?

    static func parse(_ payload: [UInt8]) -> DJIBatteryPush? {
        guard payload.count > 20 else { return nil }
        let percent = Int(payload[20])
        guard percent <= 100 else { return nil }
        return DJIBatteryPush(percent: percent,
                              millivolts: DJIBytes.u16(payload, 1).map(Int.init),
                              milliamps: DJIBytes.i32(payload, 5).map(Int.init))
    }
}

/// One store in the 0x02/0xDC storage push: total and free space in MiB.
struct DJIStorageInfo: Equatable, Sendable {
    let storeID: UInt8
    let state: UInt8
    let totalMiB: UInt32
    let freeMiB: UInt32

    /// Records of 18 bytes from offset 4; the count is at offset 2 (osmo-sync section 4.7).
    static func parse(_ payload: [UInt8]) -> [DJIStorageInfo] {
        guard payload.count >= 22 else { return [] }
        let count = min(Int(payload[2]), 4)
        var stores: [DJIStorageInfo] = []
        for index in 0..<count {
            let base = 4 + index * 18
            guard let total = DJIBytes.u32(payload, base + 2), let free = DJIBytes.u32(payload, base + 6) else { break }
            stores.append(DJIStorageInfo(storeID: payload[base], state: payload[base + 1], totalMiB: total, freeMiB: free))
        }
        return stores
    }
}

/// 0x02/0x80 camera state push: bit 30 of the u32 at offset 0 means "in playback mode".
enum DJIStatePush {
    static func inPlayback(_ payload: [UInt8]) -> Bool? {
        DJIBytes.u32(payload, 0).map { $0 & 0x4000_0000 != 0 }
    }
}

/// UDP datalink packet layer: `[8B udp header][12B routing header][DUML frame]`.
enum DJIDatalinkPacket {
    static let port: UInt16 = 9004
    static let pokePort: UInt16 = 7001

    static let typeHandshake: UInt8 = 0x00
    static let typeTelemetry: UInt8 = 0x01
    static let typeVideo: UInt8 = 0x02
    static let typeReply: UInt8 = 0x03
    static let typeAck: UInt8 = 0x04
    static let typeCommand: UInt8 = 0x05

    /// `[u16 0x8000 | total length][u16 session][u16 seq][u8 type][u8 XOR of bytes 0-6]`.
    static func udpHeader(type: UInt8, payloadLength: Int, session: UInt16, seq: UInt16) -> [UInt8] {
        let word = UInt16(0x8000) | UInt16((8 + payloadLength) & 0x3FFF)
        var header = DJIBytes.le16(word) + DJIBytes.le16(session) + DJIBytes.le16(seq) + [type]
        header.append(header.reduce(0, ^))
        return header
    }

    /// `[ackSeq = seq - 8][seq] 00 00 00 00 [counter] 01 00 00`.
    static func routingHeader(seq: UInt16, counter: UInt8) -> [UInt8] {
        DJIBytes.le16(seq &- 8) + DJIBytes.le16(seq) + [0, 0, 0, 0, counter, 0x01, 0x00, 0x00]
    }

    /// The 40-byte handshake payload: our base, window 100, MTU 1472, the rest as DJI Mimo sends it.
    static func handshakePayload(base: UInt16) -> [UInt8] {
        let tail = DJIBytes.bytes(hex: "64006400c005140000640000019001c005140000640014006400c00514000064000101040102") ?? []
        return DJIBytes.le16(base) + tail
    }

    static func packetType(_ datagram: [UInt8]) -> UInt8? {
        datagram.count >= 8 ? datagram[6] : nil
    }
}

/// Sequencing state of one datalink session (osmo-sync section 4.3; Osmosis "Datalink transport").
/// The camera silently drops commands outside its receive window, so every send goes through here.
struct DJIDatalinkSequencer: Equatable, Sendable {
    let session: UInt16
    let base: UInt16
    private(set) var seq: UInt16 = 0
    private(set) var dumlSeq: UInt16 = 0xA000
    private(set) var counter: UInt8 = 0
    /// bytes 8-9 of the camera's first packet after the handshake.
    private(set) var channel: UInt16?
    /// bytes 8-9 of the camera's latest packet (logged; it drifts once video flows).
    private(set) var latestChannel: UInt16?
    private(set) var videoCursor: UInt16 = 0
    private(set) var downloadCursor: UInt16 = 0

    init(session: UInt16, base: UInt16) {
        self.session = session
        self.base = base
    }

    /// Random session (0x1000...0xFFFD) and 8-aligned base (0x1000...0xF000), new per connect.
    static func random<G: RandomNumberGenerator>(using generator: inout G) -> DJIDatalinkSequencer {
        let session = UInt16.random(in: 0x1000...0xFFFD, using: &generator)
        let base = UInt16.random(in: 0x1000...0xF000, using: &generator) & 0xFFF8
        return DJIDatalinkSequencer(session: session, base: base)
    }

    /// A handshake packet; advances seq by 8.
    mutating func handshakePacket() -> [UInt8] {
        let payload = DJIDatalinkPacket.handshakePayload(base: base)
        let packet = DJIDatalinkPacket.udpHeader(type: DJIDatalinkPacket.typeHandshake, payloadLength: payload.count,
                                                 session: session, seq: seq) + payload
        seq = seq &+ 8
        return packet
    }

    /// Remembers what the camera sent: its channel and window cursors.
    mutating func observe(_ datagram: [UInt8]) {
        guard datagram.count >= 10 else { return }
        let value = UInt16(datagram[8]) | UInt16(datagram[9]) << 8
        if value != 0 {
            latestChannel = value
        }
        if datagram.count == 34, datagram[6] == DJIDatalinkPacket.typeTelemetry {
            videoCursor = UInt16(datagram[10]) | UInt16(datagram[11]) << 8
            downloadCursor = UInt16(datagram[18]) | UInt16(datagram[19]) << 8
        }
    }

    /// Starts our command sequence at the camera's channel + 8.
    mutating func adoptChannel(_ value: UInt16) {
        channel = value
        seq = value &+ 8
    }

    /// A command packet carrying a DUML frame from the app; advances seq by 8 and the DUML seq by 1.
    mutating func commandPacket(receiver: UInt8, flags: UInt8, cmdSet: UInt8, cmdID: UInt8,
                                payload: [UInt8]) -> (packet: [UInt8], frame: DUMLFrame) {
        counter = counter &+ 1
        let frame = DUMLFrame(sender: DUMLAddress.app, receiver: receiver, seq: dumlSeq, flags: flags,
                              cmdSet: cmdSet, cmdID: cmdID, payload: payload)
        dumlSeq = dumlSeq &+ 1
        let body = DJIDatalinkPacket.routingHeader(seq: seq, counter: counter) + frame.encode()
        let packet = DJIDatalinkPacket.udpHeader(type: DJIDatalinkPacket.typeCommand, payloadLength: body.count,
                                                 session: session, seq: seq) + body
        seq = seq &+ 8
        return (packet, frame)
    }

    /// The window ACK (type 0x04, seq 0, does not advance seq): video, download and control windows.
    /// Echoing the camera's download cursor keeps the media list from being cut off halfway.
    func ackPacket() -> [UInt8] {
        func group(_ value: UInt16) -> [UInt8] {
            DJIBytes.le16(value) + DJIBytes.le16(value) + [0, 0, 0, 0]
        }
        let payload = group(videoCursor) + group(downloadCursor) + group(base) + [0, 0]
        return DJIDatalinkPacket.udpHeader(type: DJIDatalinkPacket.typeAck, payloadLength: payload.count,
                                           session: session, seq: 0) + payload
    }
}

/// Registration and playback commands on the datalink.
enum DJIDatalinkCommands {
    /// 0x00/0x81 device info to 0x48, flags 0x80.
    static let deviceInfo = DJIMediaBLE.appDeviceInfo
    /// 0x00/0x88 presence ("APP") to 0x28, flags 0x40 (also the ~1.5 s beat that holds playback).
    static let presence: [UInt8] = [0x17, 0x00, 0x46, 0x23, 0x7C, 0x41, 0x50, 0x50, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02]
    /// 0x03/0xDA init to the gimbal (0x03).
    static let gimbalInit: [UInt8] = [0x05, 0xFF, 0xFF, 0xFF, 0xFF]
    /// 0x02/0x0C to the camera: enter / leave playback.
    static let enterPlayback: [UInt8] = [0x01, 0x01, 0x00, 0x01]
    static let leavePlayback: [UInt8] = [0x01, 0x01, 0x00, 0x00]
}

/// Which of the camera's two stores (osmo-sync section 5.6; Osmosis "Two stores").
enum DJIStore: Int, CaseIterable, Sendable {
    case sd = 0
    case internalStorage = 1

    /// Request counter at byte 4 of the list query, echoed by the camera in every reply chunk.
    var counter: UInt16 { UInt16(rawValue + 1) }
    /// Cursor that asks for the newest page of this store.
    var newestCursor: UInt32 { self == .sd ? 0x0000_0001 : 0x4000_0001 }
    /// `storage=` value of the HTTP API (DJI FileLocation).
    var httpIndex: Int { rawValue }
    /// Storage name used in `RemotePhoto` (matches `CameraStorage.displayName`).
    var storageName: String { self == .sd ? "sd1" : "in" }
    var label: String { self == .sd ? "SD card" : "internal storage" }

    init?(storageName: String) {
        switch storageName {
        case "sd1": self = .sd
        case "in": self = .internalStorage
        default: return nil
        }
    }

    init?(counter: UInt16) {
        self.init(rawValue: Int(counter) - 1)
    }
}

/// Media list commands (0x00/0x26 to the camera) and replies (0x00/0x27 chunks).
enum DJIListCommands {
    static let pageSize = 45

    /// 42-byte list query: counter at 4, cursor at 10-13, page size at 14.
    static func query(counter: UInt16, cursor: UInt32, pageSize: Int = pageSize) -> [UInt8] {
        var bytes = DJIBytes.bytes(hex: "4a002a10010000000000010000002d000d0100ffffffffffffffff000100000000000000000000000000") ?? []
        bytes.replaceSubrange(4..<6, with: DJIBytes.le16(counter))
        bytes.replaceSubrange(10..<14, with: DJIBytes.le32(cursor))
        bytes[14] = UInt8(clamping: pageSize)
        return bytes
    }

    /// Release of a transfer, sent once its answer is in: `4a 04 0e 10 <ctr> 00000000 01000000`.
    static func release(counter: UInt16) -> [UInt8] {
        [0x4A, 0x04, 0x0E, 0x10] + DJIBytes.le16(counter) + [0, 0, 0, 0, 0x01, 0, 0, 0]
    }

    /// Proceed, answering a state frame that came before any data: `4a 02 0f 10 <ctr> 00000000 0000000000`.
    static func proceed(counter: UInt16) -> [UInt8] {
        [0x4A, 0x02, 0x0F, 0x10] + DJIBytes.le16(counter) + [0, 0, 0, 0, 0, 0, 0, 0, 0]
    }

    /// One 0x00/0x27 frame: `[4A][subtype][u16 length|0x1000 last][u16 counter][u16 chunk seq][2]` + data.
    struct Chunk: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case start, data, state, other(UInt8) }
        let kind: Kind
        let counter: UInt16
        let isLast: Bool
        let data: [UInt8]

        static func parse(_ payload: [UInt8]) -> Chunk? {
            guard payload.count >= 10, payload[0] == 0x4A,
                  let lengthWord = DJIBytes.u16(payload, 2), let counter = DJIBytes.u16(payload, 4) else { return nil }
            let kind: Kind
            switch payload[1] {
            case 0x04: kind = .start
            case 0x01: kind = .data
            case 0x03: kind = .state
            default: kind = .other(payload[1])
            }
            return Chunk(kind: kind, counter: counter, isLast: lengthWord & 0x1000 != 0,
                         data: kind == .data ? Array(payload[10...]) : [])
        }
    }
}

/// How far the answer to one list query has come (osmo-sync section 5.3; Osmosis issue notes).
struct DJIListAnswer: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// Nothing under this counter yet.
        case silent
        /// Only state frames: answer with proceed, then wait.
        case waiting
        /// A start frame and no data: the store has nothing (or is not mounted yet).
        case empty
        /// Data chunks, the last one not in yet.
        case streaming
        /// The chunk flagged last arrived, or every record the header declares.
        case done
    }

    var startFrames = 0
    var stateFrames = 0
    var dataChunks = 0
    var sawLast = false
    var bytes: [UInt8] = []
    /// First byte of the camera's 0x00/0x26 answer to the query (00 accepted, D8 not ready).
    var queryReply: UInt8?

    mutating func absorb(_ chunk: DJIListCommands.Chunk) {
        switch chunk.kind {
        case .start: startFrames += 1
        case .state: stateFrames += 1
        case .data:
            dataChunks += 1
            bytes.append(contentsOf: chunk.data)
            if chunk.isLast { sawLast = true }
        case .other: break
        }
    }

    var phase: Phase {
        if dataChunks > 0 {
            if sawLast { return .done }
            if let declared = DJIManifest.declaredCount(bytes), declared > 0,
               DJIManifest.countMediaPaths(bytes) >= declared {
                return .done
            }
            return .streaming
        }
        if stateFrames > 0 { return .waiting }
        if startFrames > 0 { return .empty }
        return .silent
    }
}
