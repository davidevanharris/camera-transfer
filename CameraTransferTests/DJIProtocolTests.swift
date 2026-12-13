import XCTest
@testable import CameraTransfer

/// Byte-level tests of the DJI protocols. Expected frames are captures and examples published by
/// osmo-sync (docs/PROTOCOL.md, internal/duml/testdata/frames.txt) and Osmosis (MEDIA_PROTOCOL.md,
/// RsdkProtocolTest), both MIT License; see THIRD-PARTY-NOTICES.md.
final class DJIProtocolTests: XCTestCase {

    private func bytes(_ hex: String, file: StaticString = #filePath, line: UInt = #line) -> [UInt8] {
        guard let value = DJIBytes.bytes(hex: hex) else {
            XCTFail("bad hex", file: file, line: line)
            return []
        }
        return value
    }

    // MARK: CRCs and DUML frames

    func testDUMLHeaderCRC8CheckValue() {
        XCTAssertEqual(DJICRC.crc8([0x55, 0x33, 0x04]), 0xC2)
    }

    /// Captured DUML frames (osmo-sync frames.txt): every one decodes and re-encodes byte for byte.
    static let capturedFrames: [String: String] = [
        "list-query-sd": "553704f9020100a04000264a002a10010000000000010000002d000d0100ffffffffffffffff0001000000000000000000000000008185",
        "list-release-sd": "551b0475020100a04000264a040e10010000000000010000008d86",
        "list-query-page-2": "553704f9020100a04000264a002a10010000000000c03610402d000d0100ffffffffffffffff000100000000000000000000000000a7d3",
        "playback-enter": "55110492020100a040020c01010001b63b",
        "device-info": "554b0402024800a08000810041505000000000000000000000000000000000000000000000000000000000000000000000000000020000000000000000020800000000000000000000ad80",
        "gimbal-init": "551204c7020300a04003da05ffffffff4490",
        "record-start": "550e046602010204400202014e61",
        "ble-session-open": "550f04a202f01bcb40002b04009ab9",
        "ble-keepalive": "550f04a202f01bcb40002b0101abd6",
        "ble-pair": "553304c2020700a0400745203238346165356238643736623333373561303461363431376164373162656133046f736d6f8c02",
        "ble-get-ssid": "550d0433020700a04007077472",
        "ble-get-password": "550d0433020700a040070eb5ef",
    ]

    func testCapturedDUMLFramesRoundTrip() {
        for (name, hex) in DJIProtocolTests.capturedFrames {
            let raw = bytes(hex)
            guard let frame = DUMLFrame.decode(raw) else {
                XCTFail("\(name) does not decode")
                continue
            }
            XCTAssertEqual(frame.encode(), raw, name)
        }
    }

    func testBLECommandsMatchCaptures() {
        var open = DJIMediaBLE.sessionOpen()
        open.seq = 0xCB1B
        XCTAssertEqual(open.encode(), bytes(DJIProtocolTests.capturedFrames["ble-session-open"]!))
        var keepalive = DJIMediaBLE.keepalive()
        keepalive.seq = 0xCB1B
        XCTAssertEqual(keepalive.encode(), bytes(DJIProtocolTests.capturedFrames["ble-keepalive"]!))
        XCTAssertEqual(DJIMediaBLE.setPairingPIN(identifier: DJIMediaBLE.sharedIdentifier, seq: 0xA000).encode(),
                       bytes(DJIProtocolTests.capturedFrames["ble-pair"]!))
        var ssid = DJIMediaBLE.getSSID()
        ssid.seq = 0xA000
        XCTAssertEqual(ssid.encode(), bytes(DJIProtocolTests.capturedFrames["ble-get-ssid"]!))
        var password = DJIMediaBLE.getPassword()
        password.seq = 0xA000
        XCTAssertEqual(password.encode(), bytes(DJIProtocolTests.capturedFrames["ble-get-password"]!))
        XCTAssertEqual(DJIMediaBLE.wake().receiver, 0x1C)
        XCTAssertEqual(DJIMediaBLE.wake().payload, [0, 0, 0, 0])
    }

