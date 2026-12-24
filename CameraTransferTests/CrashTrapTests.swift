import XCTest
@testable import CameraTransfer

/// Swift runtime traps (an `Int(_:)` of NaN, infinity or a value past the type's range; an out-of-range
/// index) stop the app outright. Each test here feeds a value that trapped before its fix. The byte
/// parsers are fuzzed with thousands of truncations and mutations of their synthetic fixtures; a trap
/// anywhere is a crash of the test run. Deterministic: every random value comes from a seeded generator.
final class CrashTrapTests: XCTestCase {

    // MARK: Numbers

    func testInt64SaturatingConversionNeverTraps() {
        XCTAssertEqual(Int64(saturating: .infinity), Int64.max)
        XCTAssertEqual(Int64(saturating: -.infinity), Int64.min)
        XCTAssertEqual(Int64(saturating: .nan), 0)
        XCTAssertEqual(Int64(saturating: 1e300), Int64.max)
        XCTAssertEqual(Int64(saturating: -1e300), Int64.min)
        XCTAssertEqual(Int64(saturating: 41.9), 41)
        XCTAssertEqual(Int64(saturating: -3.2), -3)
    }

    /// A damaged video's `nominalFrameRate` can be NaN, infinite or absurd; the editor's stabiliser did
    /// `Int(frameRate / 10)` with it.
    func testUnusableVideoFrameRatesFallBack() {
        for fps: Float in [.nan, .infinity, -.infinity, 0, -1, 1e30, 1001] {
            XCTAssertEqual(VideoFrameRate.usable(fps), 30, "\(fps)")
        }
        XCTAssertEqual(VideoFrameRate.usable(29.97), Double(Float(29.97)))
        XCTAssertEqual(VideoFrameRate.usable(240), 240)
        XCTAssertEqual(VideoFrameRate.usable(.nan, fallback: 25), 25)
    }

    /// A very short interval over a long time: `Int(duration / interval)` was past Int.max and stopped the app
    /// before the "too many shots" check could refuse it.
    func testIntervalometerRefusesAHugeShotCountInsteadOfTrapping() {
        XCTAssertThrowsError(try IntervalPlanner.plan(IntervalPlanInput(interval: 1e-300, duration: 3600)))
        XCTAssertThrowsError(try IntervalPlanner.plan(IntervalPlanInput(interval: .leastNonzeroMagnitude, duration: 1)))
        XCTAssertThrowsError(try IntervalPlanner.plan(IntervalPlanInput.timelapse(clipSeconds: 1e300, fps: 30, shootingTime: 60)))
        // Ordinary plans are unchanged.
        XCTAssertEqual(try IntervalPlanner.plan(IntervalPlanInput(interval: 2.5, duration: 10)).count, 5)
        XCTAssertEqual(try IntervalPlanner.plan(IntervalPlanInput.timelapse(clipSeconds: 2, fps: 30, shootingTime: 60)).count, 60)
    }

    /// `Int(value * scale)` of NaN: a NaN gradient, or an infinite one (scale 0, infinity × 0).
    func testFocusPeakingPercentileSurvivesNaNAndInfinity() {
        XCTAssertEqual(FocusPeaking.percentile([1, 2, .nan, 3], 0.5), FocusPeaking.percentile([1, 2, 0, 3], 0.5))
        _ = FocusPeaking.percentile([.infinity, 1, 2], 0.5)
        _ = FocusPeaking.percentile([1, .nan], .nan)
        // Unchanged for ordinary values.
        let values = (0...100).map(Float.init)
        XCTAssertEqual(FocusPeaking.percentile(values, 0.9), 90, accuracy: 0.2)
    }

