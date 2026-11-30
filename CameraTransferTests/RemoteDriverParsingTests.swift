import XCTest
@testable import CameraTransfer

final class RemoteDriverParsingTests: XCTestCase {

    // MARK: JPEG splitter (Ricoh MJPEG live view)

    private func jpeg(_ body: [UInt8]) -> Data {
        Data([0xFF, 0xD8] + body + [0xFF, 0xD9])
    }

    func testSplitterFindsFramesAcrossChunkBoundaries() {
        var splitter = JPEGFrameSplitter()
        let first = jpeg([1, 2, 3])
        let second = jpeg([4, 5])
        let stream = Data("--boundary\r\nContent-Type: image/jpeg\r\n\r\n".utf8) + first
            + Data("\r\n--boundary\r\n\r\n".utf8) + second
        var frames: [Data] = []
        // Feed one byte at a time to exercise split markers.
        for byte in stream {
            frames += splitter.append(Data([byte]))
        }
        XCTAssertEqual(frames, [first, second])
    }

    func testSplitterKeepsIncompleteFrame() {
        var splitter = JPEGFrameSplitter()
        XCTAssertEqual(splitter.append(Data([0xFF, 0xD8, 9, 9])), [])
        XCTAssertEqual(splitter.append(Data([0xFF, 0xD9])), [Data([0xFF, 0xD8, 9, 9, 0xFF, 0xD9])])
    }

    // MARK: Ricoh

    func testRicohDisplayValues() {
        XCTAssertEqual(RicohRemoteParser.display(.aperture, "2.8"), "F2.8")
        XCTAssertEqual(RicohRemoteParser.display(.shutterSpeed, "1.250"), "1/250")
        XCTAssertEqual(RicohRemoteParser.display(.shutterSpeed, "4.10"), "0.4s")
        XCTAssertEqual(RicohRemoteParser.display(.shutterSpeed, "2.1"), "2s")
        XCTAssertEqual(RicohRemoteParser.display(.iso, "auto"), "ISO Auto")
        XCTAssertEqual(RicohRemoteParser.display(.iso, "400"), "ISO 400")
        XCTAssertEqual(RicohRemoteParser.display(.exposureCompensation, "+0.3"), "+0.3")
    }

    func testRicohFormBodyIsNotPercentEncoded() {
        XCTAssertEqual(String(decoding: RicohRemoteParser.formBody([("xv", "+0.3"), ("sv", "auto")]), as: UTF8.self),
                       "xv=+0.3&sv=auto")
    }

    func testRicohPropsParsing() throws {
        let json = """
        {"errCode":200,"exposureMode":"AV","av":"2.8","avList":["2.8","4.0"],"tv":"1.250","tvList":["1.250","1.500"],
         "sv":"auto","svList":["auto","200"],"xv":"0.0","xvList":["-0.3","0.0","+0.3"],"captureMode":"still","battery":70}
        """
        let parsed = try RicohRemoteParser.parseSettings(fromProps: Data(json.utf8))
        let aperture = try XCTUnwrap(parsed.settings.first { $0.kind == .aperture })
        XCTAssertEqual(aperture.value, "F2.8")
        XCTAssertEqual(aperture.options, ["F2.8", "F4.0"])
        XCTAssertTrue(aperture.isWritable)
        let shutter = try XCTUnwrap(parsed.settings.first { $0.kind == .shutterSpeed })
        XCTAssertFalse(shutter.isWritable, "Shutter speed is set by the camera in Av mode")
        XCTAssertEqual(parsed.rawValues[.shutterSpeed]?["1/500"], "1.500")
        XCTAssertEqual(parsed.rawValues[.exposureCompensation]?["+0.3"], "+0.3")
        let mode = try XCTUnwrap(parsed.settings.first { $0.kind == .shootingMode })
        XCTAssertFalse(mode.isWritable)
        XCTAssertEqual(parsed.batteryPercent, 70)
        XCTAssertFalse(parsed.isMovieMode)
    }