    func testDatalinkPayloadsMatchCaptures() {
        func payload(_ name: String) -> [UInt8] { DUMLFrame.decode(bytes(DJIProtocolTests.capturedFrames[name]!))!.payload }
        XCTAssertEqual(DJIListCommands.query(counter: 1, cursor: 0x0000_0001), payload("list-query-sd"))
        XCTAssertEqual(DJIListCommands.query(counter: 1, cursor: 0x4010_36C0), payload("list-query-page-2"))
        XCTAssertEqual(DJIListCommands.query(counter: 2, cursor: 1).count, 42)
        XCTAssertEqual(DJIListCommands.release(counter: 1), payload("list-release-sd"))
        XCTAssertEqual(DJIDatalinkCommands.enterPlayback, payload("playback-enter"))
        XCTAssertEqual(DJIDatalinkCommands.deviceInfo, payload("device-info"))
        XCTAssertEqual(DJIDatalinkCommands.gimbalInit, payload("gimbal-init"))
        let info = DUMLFrame.decode(bytes(DJIProtocolTests.capturedFrames["device-info"]!))!
        XCTAssertEqual(info.receiver, DUMLAddress.dm368Info)
        XCTAssertEqual(info.flags, DUMLFrame.flagType4)
        XCTAssertEqual(DJIListCommands.proceed(counter: 2), bytes("4a020f10 0200 00000000 0000000000"))
    }

    func testScanFindsFramesBetweenGarbageAndRejectsCorruption() {
        let a = bytes(DJIProtocolTests.capturedFrames["record-start"]!)
        let b = bytes(DJIProtocolTests.capturedFrames["playback-enter"]!)
        let frames = DUMLFrame.scan([0x00, 0x55, 0x01] + a + [0xAA, 0x55] + b + [0x55])
        XCTAssertEqual(frames.map(\.command), ["02/02", "02/0C"])
        var corrupt = a
        corrupt[12] ^= 0xFF
        XCTAssertTrue(DUMLFrame.scan(corrupt).isEmpty)
    }

    func testLongDUMLFrameUsesTenLengthBits() {
        let frame = DUMLFrame(receiver: 0x01, seq: 1, flags: 0x40, cmdSet: 0x00, cmdID: 0x27,
                              payload: (0..<400).map { UInt8($0 & 0xFF) })
        let raw = frame.encode()
        XCTAssertEqual(raw.count, 413)
        XCTAssertEqual(raw[2], 0x05)
        XCTAssertEqual(DUMLFrame.decode(raw), frame)
    }

    func testReplyToCameraRequestSwapsAddressesAndEchoes() {
        let request = DUMLFrame(sender: 0x07, receiver: 0x02, seq: 0x1234, flags: 0x40, cmdSet: 0x07, cmdID: 0x46, payload: [0x01])
        XCTAssertTrue(request.isRequest)
        let answer = DJIMediaBLE.answer(to: request)
        XCTAssertEqual(answer.sender, 0x02)
        XCTAssertEqual(answer.receiver, 0x07)
        XCTAssertEqual(answer.seq, 0x1234)
        XCTAssertEqual(answer.flags, 0xC0)
        XCTAssertEqual(answer.payload, [0x01])
        let info = DJIMediaBLE.answer(to: DUMLFrame(sender: 0x48, receiver: 0x02, seq: 1, flags: 0x40, cmdSet: 0x00, cmdID: 0x81, payload: [1, 2]))
        XCTAssertEqual(info.payload, DJIMediaBLE.appDeviceInfo)
        XCTAssertTrue(answer.isReply)
    }

    func testPairingAndCredentialReplies() {
        XCTAssertEqual(DJIMediaBLE.parsePairingReply([0x00, 0x01]), .alreadyPaired)
        XCTAssertEqual(DJIMediaBLE.parsePairingReply([0x00, 0x02]), .approvalRequired)
        XCTAssertEqual(DJIMediaBLE.parsePairingReply([0xE0]), .other([0xE0]))
        XCTAssertEqual(DJIMediaBLE.parseStatusString([0x00, 0x0A] + Array("OsmoAction".utf8)), "OsmoAction")
        XCTAssertNil(DJIMediaBLE.parseStatusString([0x00, 0x00]))
        XCTAssertNil(DJIMediaBLE.parseStatusString([0x00, 0x09, 0x41]))
    }