    /// `min(max(NaN, 0), 1)` is NaN, and the curve table then did `Int(NaN)`.
    func testToneCurveTableSurvivesNaN() {
        let table = PhotoEditCurveTable(PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0), PhotoEditCurvePoint(0.5, 0.7),
                                                                 PhotoEditCurvePoint(1, 1)]))
        XCTAssertEqual(table.value(.nan), table.value(0))
        XCTAssertEqual(table.value(.infinity), table.value(1))
        XCTAssertEqual(table.value(-.infinity), table.value(0))
    }

    /// Seconds past Int64's range in ticks (a damaged file's duration, a huge speed factor) trapped.
    func testEditorTimeFromHugeSecondsDoesNotTrap() {
        XCTAssertEqual(EditorTime(seconds: 1e300), EditorTime(seconds: EditorTime.maxSeconds))
        XCTAssertEqual(EditorTime(seconds: -1e300), EditorTime(seconds: -EditorTime.maxSeconds))
        XCTAssertEqual(EditorTime(seconds: .nan), .zero)
        XCTAssertEqual(EditorTime(seconds: .greatestFiniteMagnitude).ticks, Int64(EditorTime.maxSeconds) * EditorTime.timescale)
        XCTAssertEqual(EditorTime(ticks: Int64.max / 2).scaled(by: 1e300).ticks, Int64(EditorTime.maxSeconds) * EditorTime.timescale)
        XCTAssertEqual(EditorTime(ticks: 1).scaled(by: .nan), .zero)
        // Ordinary values are exact as before.
        XCTAssertEqual(EditorTime(seconds: 1.5).ticks, 360_000)
        XCTAssertEqual(EditorTime(ticks: 240_000).scaled(by: 0.5).ticks, 120_000)
        XCTAssertEqual(EditorTime(ticks: 7).scaled(by: 1 / 3.0).ticks, 2)
        let big = EditorTime(seconds: EditorTime.maxSeconds)
        XCTAssertEqual((big + big + big + big).ticks, 4 * big.ticks, "sums of clamped times do not overflow")
    }

    /// Ticks decoded from a project file can be anything: `+` and `-` on them overflowed Int64.
    func testEditorTimeArithmeticSaturatesInsteadOfOverflowing() {
        let top = EditorTime(ticks: .max), bottom = EditorTime(ticks: .min), one = EditorTime(ticks: 1)
        XCTAssertEqual((top + one).ticks, .max)
        XCTAssertEqual((bottom - one).ticks, .min)
        XCTAssertEqual((bottom + EditorTime(ticks: -1)).ticks, .min)
        XCTAssertEqual((top - EditorTime(ticks: -1)).ticks, .max)
        XCTAssertEqual((-bottom).ticks, .max)
        var sum = top
        sum += top
        XCTAssertEqual(sum.ticks, .max)
        sum -= bottom
        XCTAssertEqual(sum.ticks, .max)
        // Ordinary values are exact.
        XCTAssertEqual((EditorTime(ticks: 5) + EditorTime(ticks: -7)).ticks, -2)
        XCTAssertEqual((EditorTime(ticks: 5) - EditorTime(ticks: 7)).ticks, -2)
        XCTAssertEqual((-EditorTime(ticks: 3)).ticks, -3)
    }

    /// An empty burst trapped on `frameIDs[0]` in `Burst.id` and `CullBurstState.bestID`.
    func testEmptyBurstHasAnIDAndABestID() {
        let empty = CullBurstState(burst: Burst(frameIDs: [], startTime: nil, cameraKey: "c"), ranks: [:], isReady: true)
        XCTAssertEqual(empty.bestID, empty.id)
        let ids = ["f1", "f2"].map { CullContentID(rawValue: $0) }
        let burst = CullBurstState(burst: Burst(frameIDs: ids, startTime: 0, cameraKey: "c"), ranks: [:], isReady: true)
        XCTAssertEqual(burst.id, ids[0])
        XCTAssertEqual(burst.bestID, ids[0])
    }

    /// A tiny crop region made the pixel bounds huge, and `Int(_:)` of them trapped.
    func testClearingWeightsWithATinyRegionDoesNotTrap() {
        var weights = [Float](repeating: 1, count: 16)
        VisionFrameAnalyzer.clear(NormRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1), in: &weights, width: 4, height: 4,
                                  region: NormRect(x: 0, y: 0, width: 1e-300, height: 1e-300))
        XCTAssertEqual(weights, [Float](repeating: 1, count: 16), "the box lies past the region: nothing cleared")
        VisionFrameAnalyzer.clear(NormRect(x: -1e300, y: -1e300, width: .infinity, height: 1e300), in: &weights, width: 4, height: 4,
                                  region: NormRect(x: 0, y: 0, width: 1e-300, height: 1e-300))
        VisionFrameAnalyzer.clear(NormRect(x: .nan, y: 0, width: 1, height: 1), in: &weights, width: 4, height: 4,
                                  region: NormRect(x: 0, y: 0, width: 1, height: 1))
        // Ordinary: the right half of the top half.
        var ordinary = [Float](repeating: 1, count: 16)
        VisionFrameAnalyzer.clear(NormRect(x: 0.5, y: 0, width: 0.5, height: 0.5), in: &ordinary, width: 4, height: 4,
                                  region: NormRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(ordinary, [1, 1, 0, 0, 1, 1, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1])
    }

    /// Bad offsets into DJI frames and FAT dates past 16 bits.
    func testDJIHeaderOffsetsAndHugeFATDatesAreRefused() {
        let frame = DJIMediaBLE.keepalive().encode()
        XCTAssertNil(DUMLFrame.headerLength(frame, at: -1))
        XCTAssertNil(DUMLFrame.headerLength(frame, at: Int.max))
        XCTAssertNil(RSDKFrame.headerLength(frame, at: -1))
        XCTAssertNil(RSDKFrame.headerLength(frame, at: Int.max))
        XCTAssertNil(DJIPackString.decode([3, 65, 66, 67], at: -1))
        XCTAssertNotNil(DUMLFrame.headerLength(frame, at: 0))
        XCTAssertNil(OlympusParser.decodeFATDateTime(date: (1 << 40) | (6 << 5) | 1, time: 0))
        XCTAssertNotNil(OlympusParser.decodeFATDateTime(date: (45 << 9) | (6 << 5) | 1, time: 0))
    }

    // MARK: Byte parsers

    /// SplitMix64.
    struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func int(_ upper: Int) -> Int { upper <= 0 ? 0 : Int(next() % UInt64(upper)) }
        mutating func byte() -> UInt8 { UInt8(truncatingIfNeeded: next()) }
        mutating func chance(_ percent: Int) -> Bool { int(100) < percent }
    }

    /// Values that break length and offset arithmetic.
    static let hostileWords: [UInt32] = [0, 1, 2, 3, 4, 7, 8, 0xFF, 0xFFFF, 0x7FFF_FFFF, 0x8000_0000, 0xFFFF_FFFE, 0xFFFF_FFFF]

    /// One random change: a truncation, flipped bytes, a hostile 16- or 32-bit word in either byte order,
    /// a cut-out or a duplicated run.
    static func mutate(_ input: [UInt8], _ rng: inout Rng) -> [UInt8] {
        var out = input
        guard !out.isEmpty else { return [rng.byte()] }
        let rounds = 1 + rng.int(4)
        for _ in 0..<rounds {
            guard !out.isEmpty else { break }
            switch rng.int(7) {
            case 0:
                out = Array(out.prefix(rng.int(out.count)))
            case 1:
                for _ in 0..<(1 + rng.int(8)) where !out.isEmpty { out[rng.int(out.count)] = rng.byte() }
            case 2, 3:
                let word = hostileWords[rng.int(hostileWords.count)]
                let width = rng.chance(50) ? 2 : 4
                let at = rng.int(out.count)
                let little = rng.chance(50)
                for k in 0..<width where at + k < out.count {
                    let shift = little ? 8 * k : 8 * (width - 1 - k)
                    out[at + k] = UInt8(truncatingIfNeeded: word >> UInt32(shift))
                }
            case 4:
                let at = rng.int(out.count)
                let length = min(out.count - at, 1 + rng.int(64))
                out.removeSubrange(at..<(at + length))
            case 5:
                let at = rng.int(out.count)
                let length = min(out.count - at, 1 + rng.int(64))
                out.insert(contentsOf: out[at..<(at + length)], at: rng.int(out.count))
            default:
                out[rng.int(out.count)] ^= 1 << UInt8(rng.int(8))
            }
        }
        return out
    }

    static func randomBytes(_ rng: inout Rng, upTo limit: Int) -> [UInt8] {
        (0..<rng.int(limit)).map { _ in rng.byte() }
    }

    static func subjectBoxFixtures() -> [[UInt8]] {
        var result: [[UInt8]] = []
        for container in [CameraSubjectBoxFixture.Container.jpeg, .orf] {
            for little in [true, false] {
                for header in [CameraSubjectBoxFixture.Header.omSystem, .olympus] {
                    var fixture = CameraSubjectBoxFixture()
                    fixture.container = container
                    fixture.littleEndian = little
                    fixture.makerLittleEndian = !little
                    fixture.header = header
                    fixture.settingsPointerType = little ? 13 : 4
                    if container == .jpeg && !little { fixture.leadingSegments = [CameraSubjectBoxFixture.app0()] }
                    result.append(Array(fixture.data()))
                }
            }
        }
        return result
    }

    /// The camera subject-box reader (new): every truncation of every fixture, then a few thousand mutations.
    func testCameraSubjectBoxReaderSurvivesTruncationAndMutation() {
        let fixtures = Self.subjectBoxFixtures()
        for fixture in fixtures {
            XCTAssertNotNil(CameraSubjectBoxReader.raw(data: Data(fixture)), "the fixture itself reads")
            for length in 0..<fixture.count {
                _ = CameraSubjectBoxReader.read(data: Data(fixture.prefix(length)))
            }
        }
        var rng = Rng(state: 0xC0FFEE)
        for index in 0..<4000 {
            let bytes = Self.mutate(fixtures[index % fixtures.count], &rng)
            if let box = CameraSubjectBoxReader.read(data: Data(bytes)) {
                _ = box.prior
            }
        }
        for _ in 0..<500 {
            var bytes = Self.randomBytes(&rng, upTo: 400)
            if bytes.count >= 2, rng.chance(50) { bytes[0] = 0xFF; bytes[1] = 0xD8 }
            _ = CameraSubjectBoxReader.read(data: Data(bytes))
        }
    }

    /// The same through the file reader (its window and read budget), on a sample of mutations.
    func testCameraSubjectBoxFileReaderSurvivesMutation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crash-traps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixtures = Self.subjectBoxFixtures()
        var rng = Rng(state: 0xF11E)
        let url = folder.appendingPathComponent("sample.bin")
        for index in 0..<300 {
            let bytes = Self.mutate(fixtures[index % fixtures.count], &rng)
            try Data(bytes).write(to: url)
            XCTAssertEqual(CameraSubjectBoxReader.raw(url: url), CameraSubjectBoxReader.raw(data: Data(bytes)),
                           "the file and memory readers agree")
        }
    }

    /// DJI frames, media lists and status payloads: the captured fixtures, truncated and mutated.
    func testDJIParsersSurviveTruncationAndMutation() {
        let manifests = [DJIFixtures.oa6SD3, DJIFixtures.oa6Internal2].compactMap {
            DJIBytes.bytes(hex: $0.filter { !$0.isWhitespace })
        }
        XCTAssertEqual(manifests.count, 2)
        let datagrams = [DJIFixtures.a5pInternal37].compactMap { DJIBytes.bytes(hex: $0.filter { !$0.isWhitespace }) }
        let frames: [[UInt8]] = [
            DJIMediaBLE.sessionOpen().encode(), DJIMediaBLE.keepalive().encode(), DJIMediaBLE.wake().encode(),
            DJIMediaBLE.getSSID().encode(), DJIMediaBLE.setPairingPIN(identifier: "sample-device").encode(),
            RSDKFrame(cmdType: 0, seq: 1, cmdSet: 0x00, cmdID: 0x19,
                      payload: RSDK.connectionRequest(deviceID: 0x1234_5678, mac: [1, 2, 3, 4, 5, 6],
                                                      verifyMode: .pair, verifyData: 0x0102)).encode()
        ]
        let seeds = manifests + datagrams + frames
        func exercise(_ bytes: [UInt8]) {
            _ = DUMLFrame.scan(bytes)
            _ = DUMLFrame.decode(bytes)
            _ = RSDKFrame.decode(bytes)
            _ = DJIManifest.decode(bytes)
            _ = DJIManifest.declaredCount(bytes)
            _ = DJIManifest.hasEndMarker(bytes)
            _ = DJIManifest.countMediaPaths(bytes)
            _ = DJIMediaBLE.parsePairingReply(bytes)
            _ = DJIMediaBLE.parseStatusString(bytes)
            _ = DJIBatteryPush.parse(bytes)
            _ = DJIStorageInfo.parse(bytes)
            _ = DJIStatePush.inPlayback(bytes)
            _ = DJIDatalinkPacket.packetType(bytes)
            if let chunk = DJIListCommands.Chunk.parse(bytes) {
                var answer = DJIListAnswer()
                answer.absorb(chunk)
                _ = answer.phase
            }
            _ = RSDK.parseConnectionRequest(bytes)
            _ = RSDK.parseConnectionResponse(bytes)
            _ = RSDK.returnCode(bytes)
            _ = RSDK.parseVersion(bytes)
            _ = DJIRemoteStatus.parse(bytes)
            _ = DJIRemoteStatusText.parse(bytes)
            _ = DJIPackString.decode(bytes, at: bytes.isEmpty ? 0 : Int(bytes[0]) % bytes.count)
            var sequencer = DJIDatalinkSequencer(session: 0x1234, base: 0x4000)
            sequencer.observe(bytes)
            for record in DJIManifest.decode(bytes) {
                _ = DJIManifest.isListable(record)
                _ = DJIManifest.remotePhoto(record, store: .sd)
            }
        }
        for seed in seeds {
            exercise(seed)
            for length in stride(from: 0, to: seed.count, by: max(1, seed.count / 100)) { exercise(Array(seed.prefix(length))) }
        }
        var rng = Rng(state: 0xD71)
        for index in 0..<2000 { exercise(Self.mutate(seeds[index % seeds.count], &rng)) }
        for _ in 0..<1000 { exercise(Self.randomBytes(&rng, upTo: 64)) }
        for value in Self.hostileWords { _ = DJIManifest.date(fromFAT: value) }
    }

    /// C2PA containers, JUMBF, CBOR and the certificate parser, from a signed synthetic file.
    func testProvenanceParsersSurviveTruncationAndMutation() {
        let jpeg = C2PATestFactory.signedFile()
        let png = C2PATestFactory.signedFile(prefix: C2PATestFactory.pngPrefix, suffix: C2PATestFactory.pngSuffix,
                                             wrap: { C2PATestFactory.pngChunk($0) })
        let seeds: [[UInt8]] = [Array(jpeg.data), Array(png.data), jpeg.store]
        func exercise(_ bytes: [UInt8]) {
            let data = Data(bytes)
            _ = C2PAContainerReader.format(of: data)
            _ = C2PAContainerReader.extract(from: data)
            _ = C2PAReader.read(data: data)
            _ = try? JUMBFParser.parseStore(bytes)
            _ = try? CBORDecoder.decode(bytes, allowTrailing: true)
            _ = try? ProvenanceCertificate.parse(data)
            _ = ProvenanceTimeStamp.statedTime(data)
            _ = try? C2PASignature.parse(data)
        }
        for seed in seeds {
            exercise(seed)
            for length in stride(from: 0, to: seed.count, by: max(1, seed.count / 200)) { exercise(Array(seed.prefix(length))) }
        }
        var rng = Rng(state: 0xC2BA)
        for index in 0..<2000 { exercise(Self.mutate(seeds[index % seeds.count], &rng)) }
        for _ in 0..<1000 { exercise(Self.randomBytes(&rng, upTo: 96)) }
    }

    /// Camera list and property texts (Olympus, Ricoh), Ricoh Bluetooth values, FTP arguments and HTTP
    /// ranges: mutated samples and random text.
    func testCameraTextParsersSurviveMutation() {
        let olympus = "VER_100\r\n/DCIM/100OMSYS,P1010001.JPG,4123456,0,22639,21462\r\n/DCIM/100OMSYS,P1010001.ORF,20123456,32,22639,21462\r\n"
        let ricoh = #"{"errCode":200,"dirs":[{"name":"100RICOH","files":[{"n":"R0000010.JPG","s":123456,"d":"2025-06-01T10:20:30"},"R0000012.JPG"]}],"model":"SAMPLE","battery":80,"storages":[{"freeSpace":1,"remain":2}]}"#
        let props = #"{"model":"SAMPLE","firmwareVersion":"1.00","battery":1e300,"storages":[{"id":"in","freeSpace":-1e300}]}"#
        let samples = [olympus, ricoh, props, "PORT 127,0,0,1,4,1", "|1|127.0.0.1|1025|", "bytes 0-99/100", "bytes */100"]
        var rng = Rng(state: 0x7E57)
        let ftp = FTPSession(root: FileManager.default.temporaryDirectory.appendingPathComponent("crash-traps-ftp"),
                             username: "camera", password: "secret")
        for index in 0..<3000 {
            let bytes = Self.mutate(Array(samples[index % samples.count].utf8), &rng)
            let data = Data(bytes)
            let text = String(decoding: bytes, as: UTF8.self)
            _ = OlympusParser.parseImageList(text).map { OlympusParser.photo(from: $0) }
            _ = OlympusParser.parseModel(fromCamInfo: data)
            _ = RicohParser.parseModel(fromProps: data)
            _ = RicohParser.parseDeviceInfo(fromProps: data)
            _ = try? RicohParser.parsePhotoList(data)
            _ = RicohBLEDecoding.text(from: data)
            _ = RicohBLEDecoding.accessPointIsOn(data)
            _ = RicohBLEDecoding.powerIsOn(data)
            _ = CameraBatteryDecoding.ricohBatteryLevel(data)
            _ = CameraBatteryDecoding.standardBatteryLevel(data)
            _ = FTPSession.parsePortArgument(text)
            _ = FTPSession.parseEPRTArgument(text)
            _ = DownloadSizeCheck.contentRange(text)
            _ = DownloadSizeCheck.probedTotal(status: 206, contentRange: text)
            _ = ftp.handle(line: "USER " + text)
        }
        for value in [-1e300, -1, 0, 1e300, .nan, .infinity] as [Double] {
            _ = OlympusParser.decodeFATDateTime(date: Int(saturating: value), time: Int(saturating: value))
        }
    }
}