    func testRicohErrorInsideHTTP200() {
        XCTAssertThrowsError(try RicohRemoteParser.checkError(Data(#"{"errCode":400,"errMsg":"invalid parameter"}"#.utf8)))
        XCTAssertNoThrow(try RicohRemoteParser.checkError(Data(#"{"errCode":200}"#.utf8)))
    }

    // MARK: OM System

    func testOlympusDescListParsing() {
        let xml = """
        <?xml version="1.0"?><desclist>
        <desc><propname>focalvalue</propname><attribute>getset</attribute><value>2.8</value><enum>1.8 2.0 2.8 4.0</enum></desc>
        <desc><propname>shutspeedvalue</propname><attribute>getset</attribute><value>250</value><enum>2" 1" 1.3 250 500</enum></desc>
        <desc><propname>touchactiveframe</propname><attribute>get</attribute><value>0168-0126_0302x0226</value></desc>
        <desc><propname>expcomp</propname><attribute>get</attribute><value>+0.3</value><enum>0.0 +0.3</enum></desc>
        </desclist>
        """
        let descriptions = OlympusRemoteParser.parseDescList(Data(xml.utf8))
        XCTAssertEqual(descriptions.count, 4)
        let settings = OlympusRemoteParser.settings(from: descriptions)
        let aperture = settings.first { $0.kind == .aperture }
        XCTAssertEqual(aperture?.value, "F2.8")
        XCTAssertEqual(aperture?.options, ["F1.8", "F2.0", "F2.8", "F4.0"])
        let shutter = settings.first { $0.kind == .shutterSpeed }
        XCTAssertEqual(shutter?.options, ["2s", "1s", "1/1.3", "1/250", "1/500"])
        XCTAssertEqual(settings.first { $0.kind == .exposureCompensation }?.isWritable, false)
    }

    func testOlympusRawRoundTrip() {
        for (kind, raw) in [(RemoteSettingKind.aperture, "5.6"), (.shutterSpeed, "250"), (.shutterSpeed, "2\""),
                            (.iso, "800"), (.iso, "Low"), (.exposureCompensation, "-1.7")] {
            XCTAssertEqual(OlympusRemoteParser.raw(kind, OlympusRemoteParser.display(kind, raw)), raw)
        }
    }

    func testOlympusPointFormat() {
        XCTAssertEqual(OlympusRemoteParser.point(for: CGPoint(x: 0.5, y: 0.5), liveViewSize: CGSize(width: 640, height: 480)), "0320x0240")
        XCTAssertEqual(OlympusRemoteParser.point(for: CGPoint(x: 0, y: 1), liveViewSize: CGSize(width: 320, height: 240)), "0000x0239")
    }

    func testOlympusSetBody() {
        XCTAssertEqual(String(decoding: OlympusRemoteParser.setBody("800"), as: UTF8.self),
                       "<?xml version=\"1.0\"?>\r\n<set>\r\n<value>800</value>\r\n</set>\r\n")
    }

    private func rtp(sequence: UInt16, first: Bool, last: Bool, payload: [UInt8]) -> Data {
        var bytes: [UInt8] = [first ? 0x90 : 0x80, last ? 0xE0 : 0x60, UInt8(sequence >> 8), UInt8(sequence & 0xFF)]
        bytes += [0, 0, 0, 1, 0, 0, 0, 0] // timestamp, SSRC
        if first {
            // Extension: profile 0x0000, length 1 word, then one 4-byte entry.
            bytes += [0x00, 0x00, 0x00, 0x01, 0x00, 0x04, 0x00, 0x00]
        }
        return Data(bytes + payload)
    }

    func testRTPReassembly() {
        var assembler = OlympusRTPAssembler()
        XCTAssertNil(assembler.append(packet: rtp(sequence: 10, first: true, last: false, payload: [0xFF, 0xD8, 1])))
        XCTAssertNil(assembler.append(packet: rtp(sequence: 11, first: false, last: false, payload: [2, 3])))
        let frame = assembler.append(packet: rtp(sequence: 12, first: false, last: true, payload: [4, 0xFF, 0xD9]))
        XCTAssertEqual(frame, Data([0xFF, 0xD8, 1, 2, 3, 4, 0xFF, 0xD9]))
    }

    func testRTPDropsFrameWithMissingPacket() {
        var assembler = OlympusRTPAssembler()
        _ = assembler.append(packet: rtp(sequence: 1, first: true, last: false, payload: [0xFF, 0xD8]))
        XCTAssertNil(assembler.append(packet: rtp(sequence: 3, first: false, last: true, payload: [0xFF, 0xD9])))
        // The next complete frame still works.
        _ = assembler.append(packet: rtp(sequence: 4, first: true, last: false, payload: [0xFF, 0xD8]))
        XCTAssertNotNil(assembler.append(packet: rtp(sequence: 5, first: false, last: true, payload: [0xFF, 0xD9])))
    }

    // MARK: Sony Bluetooth

    func testSonyNotifications() {
        XCTAssertEqual(SonyBLEProtocol.event(from: Data([0x02, 0x3F, 0x20])), .focusAcquired)
        XCTAssertEqual(SonyBLEProtocol.event(from: Data([0x02, 0xA0, 0x00])), .shutterReady)
        XCTAssertEqual(SonyBLEProtocol.event(from: Data([0x02, 0xD5, 0x20])), .recordingStarted)
        XCTAssertNil(SonyBLEProtocol.event(from: Data([0x01, 0x07])))
    }

    func testSonyManufacturerData() {
        XCTAssertTrue(SonyBLEProtocol.isSonyCamera(manufacturerData: Data([0x2D, 0x01, 0x03, 0x00, 0x64, 0x00])))
        XCTAssertFalse(SonyBLEProtocol.isSonyCamera(manufacturerData: Data([0x4C, 0x00, 0x10])))
    }
}