    func testPushParsers() {
        var battery = [UInt8](repeating: 0, count: 34)
        battery[1] = 0xD6; battery[2] = 0x10           // 4310 mV
        battery[5] = 0x81; battery[6] = 0xFE; battery[7] = 0xFF; battery[8] = 0xFF   // -383 mA
        battery[20] = 95
        XCTAssertEqual(DJIBatteryPush.parse(battery), DJIBatteryPush(percent: 95, millivolts: 4310, milliamps: -383))
        XCTAssertNil(DJIBatteryPush.parse([UInt8](repeating: 0, count: 10)))

        XCTAssertEqual(DJIStatePush.inPlayback([0x01, 0x00, 0x00, 0x40]), true)
        XCTAssertEqual(DJIStatePush.inPlayback([0x01, 0x00, 0x00, 0x00]), false)

        // The Xtra/Action 5 Pro 40-byte storage push from Osmosis section 19: no card, 48980/48918 MiB built in.
        let storage = bytes("1112020000020000000000000000" + "0000000000000000" + "0101" + "54bf000016bf0000" + "a885000000000000")
        let stores = DJIStorageInfo.parse(storage)
        XCTAssertEqual(stores.count, 2)
        XCTAssertEqual(stores.first?.totalMiB, 0)
        XCTAssertEqual(stores.last?.totalMiB, 48980)
        XCTAssertEqual(stores.last?.freeMiB, 48918)
    }

    // MARK: R SDK

    func testRSDKDocExampleFrame() {
        // osmo-sync docs/PROTOCOL.md section 10.1: the status subscription with sequence 1.
        let frame = RSDKFrame(cmdType: RSDKFrame.noResponse, seq: 1, cmdSet: RSDK.setCamera, cmdID: RSDK.idSubscribe,
                              payload: RSDK.subscribePayload)
        XCTAssertEqual(frame.encode(), bytes("aa 18 00 00 00 00 00 00 01 00 51 1e 1d 05 03 14 00 00 00 00 5a ed 8f a5"))
        XCTAssertEqual(DJICRC.rsdkCRC16(frame.encode()[0..<10]), 0x1E51)
        XCTAssertEqual(DJICRC.rsdkCRC32(frame.encode()[0..<20]), 0xA58F_ED5A)
        XCTAssertEqual(RSDKFrame.decode(frame.encode()), frame)
    }

    func testConnectionRequestMatchesOsmosisVector() {
        let payload = RSDK.connectionRequest(deviceID: 0x1234_5678, mac: [0x38, 0x34, 0x56, 0x78, 0x9A, 0xBC],
                                             verifyMode: .reconnect, verifyData: 1234)
        XCTAssertEqual(payload.count, 33)
        let frame = RSDKFrame(cmdType: RSDKFrame.waitResult, seq: 1, cmdSet: RSDK.setGeneral, cmdID: RSDK.idConnection, payload: payload)
        XCTAssertEqual(frame.encode(),
                       bytes("AA330002000000000100982F00197856341206383456789ABC00000000000000000000000000000000D20400000000A70F381B"))
        let parsed = RSDK.parseConnectionRequest(payload)
        XCTAssertEqual(parsed?.deviceID, 0x1234_5678)
        XCTAssertEqual(parsed?.verifyData, 1234)
        XCTAssertEqual(parsed?.approved, false)
    }

    func testOtherOsmosisFramesDecode() {
        let gps = RSDKFrame.decode(bytes("AA420000000000000200D34D00176E2735019D2E0200009749018023AD1810A4000000004841000050C000000000E8030000E80300000A0000000B000000FE2937C4"))
        XCTAssertEqual(gps?.command, "00/17")
        XCTAssertEqual(gps?.seq, 2)
        let subscribe = RSDKFrame.decode(bytes("AA180000000000000300507E1D05021400000000FA4A4931"))
        XCTAssertEqual(subscribe?.payload, [0x02, 0x14, 0, 0, 0, 0])
    }

    func testCameraVerdictAndAck() {
        var verdict = RSDK.connectionRequest(deviceID: RSDK.action6DeviceID, mac: [], verifyMode: .verdict, verifyData: 0)
        XCTAssertEqual(RSDK.parseConnectionRequest(verdict)?.approved, true)
        verdict[27] = 1
        XCTAssertEqual(RSDK.parseConnectionRequest(verdict)?.approved, false)
        XCTAssertEqual(RSDK.connectionAck(deviceID: 0x0A0B_0C0D), [0x0D, 0x0C, 0x0B, 0x0A, 0, 0, 0, 0, 0])
        let response = RSDK.parseConnectionResponse([0x55, 0xFF, 0, 0, 0x00, 0, 0, 0, 0])
        XCTAssertEqual(response?.deviceID, 0xFF55)
        XCTAssertEqual(response?.returnCode, 0)
    }

    func testControlPayloads() {
        // osmo-sync TestControlEncoding.
        XCTAssertEqual(RSDK.recordControl(deviceID: 0x0A0B_0C0D, start: true), bytes("0d0c0b0a0000000000"))
        XCTAssertEqual(RSDK.recordControl(deviceID: 0x0A0B_0C0D, start: false), bytes("0d0c0b0a0100000000"))
        XCTAssertEqual(RSDK.modeSwitch(deviceID: 0x0A0B_0C0D, mode: DJICameraMode.photo.rawValue), bytes("0d0c0b0a0501473936"))
        XCTAssertEqual(RSDK.keyShortPress(.record), [0x01, 0x01, 0x00, 0x00])
        XCTAssertEqual(RSDK.sleepPayload, [0x03])
    }

    func testStatusPushDecodes() {
        var payload = [UInt8](repeating: 0, count: 38)
        payload[0] = 0x01      // video
        payload[1] = 0x03      // recording
        payload[2] = 16        // 4K 16:9
        payload[3] = 6         // 60 fps
        payload[5] = 65        // 65 s recorded
        payload[15] = 0x00; payload[16] = 0x28   // 10240 MB
        payload[23] = 0x10; payload[24] = 0x0E   // 3600 s left
        payload[37] = 87
        let status = DJIRemoteStatus.parse(payload)
        XCTAssertEqual(status?.modeName, "Video")
        XCTAssertEqual(status?.isRecording, true)
        XCTAssertEqual(status?.resolutionLabel, "4K 16:9")
        XCTAssertEqual(status?.frameRateLabel, "60 fps")
        XCTAssertEqual(status?.recordSeconds, 65)
        XCTAssertEqual(status?.remainingMB, 10240)
        XCTAssertEqual(status?.remainingSeconds, 3600)
        XCTAssertEqual(status?.batteryPercent, 87)
        XCTAssertNil(DJIRemoteStatus.parse([UInt8](repeating: 0, count: 20)))
        XCTAssertEqual(DJIRemoteStatus.clock(65), "1:05")
        XCTAssertEqual(DJIRemoteStatus.clock(3723), "1:02:03")
    }

    func testTextStatusPushDecodes() {
        // Built like Osmosis' NewCameraStatusTest: the Action 6 sends `01 05 "VIDEO"`.
        var payload = [UInt8](repeating: 0, count: 46)
        payload[0] = 0x01; payload[1] = 5
        payload.replaceSubrange(2..<7, with: Array("VIDEO".utf8))
        payload[23] = 0x02; payload[24] = 7
        payload.replaceSubrange(25..<32, with: Array("4K25 RS".utf8))
        XCTAssertEqual(DJIRemoteStatusText.parse(payload)?.label, "VIDEO - 4K25 RS")
        payload[23] = 0
        XCTAssertNil(DJIRemoteStatusText.parse(payload))
    }

    // MARK: BLE stream reassembly

    func testFrameStreamReassemblesSplitAndMixedFrames() {
        let rsdk = RSDKFrame(cmdType: 0, seq: 7, cmdSet: 0x1D, cmdID: 0x02, payload: [UInt8](repeating: 1, count: 38))
        let duml = DUMLFrame.decode(bytes(DJIProtocolTests.capturedFrames["ble-get-ssid"]!))!
        let all = [0x13, 0x37] + rsdk.encode() + duml.encode()
        var stream = DJIFrameStream()
        var got: [DJIIncomingFrame] = []
        // Deliver in 20-byte notifications.
        var index = 0
        while index < all.count {
            got += stream.append(Array(all[index..<min(all.count, index + 20)]))
            index += 20
        }
        XCTAssertEqual(got, [.rsdk(rsdk), .duml(duml)])
        XCTAssertEqual(stream.skippedBytes, 2)
        XCTAssertTrue(stream.buffer.isEmpty)
    }

    func testFrameStreamWaitsForAnIncompleteHeader() {
        let frame = RSDKFrame(cmdType: 0x20, seq: 3, cmdSet: 0x00, cmdID: 0x19, payload: [1, 2, 3])
        let raw = frame.encode()
        var stream = DJIFrameStream()
        XCTAssertTrue(stream.append(Array(raw[0..<5])).isEmpty)
        XCTAssertEqual(stream.append(Array(raw[5...])), [.rsdk(frame)])
        XCTAssertTrue(frame.isResponse)
    }

    // MARK: Datalink packets

    func testUDPHeaderAndRoutingHeader() {
        let header = DJIDatalinkPacket.udpHeader(type: 0x05, payloadLength: 40, session: 0x2965, seq: 0x87C0)
        XCTAssertEqual(header.count, 8)
        XCTAssertEqual(Array(header[0..<7]), [0x30, 0x80, 0x65, 0x29, 0xC0, 0x87, 0x05])
        XCTAssertEqual(header[7], header[0..<7].reduce(0, ^))
        let routing = DJIDatalinkPacket.routingHeader(seq: 0x1570, counter: 3)
        XCTAssertEqual(routing, [0x68, 0x15, 0x70, 0x15, 0, 0, 0, 0, 3, 0x01, 0, 0])
        XCTAssertEqual(Array(DJIDatalinkPacket.routingHeader(seq: 0x0004, counter: 0)[0..<2]), [0xFC, 0xFF])
        XCTAssertEqual(DJIDatalinkPacket.handshakePayload(base: 0x87B8), bytes("b88764006400c005140000640000019001c005140000640014006400c00514000064000101040102"))
    }

    func testSequencerAdvancesAndEchoesCursors() {
        var sequencer = DJIDatalinkSequencer(session: 0x1234, base: 0x4000)
        let handshake = sequencer.handshakePacket()
        XCTAssertEqual(handshake.count, 48)
        XCTAssertEqual(DJIDatalinkPacket.packetType(handshake), 0x00)
        XCTAssertEqual(sequencer.seq, 8)

        sequencer.adoptChannel(0x4000)
        XCTAssertEqual(sequencer.seq, 0x4008)
        let (packet, frame) = sequencer.commandPacket(receiver: 0x01, flags: 0x40, cmdSet: 0x02, cmdID: 0x0C,
                                                      payload: DJIDatalinkCommands.enterPlayback)
        XCTAssertEqual(frame.seq, 0xA000)
        XCTAssertEqual(sequencer.seq, 0x4010)
        XCTAssertEqual(DJIBytes.u16(packet, 4), 0x4008)            // udp seq
        XCTAssertEqual(DJIBytes.u16(packet, 8), 0x4000)            // ackSeq = seq - 8
        XCTAssertEqual(DJIBytes.u16(packet, 10), 0x4008)
        XCTAssertEqual(packet[16], 1)                              // command counter
        XCTAssertEqual(DUMLFrame.scan(packet), [frame])

        // A 34-byte telemetry packet carries the window cursors that the ACK must echo.
        var telemetry = [UInt8](repeating: 0, count: 34)
        telemetry[6] = DJIDatalinkPacket.typeTelemetry
        telemetry[8] = 0x50; telemetry[9] = 0x40
        telemetry[10] = 0x11; telemetry[11] = 0x22
        telemetry[18] = 0x33; telemetry[19] = 0x44
        sequencer.observe(telemetry)
        XCTAssertEqual(sequencer.latestChannel, 0x4050)
        let ack = sequencer.ackPacket()
        XCTAssertEqual(ack.count, 34)
        XCTAssertEqual(DJIDatalinkPacket.packetType(ack), DJIDatalinkPacket.typeAck)
        XCTAssertEqual(DJIBytes.u16(ack, 4), 0)                    // ACKs carry seq 0
        XCTAssertEqual(Array(ack[8..<12]), [0x11, 0x22, 0x11, 0x22])
        XCTAssertEqual(Array(ack[16..<20]), [0x33, 0x44, 0x33, 0x44])
        XCTAssertEqual(Array(ack[24..<28]), [0x00, 0x40, 0x00, 0x40])
        XCTAssertEqual(sequencer.seq, 0x4010)                      // not advanced by the ACK
    }

    func testRandomSequencerIsInRange() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let sequencer = DJIDatalinkSequencer.random(using: &generator)
            XCTAssertTrue((0x1000...0xFFFD).contains(sequencer.session))
            XCTAssertEqual(sequencer.base & 0x7, 0)
            XCTAssertTrue((0x1000...0xF000).contains(sequencer.base))
        }
    }

    // MARK: Identity, BLE helpers, logs

    func testIdentityIsStableAndWellFormed() {
        let suite = "DJIProtocolTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let identifier = DJIIdentityStore.pairingIdentifier(defaults)
        XCTAssertEqual(identifier.count, 32)
        XCTAssertEqual(DJIIdentityStore.pairingIdentifier(defaults), identifier)
        let remote = DJIIdentityStore.remoteIdentity(defaults)
        XCTAssertNotEqual(remote.deviceID, 0)
        XCTAssertEqual(remote.mac.count, 6)
        XCTAssertEqual(remote.mac[0] & 0x03, 0x02)                 // locally administered, unicast
        XCTAssertEqual(DJIIdentityStore.remoteIdentity(defaults), remote)
        defaults.set(true, forKey: DJIIdentityStore.useSharedIdentifierKey)
        XCTAssertEqual(DJIIdentityStore.pairingIdentifier(defaults), DJIMediaBLE.sharedIdentifier)
        XCTAssertEqual(DJIIdentityStore.makeIdentifier(from: UUID(uuidString: "BBF9994F-A1DA-44DB-B1E0-9D889C5B1234")!),
                       "bbf9994f-a1da-44db-b1e0-9d889c5b")
    }

    func testAdvertisementRecognition() {
        // An Action 6 advert payload from Osmosis BleAdvertTest, with the company id in front.
        let data = bytes("aa08" + "1801fa9c5a8a67734500")
        XCTAssertTrue(DJIBLEDecoding.isDJIManufacturerData(data))
        XCTAssertEqual(DJIBLEDecoding.modelID(data), 0x18)
        XCTAssertEqual(DJIBLEDecoding.modelName(0x18), "Osmo Action 6")
        XCTAssertTrue(DJIBLEDecoding.looksLikeCamera(name: "OsmoAction6-TEST", manufacturerData: nil, services: []))
        XCTAssertFalse(DJIBLEDecoding.looksLikeCamera(name: "Headphones", manufacturerData: [0x4C, 0x00, 1, 2, 3], services: []))
    }

    func testPasswordMasking() {
        XCTAssertEqual(DJIBytes.mask("abcdefgh12"), "********12")
        XCTAssertEqual(DJIBytes.mask("ab"), "**")
        XCTAssertEqual(DJIBytes.mask(""), "")
    }

    func testLogMergeKeepsOrderWithinASecond() {
        let model = ["10:00:01 Joining", "10:00:05 Connected"]
        let ble = ["10:00:00.100 BLE: a", "10:00:01.900 BLE: b", "10:00:01.200 BLE: c", "10:00:06.000 UDP: d"]
        XCTAssertEqual(DebugLogMerge.merge(model, ble),
                       ["10:00:00.100 BLE: a", "10:00:01 Joining", "10:00:01.900 BLE: b", "10:00:01.200 BLE: c",
                        "10:00:05 Connected", "10:00:06.000 UDP: d"])
    }
}
